import Foundation
import AVFoundation
import Combine

@MainActor
public final class AudioEngine {
    public static let shared = AudioEngine()

    private var player: AVPlayer
    private var playerItem: AVPlayerItem?
    private var playerItemStatusObserver: AnyCancellable?
    private var timeControlObserver: AnyCancellable?
    private var failedToEndObserver: AnyCancellable?
    private var timeObserverToken: Any?
    private var didPlayToEndObserver: AnyCancellable?
    private var interruptionObserver: AnyCancellable?

    private var currentPlayerState: PlayerState {
        didSet { publishState() }
    }

    private func publishState() {
        var snapshot = currentPlayerState
        snapshot.isBuffering = snapshot.isPlaying && !snapshot.didFinish && snapshot.error == nil
            && (pendingStart != nil || playerItem?.status != .readyToPlay
                || player.timeControlStatus != .playing)
        PlaybackBroadcaster.shared.yield(snapshot)
    }

    private var isSessionConfigured = false
    /// Set when we pause because another app took audio; cleared on resume / explicit pause / stop / new play.
    /// Used so ending an interruption can resume even when the system omits `.shouldResume`
    /// (common after WeChat / short video on some devices).
    private var pausedByInterruption = false
    /// 起播要先定位到的秒数（搜索歌词命中、历史续播）。条目 ready 并 seek 完之前不出声、也不上报进度，
    /// 否则会先从 0:00 播一小段、进度条先显示 0 再跳到目标。
    private var pendingStart: Double?
    /// 手动 seek 期间屏蔽 AVPlayer 旧进度的周期回调，避免松手后进度条与字幕先弹回旧位置再跳回目标。
    private var seekGeneration: Int = 0
    private var pendingSeekGeneration: Int?

    private init() {
        self.player = AVPlayer()
        self.currentPlayerState = PlayerState()
        // 缓冲时进度可能完全不动，不能依赖周期进度回调收起或显示加载圈。
        timeControlObserver = player.publisher(for: \.timeControlStatus)
            .sink { [weak self] _ in
                Task { @MainActor in self?.publishState() }
            }
    }

    public func play(item: PlayerItem, startAt: Double = 0) async {
        #if DEBUG
        print("[HTZDebug] AudioEngine play requested: item=\(item.id)")
        #endif
        pausedByInterruption = false
        configureAudioSessionIfNeeded()
        player.pause()
        removeObservers()
        pendingStart = startAt > 1 ? startAt : nil
        pendingSeekGeneration = nil
        playerItem = AVPlayerItem(url: item.url)
        player.replaceCurrentItem(with: playerItem)
        observePlayerItem()
        let rate = Float(currentPlayerState.rate == 0 ? 1 : currentPlayerState.rate)
        if pendingStart == nil {
            player.play()
            if rate != 1 {
                player.rate = rate
            }
        }

        // 时长还没出来时不要先报起播点：进度条上限会退化成 1 秒，看起来像冲到终点再跳回来。
        // 定位完成（seekThenPlay）后再写 currentTime；pendingStart 期间也不报 0 秒进度。
        var newState = PlayerState(currentItem: item, isPlaying: true, rate: Double(rate), didFinish: false, error: nil)
        if let duration = playerItem?.duration.seconds, duration.isFinite, !duration.isNaN {
            newState.duration = duration
        }
        self.currentPlayerState = newState
        addPeriodicTimeObserver()
    }

    public func resume() async {
        guard !currentPlayerState.isPlaying else { return }
        pausedByInterruption = false
        reactivateAudioSession()
        if pendingStart != nil {
            // 在定位期间暂停后继续，仍由 seekThenPlay 从目标位置起播。
            currentPlayerState.isPlaying = true
            return
        }
        let rate = Float(currentPlayerState.rate == 0 ? 1 : currentPlayerState.rate)
        player.play()
        if rate != 1 {
            player.rate = rate
        }
        currentPlayerState.isPlaying = true
        currentPlayerState.didFinish = false
    }

