import Foundation
import ComposableArchitecture
import HTZAudio

public struct PlayerClient {
    public var play: @Sendable (PlayerItem) async -> Void
    public var resume: @Sendable () async -> Void
    public var pause: @Sendable () async -> Void
    public var stop: @Sendable () async -> Void
    public var seek: @Sendable (Double) async -> Void
    public var setRate: @Sendable (Double) async -> Void
    public var playerStateStream: @Sendable () -> AsyncStream<PlayerState>
    /// 从指定秒数起播（搜索歌词命中、历史续播）。引擎实现会在 seek 完成后才出声；
    /// 没提供时退回「先 `play` 再 `seek`」（测试替身用）。
    public var playFrom: (@Sendable (PlayerItem, Double) async -> Void)?

    /// 起播并定位到 `cue` 秒（`cue` ≤ 1 视为从头播）。
    public func play(_ item: PlayerItem, startingAt cue: Double) async {
        if cue > 1, let playFrom {
            await playFrom(item, cue)
            return
        }
        await play(item)
        if cue > 1 { await seek(cue) }
    }
}

extension PlayerClient: DependencyKey {
    public static let liveValue = Self(
        play: { item in await AudioEngine.shared.play(item: item) },
        resume: { await AudioEngine.shared.resume() },
        pause: { await AudioEngine.shared.pause() },
        stop: { await AudioEngine.shared.stop() },
        seek: { seconds in await AudioEngine.shared.seek(to: seconds) },
        setRate: { rate in await AudioEngine.shared.setRate(rate) },
        playerStateStream: { PlaybackBroadcaster.shared.makeStream() },
        playFrom: { item, cue in await AudioEngine.shared.play(item: item, startAt: cue) }
    )
    
    public static let testValue = Self(
        play: { _ in },
        resume: {},
        pause: {},
        stop: {},
        seek: { _ in },
        setRate: { _ in },
        playerStateStream: { AsyncStream { $0.finish() } }
    )
}

extension DependencyValues {
    public var playerClient: PlayerClient {
        get { self[PlayerClient.self] }
        set { self[PlayerClient.self] = newValue }
    }
}
