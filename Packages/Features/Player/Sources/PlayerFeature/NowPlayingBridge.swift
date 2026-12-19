import Foundation
import MediaPlayer
import UIKit
import ComposableArchitecture
import DesignSystem
import HTZAudio

public enum RemoteCommand: Equatable, Sendable {
    case play
    case pause
    case togglePlayPause
    case next
    case previous
    case seek(Double)
}

public struct NowPlayingClient: Sendable {
    public var commands: @Sendable () -> AsyncStream<RemoteCommand>
    public var update: @Sendable (PlayerItem?, Double, Double, Double, Bool) async -> Void

    public init(
        commands: @escaping @Sendable () -> AsyncStream<RemoteCommand>,
        update: @escaping @Sendable (PlayerItem?, Double, Double, Double, Bool) async -> Void
    ) {
        self.commands = commands
        self.update = update
    }
}

extension NowPlayingClient: DependencyKey {
    public static let liveValue: NowPlayingClient = {
        let bridge = NowPlayingBridge()
        return NowPlayingClient(
            commands: { bridge.commands() },
            update: { item, time, duration, rate, isPlaying in
                await bridge.update(item: item, time: time, duration: duration, rate: rate, isPlaying: isPlaying)
            }
        )
    }()

    public static let testValue = NowPlayingClient(
        commands: { AsyncStream { $0.finish() } },
        update: { _, _, _, _, _ in }
    )
}

extension DependencyValues {
    public var nowPlayingClient: NowPlayingClient {
        get { self[NowPlayingClient.self] }
        set { self[NowPlayingClient.self] = newValue }
    }
}