    public func pause() async {
        // Explicit pause (UI / lock screen) — do not auto-resume after an interruption ends.
        pausedByInterruption = false
        guard currentPlayerState.isPlaying else { return }
        player.pause()
        currentPlayerState.isPlaying = false
    }

    /// Stops playback and drops the current item (used when the mini bar is dismissed).
    public func stop() async {
        pausedByInterruption = false
        pendingStart = nil
        pendingSeekGeneration = nil
        player.pause()
        removeObservers()
        player.replaceCurrentItem(with: nil)
        playerItem = nil
        currentPlayerState = PlayerState(rate: currentPlayerState.rate)
    }

    public func seek(to seconds: Double) async {
        guard let item = playerItem else { return }
        // 用户自己拖动：不再按起播位置定位。
        let startWasPending = pendingStart != nil
        pendingStart = nil
        let clamped = max(0, seconds)
        seekGeneration += 1
        let gen = seekGeneration
        pendingSeekGeneration = gen
        currentPlayerState.currentTime = clamped
        let time = CMTime(seconds: clamped, preferredTimescale: 600)
        await player.seek(to: time)
        guard playerItem === item, pendingSeekGeneration == gen else { return }
        pendingSeekGeneration = nil
        if startWasPending, currentPlayerState.isPlaying, player.rate == 0 {
            // 起播时本来要等定位完成才播；被这次 seek 接手了，定位好后接着播。
            let rate = Float(currentPlayerState.rate == 0 ? 1 : currentPlayerState.rate)
            player.play()
            if rate != 1 { player.rate = rate }
        }
        currentPlayerState.currentTime = clamped
        currentPlayerState.didFinish = false
    }

    public func setRate(_ rate: Double) async {
        let clamped = min(2, max(0.75, rate))
        currentPlayerState.rate = clamped
        if currentPlayerState.isPlaying {
            player.rate = Float(clamped)
        }
    }

    private func configureAudioSessionIfNeeded() {
        do {
            let audioSession = AVAudioSession.sharedInstance()
            if audioSession.category != .playback || !isSessionConfigured {
                try audioSession.setCategory(.playback, mode: .default)
            }
            try audioSession.setActive(true)
            if !isSessionConfigured {
                isSessionConfigured = true
                interruptionObserver = NotificationCenter.default
                    .publisher(for: AVAudioSession.interruptionNotification)
                    .sink { notification in
                        Task { @MainActor in
                            await AudioEngine.shared.handleAudioSessionInterruption(notification: notification)
                        }
                    }
            }
        } catch {
            #if DEBUG
            print("[HTZDebug] AudioSession configuration failed: \(error)")
            #endif
            currentPlayerState.error = error.localizedDescription
        }
    }

    private func observePlayerItem() {
        guard let item = playerItem else { return }
        playerItemStatusObserver = item.publisher(for: \.status)
            .sink { [weak self, weak item] status in
                Task { @MainActor in
                    guard let self, let item, self.playerItem === item else { return }
                    self.handlePlayerItemStatusChange(status: status)
                }
            }
        didPlayToEndObserver = NotificationCenter.default
            .publisher(for: .AVPlayerItemDidPlayToEndTime, object: item)
            .sink { [weak self, weak item] _ in
                Task { @MainActor in
                    guard let self, let item, self.playerItem === item else { return }
                    self.handleDidPlayToEndTime()
                }
            }
        failedToEndObserver = NotificationCenter.default
            .publisher(for: .AVPlayerItemFailedToPlayToEndTime, object: item)
            .sink { [weak self, weak item] _ in
                Task { @MainActor in
                    guard let self, let item, self.playerItem === item else { return }
                    self.handlePlayerItemStatusChange(status: .failed)
                }
            }
    }