private final class NowPlayingBridge: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncStream<RemoteCommand>.Continuation?
    private var didRegister = false
    /// Cover of the track currently shown on the lock screen, kept so later updates can reuse it.
    /// Signed OSS queries change while the object path stays the same, so identity is host + path.
    private var artworkKey: String?
    private var artwork: MPMediaItemArtwork?
    private var loadingKey: String?
    /// Lock-screen requests can be larger than a cached thumbnail. Bounds must stay above that request.
    private static let artworkBound = CGSize(width: 4096, height: 4096)

    func commands() -> AsyncStream<RemoteCommand> {
        AsyncStream { continuation in
            lock.lock()
            self.continuation = continuation
            lock.unlock()
            registerIfNeeded()
        }
    }

    func update(item: PlayerItem?, time: Double, duration: Double, rate: Double, isPlaying: Bool) async {
        guard item != nil else {
            lock.lock()
            artworkKey = nil
            artwork = nil
            loadingKey = nil
            lock.unlock()
            await MainActor.run {
                let center = MPNowPlayingInfoCenter.default()
                center.nowPlayingInfo = nil
                center.playbackState = .stopped
            }
            return
        }
        var info: [String: Any] = [
            MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? rate : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: rate
        ]
        if let item {
            info[MPMediaItemPropertyTitle] = item.title
            if let artist = item.artist {
                info[MPMediaItemPropertyArtist] = artist
                info[MPMediaItemPropertyAlbumTitle] = artist
            }
        }
        // Every play/pause/progress update replaces the whole dictionary, so the cover must be
        // part of it each time; otherwise the lock screen drops the cover until it is re-downloaded.
        let url = item?.imageUrl
        let key = Self.coverKey(url)
        lock.lock()
        if artworkKey != key {
            artworkKey = key
            artwork = nil
        }
        let current = artwork
        let needsLoad = url != nil && current == nil
        lock.unlock()
        let base = info
        await MainActor.run {
            // A cover that finished loading while this update was in flight must stay on the card.
            // Writing the earlier snapshot would put the app icon back until the next tick.
            self.lock.lock()
            let latest = self.artworkKey == key ? self.artwork : nil
            self.lock.unlock()
            var snapshot = base
            if let latest { snapshot[MPMediaItemPropertyArtwork] = latest }
            let center = MPNowPlayingInfoCenter.default()
            center.nowPlayingInfo = snapshot
            center.playbackState = isPlaying ? .playing : .paused
        }
        if needsLoad, let url {
            Task { await loadArtwork(url, key: key) }
        }
    }

    private func loadArtwork(_ url: URL, key: String?) async {
        guard let key else { return }
        lock.lock()
        let alreadyLoading = loadingKey == key
        if !alreadyLoading { loadingKey = key }
        lock.unlock()
        guard !alreadyLoading else { return }
        defer {
            lock.lock()
            if loadingKey == key { loadingKey = nil }
            lock.unlock()
        }
        // Same cache the player UI uses. A signed cover URL can expire while the bitmap is still on screen.
        guard let image = await HTZImageCache.image(for: url) ?? HTZImageCache.cachedImage(for: url) else { return }
        let loaded = Self.makeArtwork(image)
        lock.lock()
        // The track may have changed while the image was downloading.
        let stillCurrent = artworkKey == key
        if stillCurrent { artwork = loaded }
        lock.unlock()
        guard stillCurrent else { return }
        await MainActor.run {
            self.lock.lock()
            let stillShowing = self.artworkKey == key
            self.lock.unlock()
            guard stillShowing else { return }
            var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
            guard info[MPMediaItemPropertyTitle] != nil else { return }
            info[MPMediaItemPropertyArtwork] = loaded
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        }
    }

    /// Signed cover URLs rotate their query string; the lock screen should keep the same bitmap.
    private static func coverKey(_ url: URL?) -> String? {
        guard let url else { return nil }
        let path = url.path.isEmpty ? url.absoluteString : url.path
        return (url.host ?? "") + path
    }

    /// MediaPlayer calls this off the main thread and expects the bitmap at the size it asked for.
    /// Returning the original image leaves the lock screen on the app icon.
    private static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: artworkBound) { @Sendable requested in
            render(image, filling: requested)
        }
    }

    private static func render(_ image: UIImage, filling requested: CGSize) -> UIImage {
        let size = CGSize(width: max(requested.width, 1), height: max(requested.height, 1))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let source = image.size
        guard source.width > 0, source.height > 0 else { return image }
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let scale = max(size.width / source.width, size.height / source.height)
            let drawn = CGSize(width: source.width * scale, height: source.height * scale)
            let origin = CGPoint(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2)
            image.draw(in: CGRect(origin: origin, size: drawn))
        }
    }

    private func registerIfNeeded() {
        lock.lock()
        let shouldRegister = !didRegister
        didRegister = true
        lock.unlock()
        guard shouldRegister else { return }
        DispatchQueue.main.async { [weak self] in
            UIApplication.shared.beginReceivingRemoteControlEvents()
            let center = MPRemoteCommandCenter.shared()
            center.playCommand.isEnabled = true
            center.pauseCommand.isEnabled = true
            center.togglePlayPauseCommand.isEnabled = true
            center.nextTrackCommand.isEnabled = true
            center.previousTrackCommand.isEnabled = true
            center.changePlaybackPositionCommand.isEnabled = true
            center.playCommand.addTarget { [weak self] _ in
                self?.yield(.play)
                return .success
            }
            center.pauseCommand.addTarget { [weak self] _ in
                self?.yield(.pause)
                return .success
            }
            center.togglePlayPauseCommand.addTarget { [weak self] _ in
                self?.yield(.togglePlayPause)
                return .success
            }
            center.nextTrackCommand.addTarget { [weak self] _ in
                self?.yield(.next)
                return .success
            }
            center.previousTrackCommand.addTarget { [weak self] _ in
                self?.yield(.previous)
                return .success
            }
            center.changePlaybackPositionCommand.addTarget { [weak self] event in
                guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else {
                    return .commandFailed
                }
                self?.yield(.seek(position))
                return .success
            }
        }
    }

    private func yield(_ command: RemoteCommand) {
        lock.lock()
        continuation?.yield(command)
        lock.unlock()
    }
}