    private func addPeriodicTimeObserver() {
        guard let item = playerItem else { return }
        let interval = CMTime(seconds: 0.25, preferredTimescale: CMTimeScale(NSEC_PER_SEC))
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self, weak item] time in
            Task { @MainActor in
                guard let self, let item, self.playerItem === item else { return }
                self.updatePlaybackProgress(time: time)
            }
        }
    }

    private func updatePlaybackProgress(time: CMTime) {
        guard time.isValid, time.isNumeric else { return }
        // 等定位完成再报进度，别把定位前的旧位置报给界面。
        guard currentPlayerState.error == nil, pendingStart == nil, pendingSeekGeneration == nil else { return }
        currentPlayerState.currentTime = time.seconds
        if currentPlayerState.duration == 0, let duration = playerItem?.duration.seconds, duration.isFinite, !duration.isNaN {
            currentPlayerState.duration = duration
        }
    }

    private func handlePlayerItemStatusChange(status: AVPlayerItem.Status) {
        #if DEBUG
        print("[HTZDebug] AVPlayerItem status changed: status=\(status.rawValue), error=\(String(describing: playerItem?.error))")
        #endif
        switch status {
        case .readyToPlay:
            if let duration = playerItem?.duration.seconds, duration.isFinite, !duration.isNaN {
                currentPlayerState.duration = duration
            }
            currentPlayerState.error = nil
            if let start = pendingStart, let item = playerItem {
                seekThenPlay(item: item, to: start)
                break
            }
            if currentPlayerState.isPlaying, player.rate == 0 {
                let rate = Float(currentPlayerState.rate == 0 ? 1 : currentPlayerState.rate)
                player.play()
                if rate != 1 {
                    player.rate = rate
                }
            }
        case .failed:
            let errorDescription = playerItem?.error?.localizedDescription ?? "Unknown playback error"
            #if DEBUG
            print("[HTZDebug] AVPlayerItem playback failed: \(errorDescription)")
            #endif
            // 一次上报失败和停播，防止刷新地址期间旧条目再发送一次失败。
            var failed = currentPlayerState
            failed.currentTime = pendingStart ?? failed.currentTime
            pendingStart = nil
            failed.error = errorDescription
            failed.isPlaying = false
            currentPlayerState = failed
        default:
            break
        }
    }

    /// 条目 ready 后先定位、定位完成才开始播放。容差 0.5 秒：不要求逐帧精确（VBR 音频精确定位要扫文件，反而慢）。
    private func seekThenPlay(item: AVPlayerItem, to start: Double) {
        let target = CMTime(seconds: max(0, start), preferredTimescale: 600)
        let tolerance = CMTime(seconds: 0.5, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.playerItem === item, self.pendingStart != nil else { return }
                self.pendingStart = nil
                self.currentPlayerState.currentTime = start
                self.currentPlayerState.didFinish = false
                guard self.currentPlayerState.isPlaying else { return }
                let rate = Float(self.currentPlayerState.rate == 0 ? 1 : self.currentPlayerState.rate)
                self.player.play()
                if rate != 1 { self.player.rate = rate }
            }
        }
    }

    private func handleDidPlayToEndTime() {
        if currentPlayerState.duration > 0 {
            currentPlayerState.currentTime = max(currentPlayerState.currentTime, currentPlayerState.duration)
        }
        currentPlayerState.isPlaying = false
        currentPlayerState.didFinish = true
    }

    private func handleAudioSessionInterruption(notification: Notification) async {
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
        if type == .began {
            // Mark before pause(); pause() itself clears the flag for explicit UI pauses.
            if currentPlayerState.isPlaying {
                pausedByInterruption = true
                player.pause()
                currentPlayerState.isPlaying = false
            }
            return
        }
        guard type == .ended, pausedByInterruption else { return }
        // Do not require `.shouldResume`: WeChat / some short-video apps often omit it after close.
        // Match Android AUDIOFOCUS_GAIN — resume if we ourselves paused for the interruption.
        await resume()
    }

    private func reactivateAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            if session.category != .playback {
                try session.setCategory(.playback, mode: .default)
            }
            try session.setActive(true)
        } catch {
            #if DEBUG
            print("[HTZDebug] AudioSession reactivate failed: \(error)")
            #endif
        }
    }

    private func removeObservers() {
        playerItemStatusObserver?.cancel()
        failedToEndObserver?.cancel()
        didPlayToEndObserver?.cancel()
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
            timeObserverToken = nil
        }
    }
}
