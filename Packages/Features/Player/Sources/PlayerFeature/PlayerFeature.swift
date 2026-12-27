import Foundation
import ComposableArchitecture
import DesignSystem
import HTZAudio
import NetworkKit
import SwiftUI

@Reducer
public struct PlayerFeature {
    @ObservableState
    public struct State: Equatable {
        public var queue: [QueueTrack] = []
        public var index: Int = 0
        public var currentItem: PlayerItem?
        public var isPlaying: Bool = false
        public var currentTime: Double = 0
        public var duration: Double = 0
        public var rate: Double = 1
        public var didFinish: Bool = false
        public var isResolving: Bool = false
        public var isBuffering: Bool = false
        public var isLoading: Bool { isResolving || isBuffering }
        public var error: String?
        public var toast: String?
        public var showFullPlayer: Bool = false
        public var lyricKind: LyricKind = .explanation
        public var lyricLines: [LyricLine] = []
        public var lyricWindow: LyricPlaybackWindow = .none
        public var manualPositionOverride: Bool = false
        public var outroTriggeredForItemId: String?
        public var retriedItemIds: Set<String> = []
        var retriedStream = false
        // 暂停指令与引擎回调异步到达，期间不能把失败当作需要自动续播。
        var pauseRequested = false
        var signedStream: URL? {
            guard let track = queue[safe: index], track.expiresAt != nil,
                  let url = track.audioURL, !url.isFileURL else { return nil }
            return url
        }
        var bufferingStream: URL? {
            isPlaying && isBuffering && !isResolving ? signedStream : nil
        }
        public var playMode: PlayMode = PlayModeStore.current
        public var isFavorite: Bool = false
        public var favoriteServerId: String?
        public var resumeSeek: Double?
        var pendingStartID: String?
        struct Fallback: Equatable {
            let id: String
            let time: Double
            let duration: Double
            let finished: Bool
        }
        var fallback: Fallback?
        public var sleepTimer: SleepTimer?
        public var sleepSecondsLeft: Int?
        /// Playlist sheet: favorite server ids / downloaded episodes of the queue, and the list order.
        public var queueFavorites: [String: String] = [:]
        public var downloadedIDs: Set<String> = []
        /// The episode in the player has a finished local copy.
        public var isCurrentDownloaded: Bool {
            guard let id = currentItem?.id ?? queue[safe: index]?.id else { return false }
            return downloadedIDs.contains(id)
        }
        public var isQueueDescending = false
        @Shared(.lyricFontSize) public var lyricFontSize: Double = 17
        @Shared(.skipLyricEdge) public var skipLyricEdge: Bool = false
        public var progress: Double {
            guard duration > 0 else { return 0 }
            return currentTime / duration
        }
        public var activeLyricIndex: Int? {
            guard !lyricLines.isEmpty else { return nil }
            let ms = Int(currentTime * 1000)
            return lyricLines.lastIndex { $0.millisecond <= ms }
        }
        public var hasOriginalLyric: Bool {
            queue[safe: index]?.originalLyricURL != nil
        }
        public init() {}

        public mutating func showToast(_ message: String?) {
            toast = message
        }
    }

    public enum Action: Equatable {
        case playQueue(tracks: [QueueTrack], startIndex: Int, startPosition: Double)
        case playRequested(tracks: [QueueTrack], startIndex: Int, present: Bool, startPosition: Double)
        case playButtonTapped
        case pauseButtonTapped
        case closeBarTapped
        case sessionEnded
        case nextTrack
        case previousTrack
        case trackDidFinish
        case seek(Double)
        case setRate(Double)
        case playerStateUpdated(PlayerState)
        case bufferingTimedOut(URL)
        case subscribeToPlayerState
        case remoteCommand(RemoteCommand)
        case trackResolved(itemId: String, audio: ResolvedAudio)
        case playbackDenied(revertTo: Int?)
        case playbackFailed(String, revertTo: Int?)
        case lyricsLoaded([LyricLine])
        case lyricWindowLoaded(LyricPlaybackWindow)
        case setLyricKind(LyricKind)
        case openFullPlayer
        case closeFullPlayer
        case showFullPlayer(Bool)
        case toastChanged(String?)
        case downloadCurrent
        case downloadQueued
        case selectTrack(Int)
        case cyclePlayMode
        case refreshFavoriteStatus
        case favoriteStatusLoaded(isFavorite: Bool, serverId: String?)
        case toggleFavorite
        case favoriteToggled(isFavorite: Bool, serverId: String?)
        case setSleepTimer(SleepTimer?)
        case sleepTick
        case setLyricFontSize(Double)
        case reverseQueue
        case playlistAppeared
        case playlistDisappeared
        case queueFavoritesLoaded([String: String])
        case downloadsUpdated(Set<String>)
        case toggleQueueFavorite(Int)
        case queueFavoriteToggled(itemId: String, serverId: String?)
        case downloadTrack(Int)
        case fullPlayerAppeared
        case fullPlayerDisappeared
        case shareToWeChat(WeChatScene)
        case shareFinished(Bool)
    }

    public static let rates: [Double] = [0.5, 0.75, 1.0, 1.2, 1.5, 2.0]

    @Dependency(\.playerClient) var playerClient
    @Dependency(\.shareClient) var shareClient
    @Dependency(\.trackResolver) var trackResolver
    @Dependency(\.nowPlayingClient) var nowPlayingClient
    @Dependency(\.library) var library
    @Dependency(\.downloads) var downloads
    @Dependency(\.continuousClock) var clock
    @Dependency(\.date.now) var now
    private var studyTracker: StudyTimeTracker { .shared }

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case let .playQueue(tracks, startIndex, startPosition):
                trackResolver.setPlaybackActive(!tracks.isEmpty)
                state.pendingStartID = nil
                state.fallback = nil
                state.queue = tracks
                HTZImageCache.prefetch(tracks.compactMap(\.imageUrl))
                state.isQueueDescending = false
                state.index = min(max(0, startIndex), max(tracks.count - 1, 0))
                state.showToast(nil)
                state.lyricLines = []
                state.lyricWindow = .none
                state.outroTriggeredForItemId = nil
                state.retriedItemIds = []
                state.retriedStream = false
                // 清掉上一集的进度，避免换歌瞬间进度条还停在旧位置（甚至假终点）。
                state.currentTime = 0
                state.duration = 0
                state.didFinish = false
                let trackCue = state.queue[safe: state.index]?.cueSeconds ?? 0
                let cue: Double = {
                    if startPosition > 1 { return startPosition }
                    if trackCue > 1 {
                        return trackCue
                    }
                    return 0
                }()
                state.resumeSeek = cue > 1 ? cue : nil
                state.manualPositionOverride = trackCue > 1
                state.isFavorite = false
                state.favoriteServerId = nil
                guard state.queue.indices.contains(state.index) else { return .none }
                state.pendingStartID = state.queue[state.index].id
                return .merge(
                    playCurrent(state: &state, revertTo: nil),
                    .send(.refreshFavoriteStatus)
                )

            case let .playRequested(tracks, startIndex, present, startPosition):
                // 专辑/收藏/历史会把上次进度放进 startPosition，用来从暂停点起播另一集。
                // 同一集已经装进播放器时，这个进度是旧暂停点，不能再 seek 回去。
                // 只有搜索歌词命中写在 cueSeconds 上的定位，才在同一集上原地跳转。
                let lyricCue = tracks.indices.contains(startIndex) ? (tracks[startIndex].cueSeconds ?? 0) : 0
                let sameItem = tracks.indices.contains(startIndex)
                    && state.currentItem?.id == tracks[startIndex].id
                    && state.queue[safe: state.index]?.audioURL != nil
                    && state.error == nil
                    && !state.didFinish
                // 同一集已在播（或暂停）：只跳到新命中点，不要 replaceCurrentItem。
                // 否则会先从头起播；同 URL 换条目时定位还可能丢，表现为「又从开头播」。
                if sameItem, lyricCue > 1 {
                    let cue = lyricCue
                    let expiresAt = state.queue[state.index].expiresAt
                    let originalLyric = state.queue[state.index].originalLyricURL
                    let explanationLyric = state.queue[state.index].explanationLyricURL
                    state.queue = tracks
                    // 搜索给的新队列通常不带签名地址，保留引擎当前条目，暂停后仍能原地续播。
                    state.queue[startIndex].audioURL = state.currentItem?.url
                    state.queue[startIndex].expiresAt = expiresAt
                    state.queue[startIndex].originalLyricURL = originalLyric ?? state.queue[startIndex].originalLyricURL
                    state.queue[startIndex].explanationLyricURL = explanationLyric ?? state.queue[startIndex].explanationLyricURL
                    HTZImageCache.prefetch(tracks.compactMap(\.imageUrl))
                    state.isQueueDescending = false
                    state.index = startIndex
                    state.resumeSeek = nil
                    state.manualPositionOverride = true
                    state.didFinish = false
                    state.currentTime = cue
                    let shouldResume = !state.isPlaying || state.pauseRequested
                    state.pauseRequested = false
                    if shouldResume, needsRefresh(state.queue[startIndex]) {
                        return .merge(
                            refreshStream(state: &state, position: cue),
                            present ? .send(.openFullPlayer) : .none
                        )
                    }
                    return .merge(
                        .run { [playerClient] _ in
                            await playerClient.seek(cue)
                            if shouldResume { await playerClient.resume() }
                        },
                        present ? .send(.openFullPlayer) : .none
                    )
                }
                // Picking the episode that is already loaded anywhere in the app opens the player and,
                // if it was paused, continues it from where it stopped. It never restarts, re-seeks
                // to a saved history position, or replaces the queue, and a playing episode is left untouched.
                if sameItem {
                    return .merge(
                        state.isPlaying ? .none : .send(.playButtonTapped),
                        present ? .send(.openFullPlayer) : .none
                    )
                }
                return .concatenate(
                    .send(.playQueue(tracks: tracks, startIndex: startIndex, startPosition: startPosition)),
                    present ? .send(.openFullPlayer) : .none
                )

            case .playButtonTapped:
                guard !state.isResolving else { return .none }
                state.pauseRequested = false
                state.retriedStream = false
                // 自动切歌失败后引擎可能仍装着失败的下一集。只有用户点播放才重新起播。
                if state.didFinish, state.queue.indices.contains(state.index) {
                    state.currentTime = 0
                    state.resumeSeek = nil
                    state.outroTriggeredForItemId = nil
                    return playCurrent(state: &state, revertTo: nil)
                }
                if let track = state.queue[safe: state.index], !state.isPlaying,
                   needsRefresh(track) || (state.error != nil && state.signedStream != nil) {
                    return refreshStream(state: &state, position: state.resumeSeek ?? state.currentTime)
                }
                if state.queue.indices.contains(state.index),
                   state.queue[state.index].audioURL == nil || state.error != nil {
                    // 地址请求被暂停、取址失败或播放器失败时，不能 resume 上一集或已失效的条目。
                    if state.error != nil { state.queue[state.index].audioURL = nil }
                    return playCurrent(state: &state, revertTo: nil)
                }
                return .run { _ in await playerClient.resume() }

            case .pauseButtonTapped:
                state.pauseRequested = state.signedStream != nil
                state.isBuffering = false
                if state.isResolving {
                    state.isResolving = false
                    state.isPlaying = false
                    return .merge(
                        .cancel(id: TrackResolveCancellable()),
                        .run { _ in await playerClient.pause() }
                    )
                }
                guard state.pendingStartID == nil else { return .run { _ in await playerClient.pause() } }
                let itemId = state.currentItem?.id ?? ""
                let position = Int(state.currentTime)
                return .merge(
                    .run { _ in await playerClient.pause() },
                    .run { _ in await trackResolver.reportHistory(itemId, position) }
                )

            case .sessionEnded:
                trackResolver.setPlaybackActive(false)
                state = State()
                PlayerRelay.shared.unregister()
                _ = studyTracker.tick(isPlaying: false)
                return .merge(
                    .cancel(id: TrackResolveCancellable()),
                    .cancel(id: SleepTimerCancellable()),
                    .cancel(id: PlayerClientCancellable()),
                    .cancel(id: RemoteCancellable()),
                    .cancel(id: FullPlayerDownloadsCancellable()),
                    .cancel(id: PlaylistDownloadsCancellable()),
                    .run { _ in
                        await playerClient.stop()
                        await nowPlayingClient.update(nil, 0, 0, 1, false)
                    }
                )

            case .closeBarTapped:
                trackResolver.setPlaybackActive(false)
                let itemId = state.currentItem?.id ?? ""
                let position = Int(state.currentTime)
                let hadItem = state.currentItem != nil && state.pendingStartID == nil
                state.pendingStartID = nil
                state.fallback = nil
                state.queue = []
                state.index = 0
                state.currentItem = nil
                state.isPlaying = false
                state.currentTime = 0
                state.duration = 0
                state.didFinish = false
                state.isResolving = false
                state.isBuffering = false
                state.error = nil
                state.lyricLines = []
                state.isFavorite = false
                state.favoriteServerId = nil
                state.resumeSeek = nil
                state.sleepTimer = nil
                state.sleepSecondsLeft = nil
                state.showFullPlayer = false
                let update = nowPlayingClient.update
                return .merge(
                    .cancel(id: TrackResolveCancellable()),
                    .cancel(id: SleepTimerCancellable()),
                    .run { _ in
                        await playerClient.stop()
                        await update(nil, 0, 0, 1, false)
                        if hadItem { await trackResolver.reportHistory(itemId, position) }
                    }
                )

            case .nextTrack:
                return move(state: &state, auto: false, forward: true)

            case .previousTrack:
                // 课程按集听，上一集始终切到列表上一首。
                return move(state: &state, auto: false, forward: false)

            case .trackDidFinish:
                if case let .episodes(count) = state.sleepTimer {
                    if count <= 1 {
                        state.sleepTimer = nil
                        state.isPlaying = false
                        return .run { _ in await playerClient.pause() }
                    }
                    state.sleepTimer = .episodes(count - 1)
                }
                return move(state: &state, auto: true, forward: true)

            case let .seek(seconds):
                state.manualPositionOverride = true
                let clamped = state.duration > 0 ? min(max(0, seconds), state.duration) : max(0, seconds)
                state.currentTime = clamped
                return .run { _ in await playerClient.seek(clamped) }

            case let .setRate(rate):
                state.rate = rate
                return .run { _ in await playerClient.setRate(rate) }

            case let .bufferingTimedOut(url):
                guard state.bufferingStream == url else { return .none }
                let position = state.resumeSeek ?? state.currentTime
                if !state.retriedStream {
                    return refreshStream(state: &state, position: position, retry: true)
                }
                // 第二次仍卡住，停止等待，保留断点供用户手动重试。
                state.queue[state.index].audioURL = nil
                state.resumeSeek = position
                let recovery = restoreAfterFailedAdvance(state: &state, message: "播放超时，请重试")
                return .concatenate(.run { _ in await playerClient.pause() }, recovery, nowPlayingUpdate(state))

            case let .playerStateUpdated(newState):
                // Bar was dismissed: drop late ticks from the engine instead of resurrecting it.
                if state.queue.isEmpty, state.currentItem == nil, newState.currentItem != nil {
                    return .none
                }
                let queuedId = state.queue.indices.contains(state.index) ? state.queue[state.index].id : nil
                // Ignore engine ticks for the previous item while we are switching tracks.
                if let queuedId, let incomingId = newState.currentItem?.id, queuedId != incomingId {
                    return .none
                }
                // 取址暂停或失败时引擎里仍是旧条目，不能用它刷新占位曲目。
                if let queued = state.queue[safe: state.index], queued.audioURL == nil {
                    return .none
                }
                // 同一集重新签名后，旧地址的失败或暂停回调也可能晚到。
                if let url = state.signedStream, let incoming = newState.currentItem, incoming.url != url {
                    return .none
                }
                // Never clobber UI with an empty engine item during an active queue.
                if newState.currentItem == nil, state.currentItem != nil {
                    return .none
                }
                if state.pauseRequested, newState.isPlaying { return .none }
                if let url = state.signedStream, newState.currentItem?.url == url, !newState.didFinish,
                   !state.pauseRequested {
                    if newState.error != nil, state.isPlaying, !state.retriedStream {
                        let position = state.resumeSeek ?? (newState.currentTime > 0 ? newState.currentTime : state.currentTime)
                        return refreshStream(state: &state, position: position, retry: true)
                    }
                    // 系统音频中断结束时引擎自行恢复，可能没有经过播放按钮。
                    if !state.isPlaying, newState.isPlaying, newState.error == nil,
                       needsRefresh(state.queue[state.index]) {
                        return refreshStream(state: &state, position: state.resumeSeek ?? newState.currentTime)
                    }
                }
                let previousTime = state.currentTime
                let previousPlaying = state.isPlaying
                let previousItemId = state.currentItem?.id
                let previousDuration = state.duration
                let sameItem = newState.currentItem?.id == state.currentItem?.id
                let shouldAdvance = newState.didFinish && !state.didFinish && !state.isResolving && sameItem && newState.error == nil
                if let item = newState.currentItem {
                    state.currentItem = item
                }
                state.isPlaying = newState.isPlaying
                state.isBuffering = newState.isBuffering && newState.isPlaying
                    && !newState.didFinish && newState.error == nil
                state.currentTime = newState.currentTime
                state.duration = newState.duration
                if newState.rate > 0 { state.rate = newState.rate }
                state.didFinish = newState.didFinish
                if newState.error != nil, state.error == nil {
                    // 本地下载文件损坏导致 AVPlayer 失败时，自动清掉坏文件并回退到远端重新拉取签名播放一次。
                    if let failedId = state.currentItem?.id,
                       state.currentItem?.url.isFileURL == true,
                       state.queue.indices.contains(state.index),
                       state.queue[state.index].id == failedId,
                       !state.retriedItemIds.contains(failedId) {
                        state.retriedItemIds.insert(failedId)
                        state.queue[state.index].audioURL = nil
                        state.error = nil
                        trackResolver.removeCorruptedLocalFile(failedId)
                        return playCurrent(state: &state, revertTo: nil)
                    }
                    if state.pendingStartID != nil, state.fallback != nil {
                        return restoreAfterFailedAdvance(state: &state, message: "播放失败，请重试")
                    }
                    state.showToast("播放失败，请重试")
                }
                state.error = newState.error

                var effects: [Effect<Action>] = []
                if let id = state.pendingStartID, newState.currentItem?.id == id,
                   newState.isPlaying, !newState.isBuffering, newState.error == nil,
                   !newState.didFinish, let track = state.queue[safe: state.index] {
                    state.pendingStartID = nil
                    state.fallback = nil
                    let position = max(0, Int(newState.currentTime))
                    effects.append(.run { _ in
                        trackResolver.rememberTrack(track)
                        await trackResolver.reportHistory(id, position)
                    })
                    effects.append(.run { _ in await trackResolver.markPlayed(id) })
                }
                let albumName = newState.currentItem?.artist ?? state.currentItem?.artist
                if studyTracker.tick(isPlaying: newState.isPlaying, albumName: albumName) == .due {
                    effects.append(reportStudyDuration())
                }
                // A saved position within the last 15s is a leftover of a cut-off stream (Android does the same):
                // start that episode over instead of resuming at its very end.
                // 引擎已经从目标位置起播（时间 > 1.5 秒）：兜底不再需要，免得之后拖到开头又被拉回。
                if state.resumeSeek != nil, newState.currentTime >= 1.5 {
                    state.resumeSeek = nil
                }
                if !state.isBuffering, let seek = state.resumeSeek, newState.duration > seek, newState.currentTime < 1.5 {
                    state.resumeSeek = nil
                    if newState.duration - seek > 15 {
                        effects.append(.run { _ in await playerClient.seek(seek) })
                    }
                }
                if shouldAdvance {
                    if let finishedId = state.currentItem?.id {
                        effects.append(.run { _ in _ = await library.reportStudyCompleted([finishedId]) })
                    }
                    effects.append(nowPlayingUpdate(state))
                    effects.append(.send(.trackDidFinish))
                    return .merge(effects)
                }
                if newState.isPlaying, !state.isResolving, sameItem, !newState.didFinish,
                   let skipEffect = applyLyricSkip(state: &state) {
                    effects.append(skipEffect)
                    return .merge(effects)
                }
                let clockMoved = abs(state.currentTime - previousTime) >= 1
                    || abs(state.duration - previousDuration) > 0.5
                let playbackChanged = previousPlaying != state.isPlaying || previousItemId != state.currentItem?.id
                if playbackChanged || clockMoved {
                    effects.append(nowPlayingUpdate(state))
                }
                return effects.isEmpty ? .none : .merge(effects)

            case .subscribeToPlayerState:
                return .merge(
                    .run { send in
                        PlayerRelay.shared.register { tracks, index, present, startPosition in
                            await send(.playRequested(
                                tracks: tracks,
                                startIndex: index,
                                present: present,
                                startPosition: startPosition
                            ))
                        }
                        for await playerState in playerClient.playerStateStream() {
                            await send(.playerStateUpdated(playerState))
                        }
                    }.cancellable(id: PlayerClientCancellable(), cancelInFlight: true),
                    .run { send in
                        for await command in nowPlayingClient.commands() {
                            await send(.remoteCommand(command))
                        }
                    }.cancellable(id: RemoteCancellable(), cancelInFlight: true)
                )

            case let .remoteCommand(command):
                switch command {
                case .play: return .send(.playButtonTapped)
                case .pause: return .send(.pauseButtonTapped)
                case .togglePlayPause: return .send(state.isPlaying ? .pauseButtonTapped : .playButtonTapped)
                case .next: return .send(.nextTrack)
                case .previous: return .send(.previousTrack)
                case let .seek(seconds): return .send(.seek(seconds))
                }

            case let .trackResolved(itemId, audio):
                let index = state.index
                guard state.isResolving, state.queue[safe: index]?.id == itemId else { return .none }
                state.isResolving = false
                state.isBuffering = true
                state.queue[index].audioURL = audio.audioURL
                state.queue[index].expiresAt = audio.expiresAt
                state.queue[index].originalLyricURL = audio.originalLyricURL ?? state.queue[index].originalLyricURL
                state.queue[index].explanationLyricURL = audio.explanationLyricURL ?? state.queue[index].explanationLyricURL
                let item = playerItem(state.queue[index])
                state.currentItem = item
                state.isPlaying = true
                let cue = state.resumeSeek
                return .merge(
                    .run { _ in
                        // 搜索歌词定位：引擎在定位完成后才出声，不会先从头播一小段（resumeSeek 仍作兜底）。
                        await playerClient.play(item, startingAt: cue ?? 0)
                    },
                    loadLyrics(for: state.queue[index], kind: state.lyricKind),
                    .send(.refreshFavoriteStatus)
                )

            case .playbackDenied:
                guard state.isResolving else { return .none }
                return restoreAfterFailedAdvance(
                    state: &state,
                    message: "暂无收听权限"
                )

            case let .playbackFailed(message, _):
                guard state.isResolving else { return .none }
                return restoreAfterFailedAdvance(
                    state: &state,
                    message: message
                )

            case let .lyricsLoaded(lines):
                state.lyricLines = lines
                return .none

            case let .lyricWindowLoaded(window):
                state.lyricWindow = window
                guard state.isPlaying, !state.isResolving, !state.didFinish else { return .none }
                return applyLyricSkip(state: &state) ?? .none

            case let .setLyricKind(kind):
                state.lyricKind = kind
                guard state.queue.indices.contains(state.index) else { return .none }
                return loadLyrics(for: state.queue[state.index], kind: kind)

            case .openFullPlayer:
                state.showFullPlayer = true
                return .send(.refreshFavoriteStatus)

            case .closeFullPlayer:
                state.showFullPlayer = false
                return .none

            case let .showFullPlayer(show):
                state.showFullPlayer = show
                return show ? .send(.refreshFavoriteStatus) : .none

            case let .toastChanged(message):
                state.toast = message
                return .none

            case let .selectTrack(index):
                guard !state.isResolving, state.queue.indices.contains(index), index != state.index else { return .none }
                return advance(state: &state, to: index)

            case .downloadCurrent:
                return downloadTrack(state: &state, index: state.index)

            case let .downloadTrack(index):
                return downloadTrack(state: &state, index: index)

            case .downloadQueued:
                state.showToast("已加入下载列表")
                return .none

            case .cyclePlayMode:
                let next = state.playMode.cycled()
                state.playMode = next
                PlayModeStore.current = next
                state.showToast(next.title)
                return .none

            case .refreshFavoriteStatus:
                guard let itemId = state.currentItem?.id ?? state.queue[safe: state.index]?.id else { return .none }
                return .run { send in
                    let favorites = (try? await library.favorites()) ?? []
                    if let hit = favorites.first(where: { $0.sutraItemId == itemId || $0.id == itemId }) {
                        await send(.favoriteStatusLoaded(isFavorite: true, serverId: hit.serverId))
                    } else {
                        await send(.favoriteStatusLoaded(isFavorite: false, serverId: nil))
                    }
                }

            case let .favoriteStatusLoaded(isFavorite, serverId):
                state.isFavorite = isFavorite
                state.favoriteServerId = serverId
                if let id = state.currentItem?.id ?? state.queue[safe: state.index]?.id {
                    state.queueFavorites[id] = isFavorite ? (serverId ?? "") : nil
                }
                return .none

            case .toggleFavorite:
                guard let itemId = state.currentItem?.id ?? state.queue[safe: state.index]?.id else { return .none }
                let wasFavorite = state.isFavorite
                let serverId = state.favoriteServerId
                return .run { send in
                    do {
                        if wasFavorite, let serverId, !serverId.isEmpty {
                            try await library.deleteFavorite(serverId)
                            await send(.favoriteToggled(isFavorite: false, serverId: nil))
                        } else {
                            try await library.addFavorite(itemId)
                            let favorites = (try? await library.favorites()) ?? []
                            let hit = favorites.first(where: { $0.sutraItemId == itemId || $0.id == itemId })
                            await send(.favoriteToggled(isFavorite: true, serverId: hit?.serverId))
                        }
                    } catch {
                        await send(.toastChanged(wasFavorite ? "取消收藏失败" : "收藏失败"))
                    }
                }

            case let .favoriteToggled(isFavorite, serverId):
                state.isFavorite = isFavorite
                state.favoriteServerId = serverId
                if let id = state.currentItem?.id ?? state.queue[safe: state.index]?.id {
                    state.queueFavorites[id] = isFavorite ? (serverId ?? "") : nil
                }
                state.showToast(isFavorite ? "已加入收藏" : "已取消收藏")
                return .none

            case let .setSleepTimer(timer):
                state.sleepTimer = timer
                switch timer {
                case nil: state.showToast("定时关闭已取消！")
                case let .minutes(minutes)?: state.showToast("\(minutes)分钟后关闭")
                case .episodes(1)?: state.showToast("播完本集后关闭")
                case let .episodes(count)?: state.showToast("播完\(count)集后关闭")
                }
                guard case let .minutes(minutes) = timer else {
                    state.sleepSecondsLeft = nil
                    return .cancel(id: SleepTimerCancellable())
                }
                state.sleepSecondsLeft = minutes * 60
                return .run { send in
                    for await _ in clock.timer(interval: .seconds(1)) {
                        await send(.sleepTick)
                    }
                }
                .cancellable(id: SleepTimerCancellable(), cancelInFlight: true)

            case .sleepTick:
                guard let left = state.sleepSecondsLeft else { return .cancel(id: SleepTimerCancellable()) }
                if left > 1 {
                    state.sleepSecondsLeft = left - 1
                    return .none
                }
                state.sleepSecondsLeft = nil
                state.sleepTimer = nil
                return .merge(
                    .cancel(id: SleepTimerCancellable()),
                    .send(.pauseButtonTapped)
                )

            case let .setLyricFontSize(size):
                state.$lyricFontSize.withLock { $0 = size }
                return .none

            case .reverseQueue:
                guard state.queue.count > 1 else { return .none }
                state.queue.reverse()
                state.index = state.queue.count - 1 - state.index
                state.isQueueDescending.toggle()
                return .none

            case .playlistAppeared:
                HTZImageCache.prefetch(state.queue.compactMap(\.imageUrl))
                return .merge(
                    .run { send in
                        let favorites = (try? await library.favorites()) ?? []
                        var map: [String: String] = [:]
                        for favorite in favorites { map[favorite.sutraItemId.isEmpty ? favorite.id : favorite.sutraItemId] = favorite.serverId }
                        await send(.queueFavoritesLoaded(map))
                    },
                    .run { send in
                        for await records in downloads.updates() {
                            await send(.downloadsUpdated(Set(records.filter(\.isFinished).map(\.id))))
                        }
                    }
                    .cancellable(id: PlaylistDownloadsCancellable(), cancelInFlight: true)
                )

            case .playlistDisappeared:
                return .cancel(id: PlaylistDownloadsCancellable())

            case .fullPlayerAppeared:
                // Keeps the download button in step with the library while the full player is on screen.
                return .run { send in
                    for await records in downloads.updates() {
                        await send(.downloadsUpdated(Set(records.filter(\.isFinished).map(\.id))))
                    }
                }
                .cancellable(id: FullPlayerDownloadsCancellable(), cancelInFlight: true)

            case .fullPlayerDisappeared:
                return .cancel(id: FullPlayerDownloadsCancellable())

            case let .shareToWeChat(scene):
                guard let item = state.currentItem else { return .none }
                guard shareClient.isWeChatInstalled() else {
                    state.showToast("未检测到微信")
                    return .none
                }
                switch scene {
                case .timeline: state.showToast("发表中...")
                case .favorite: state.showToast("添加微信我的收藏中...")
                case .session: break
                }
                let content = ShareContent.episode(id: item.id, title: item.title, album: item.artist, imageURL: item.imageUrl)
                return .run { send in
                    await send(.shareFinished(await shareClient.shareToWeChat(content, scene)))
                }

            case let .shareFinished(ok):
                if !ok { state.showToast("分享失败") }
                return .none

            case let .queueFavoritesLoaded(map):
                state.queueFavorites = map
                return .none

            case let .downloadsUpdated(ids):
                state.downloadedIDs = ids
                return .none

            case let .toggleQueueFavorite(index):
                guard state.queue.indices.contains(index) else { return .none }
                let itemId = state.queue[index].id
                let serverId = state.queueFavorites[itemId]
                return .run { send in
                    do {
                        if let serverId, !serverId.isEmpty {
                            try await library.deleteFavorite(serverId)
                            await send(.queueFavoriteToggled(itemId: itemId, serverId: nil))
                        } else {
                            try await library.addFavorite(itemId)
                            let favorites = (try? await library.favorites()) ?? []
                            let hit = favorites.first(where: { $0.sutraItemId == itemId || $0.id == itemId })
                            await send(.queueFavoriteToggled(itemId: itemId, serverId: hit?.serverId ?? ""))
                        }
                    } catch {
                        await send(.toastChanged(serverId == nil ? "收藏失败" : "取消收藏失败"))
                    }
                }

            case let .queueFavoriteToggled(itemId, serverId):
                state.queueFavorites[itemId] = serverId
                if itemId == state.currentItem?.id {
                    state.isFavorite = serverId != nil
                    state.favoriteServerId = serverId
                }
                state.showToast(serverId != nil ? "已加入收藏" : "已取消收藏")
                return .none
            }
        }
        .onChange(of: \.bufferingStream) { _, state in
            guard let url = state.bufferingStream else { return .cancel(id: BufferingTimer()) }
            return .run { [clock] send in
                try await clock.sleep(for: .seconds(45))
                await send(.bufferingTimedOut(url))
            }
            .cancellable(id: BufferingTimer(), cancelInFlight: true)
        }
    }

    private func needsRefresh(_ track: QueueTrack) -> Bool {
        guard let url = track.audioURL, !url.isFileURL, let expiry = track.expiresAt else { return false }
        return expiry.timeIntervalSince(now) <= 10 * 60
    }

    private func refreshStream(state: inout State, position: Double, retry: Bool = false) -> Effect<Action> {
        state.retriedStream = retry
        state.queue[state.index].audioURL = nil
        state.currentTime = position
        state.resumeSeek = position > 1 ? position : nil
        return playCurrent(state: &state, revertTo: nil)
    }

    private func downloadTrack(state: inout State, index: Int) -> Effect<Action> {
        guard state.queue.indices.contains(index) else { return .none }
        let track = state.queue[index]
        if downloads.isDownloaded(track.id) {
            state.showToast("已下载")
            return .none
        }
        return .run { send in
            do {
                // 列表里的字幕地址常常是未签名路径，下载字幕必须用本次签发的地址。
                let resolved = try await trackResolver.resolve(track.sutraId, track.id)
                downloads.download(DownloadRequest(
                    itemId: track.id,
                    title: track.title,
                    sutraId: track.sutraId,
                    albumName: track.artist ?? "",
                    imageURL: track.imageUrl?.absoluteString,
                    lesson: 0,
                    remoteURL: resolved.audioURL,
                    originalLyricURL: resolved.originalLyricURL ?? track.originalLyricURL,
                    explanationLyricURL: resolved.explanationLyricURL ?? track.explanationLyricURL
                ))
                await send(.downloadQueued)
            } catch {
                await send(.toastChanged("下载失败"))
            }
        }
    }

    private func move(state: inout State, auto: Bool, forward: Bool) -> Effect<Action> {
        guard !state.queue.isEmpty else { return .none }
        // Manual next/prev always follow list order (下一集/上一集).
        // Shuffle only affects auto-advance when a track finishes — otherwise
        // tapping next feels like a random jump to a far episode.
        let modeForMove = auto ? state.playMode : (state.playMode == .shuffle ? .sequential : state.playMode)
        guard let target = Self.targetIndex(
            from: state.index,
            count: state.queue.count,
            mode: modeForMove,
            forward: forward,
            auto: auto
        ) else {
            if auto {
                state.isPlaying = false
                return .none
            }
            state.showToast(forward ? "没有更多内容了" : "已经是第一首")
            return .none
        }
        if target == state.index, auto {
            state.pauseRequested = false
            state.didFinish = false
            state.currentTime = 0
            state.retriedStream = false
            if needsRefresh(state.queue[state.index]) {
                return refreshStream(state: &state, position: 0)
            }
            return .run { _ in
                await playerClient.seek(0)
                await playerClient.resume()
            }
        }
        return advance(state: &state, to: target, auto: auto)
    }

    private static func targetIndex(from index: Int, count: Int, mode: PlayMode, forward: Bool, auto: Bool) -> Int? {
        guard count > 0 else { return nil }
        switch mode {
        case .sequential:
            let next = forward ? index + 1 : index - 1
            return (0..<count).contains(next) ? next : nil
        case .shuffle:
            if count == 1 { return auto ? 0 : nil }
            var next = Int.random(in: 0..<count)
            var guardCount = 0
            while next == index, guardCount < 8 {
                next = Int.random(in: 0..<count)
                guardCount += 1
            }
            return next
        case .loop:
            if forward { return (index + 1) % count }
            return (index - 1 + count) % count
        case .single:
            if auto { return index }
            let next = forward ? index + 1 : index - 1
            return (0..<count).contains(next) ? next : nil
        }
    }

    private func restoreAfterFailedAdvance(
        state: inout State,
        message: String
    ) -> Effect<Action> {
        state.isResolving = false
        state.isBuffering = false
        state.isPlaying = false
        state.showToast(message)
        guard let previous = state.fallback,
              let index = state.queue.firstIndex(where: { $0.id == previous.id }) else { return .none }
        state.index = index
        state.retriedStream = false
        state.pendingStartID = nil
        state.fallback = nil
        state.currentTime = previous.time
        state.duration = previous.duration
        state.didFinish = previous.finished
        state.lyricLines = []
        state.resumeSeek = !previous.finished && previous.time > 1 ? previous.time : nil
        state.manualPositionOverride = state.resumeSeek != nil
        state.lyricWindow = .none
        state.currentItem = playerItem(state.queue[index])
        // 已播完的上一集只恢复显示，不能因为下一集取址失败又从头播放。
        if previous.finished {
            state.error = nil
            return .merge(nowPlayingUpdate(state), .send(.refreshFavoriteStatus))
        }
        return .merge(playCurrent(state: &state, revertTo: nil), .send(.refreshFavoriteStatus))
    }

    private func advance(state: inout State, to index: Int, auto: Bool = false) -> Effect<Action> {
        let previousId = state.queue[state.index].id
        let position = Int(state.currentTime)
        let revertTo = state.index
        let shouldReport = state.pendingStartID == nil
        if shouldReport || state.fallback == nil {
            // 跳过片尾也会自动切歌，此时引擎还没有发出 didFinish。
            state.fallback = .init(id: previousId, time: state.currentTime,
                                   duration: state.duration, finished: auto || state.didFinish)
        }
        state.index = index
        state.retriedStream = false
        // Keep a cached signed URL when we already have one; clearing forced a
        // re-resolve on every skip and made next/prev feel dead while waiting.
        state.currentTime = 0
        state.duration = 0
        state.didFinish = false
        state.isPlaying = true
        state.lyricLines = []
        state.lyricWindow = .none
        state.outroTriggeredForItemId = nil
        let nextTrack = state.queue[index]
        let cue = nextTrack.cueSeconds ?? 0
        state.resumeSeek = cue > 1 ? cue : nil
        state.manualPositionOverride = cue > 1
        state.isFavorite = false
        state.favoriteServerId = nil
        state.currentItem = playerItem(nextTrack)
        state.pendingStartID = nextTrack.id
        return .merge(
            .run { _ in
                if shouldReport { await trackResolver.reportHistory(previousId, position) }
            },
            playCurrent(state: &state, revertTo: revertTo, retryTransport: auto),
            .send(.refreshFavoriteStatus)
        )
    }

    private func playCurrent(state: inout State, revertTo: Int?, retryTransport: Bool = false) -> Effect<Action> {
        guard state.queue.indices.contains(state.index) else { return .none }
        state.pauseRequested = false
        if needsRefresh(state.queue[state.index]) {
            state.queue[state.index].audioURL = nil
        }
        let track = state.queue[state.index]
        let index = state.index
        let cue = state.resumeSeek
        state.error = nil
        state.isPlaying = true
        state.didFinish = false
        if let url = trackResolver.localFile(track.id) ?? track.audioURL {
            state.queue[index].audioURL = url
            state.isResolving = false
            state.isBuffering = true
            let item = playerItem(state.queue[index])
            state.currentItem = item
            return .merge(
                .cancel(id: TrackResolveCancellable()),
                .run { _ in
                    await playerClient.play(item, startingAt: cue ?? 0)
                },
                loadLyrics(for: state.queue[index], kind: state.lyricKind)
            )
        }
        // 首次播放也先给两个播放器显示目标标题和封面，取到地址后才交给引擎。
        state.currentItem = playerItem(track)
        state.isResolving = true
        state.isBuffering = false
        return .run { [sutraId = track.sutraId, itemId = track.id] send in
            // Pausing in a sibling effect could land after play() and silence the new track.
            await playerClient.pause()
            do {
                let audio: ResolvedAudio
                do {
                    audio = try await trackResolver.resolve(sutraId, itemId)
                } catch NetworkError.transport where retryTransport {
                    // 只重试一次临时网络故障。暂停、关播放器、换集会取消等待。
                    try await clock.sleep(for: .seconds(1))
                    try Task.checkCancellation()
                    audio = try await trackResolver.resolve(sutraId, itemId)
                }
                try Task.checkCancellation()
                await send(.trackResolved(itemId: itemId, audio: audio))
            } catch where Task.isCancelled {
                // 已暂停、关闭或切换曲目，新请求负责更新加载状态。
            } catch let error as TrackResolveError {
                if error == .accessDenied {
                    await send(.playbackDenied(revertTo: revertTo))
                } else {
                    await send(.playbackFailed("获取音频失败", revertTo: revertTo))
                }
            } catch let error as NetworkError where error == .accessDenied {
                await send(.playbackDenied(revertTo: revertTo))
            } catch {
                await send(.playbackFailed("获取音频失败", revertTo: revertTo))
            }
        }
        .cancellable(id: TrackResolveCancellable(), cancelInFlight: true)
    }

    private func reportStudyDuration() -> Effect<Action> {
        .run { _ in
            let totals = StudyTimeTracker.shared.recentTotals()
            guard !totals.isEmpty else { return }
            _ = await library.reportStudyDuration(totals)
        }
    }

    private func nowPlayingUpdate(_ state: State) -> Effect<Action> {
        let item = state.currentItem
        let time = state.currentTime
        let duration = state.duration
        let rate = state.rate
        let isPlaying = state.isPlaying
        let update = nowPlayingClient.update
        return .run { _ in
            await update(item, time, duration, rate, isPlaying)
        }
    }

    private func applyLyricSkip(state: inout State) -> Effect<Action>? {
        let decision = state.lyricWindow.resolve(
            positionSeconds: state.currentTime,
            durationSeconds: state.duration,
            enabled: state.skipLyricEdge
        )
        switch decision {
        case .none:
            return nil
        case let .seek(target):
            guard !state.manualPositionOverride else { return nil }
            state.currentTime = target
            return .run { _ in await playerClient.seek(target) }
        case .next:
            guard let itemId = state.currentItem?.id ?? state.queue[safe: state.index]?.id,
                  state.outroTriggeredForItemId != itemId else { return nil }
            state.outroTriggeredForItemId = itemId
            return .merge(
                .run { _ in _ = await library.reportStudyCompleted([itemId]) },
                nowPlayingUpdate(state),
                .send(.trackDidFinish)
            )
        }
    }

    private func loadLyrics(for track: QueueTrack, kind: LyricKind) -> Effect<Action> {
        let kinds: [LyricKind] = kind == .original ? [.original, .explanation] : [.explanation, .original]
        let resolver = trackResolver
        return .run { send in
            let (lines, window) = await Self.lyricContent(for: track, kinds: kinds, resolver: resolver)
            await send(.lyricsLoaded(lines))
            await send(.lyricWindowLoaded(window))
        }
    }

    /// Order: lyric files saved with the download, then the track's own URLs, then (for
    /// downloaded episodes whose saved/known URLs are missing or expired) freshly resolved URLs.
    /// Anything fetched for a downloaded episode is saved so it works offline next time.
    private static func lyricContent(
        for track: QueueTrack,
        kinds: [LyricKind],
        resolver: TrackResolver
    ) async -> ([LyricLine], LyricPlaybackWindow) {
        let isDownloaded = resolver.localFile(track.id) != nil

        func parse(_ raw: String, kind: LyricKind) -> ([LyricLine], LyricPlaybackWindow) {
            let lines = LyricParser.lines(from: raw)
            let window = kind == .explanation ? LyricPlaybackWindow.parseLrc(raw) : .none
            return (lines, window)
        }

        for kind in kinds {
            if let file = resolver.localLyric(track.id, kind),
               let data = try? Data(contentsOf: file) {
                let result = parse(LyricFetcher.decode(data), kind: kind)
                if !result.0.isEmpty { return result }
            }
        }

        func remote(_ kind: LyricKind, _ original: URL?, _ explanation: URL?) -> URL? {
            kind == .original ? original : explanation
        }

        func fetch(original: URL?, explanation: URL?) async -> ([LyricLine], LyricPlaybackWindow) {
            for kind in kinds {
                guard let url = remote(kind, original, explanation),
                      let data = await LyricFetcher.data(from: url) else { continue }
                let result = parse(LyricFetcher.decode(data), kind: kind)
                guard !result.0.isEmpty else { continue }
                if isDownloaded { resolver.saveLyric(track.id, kind, data) }
                return result
            }
            return ([], .none)
        }

        let known = await fetch(original: track.originalLyricURL, explanation: track.explanationLyricURL)
        if !known.0.isEmpty || !isDownloaded { return known }

        guard !track.sutraId.isEmpty,
              let resolved = try? await resolver.resolve(track.sutraId, track.id) else { return ([], .none) }
        return await fetch(original: resolved.originalLyricURL, explanation: resolved.explanationLyricURL)
    }

    private func playerItem(_ track: QueueTrack) -> PlayerItem {
        PlayerItem(
            id: track.id,
            url: track.audioURL ?? URL(string: "about:blank")!,
            title: track.title,
            artist: track.artist,
            imageUrl: track.imageUrl,
            sutraId: track.sutraId,
            originalLyricURL: track.originalLyricURL,
            explanationLyricURL: track.explanationLyricURL
        )
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

private struct PlayerClientCancellable: Hashable {}
private struct RemoteCancellable: Hashable {}
private struct BufferingTimer: Hashable {}
private struct TrackResolveCancellable: Hashable {}
private struct SleepTimerCancellable: Hashable {}
private struct PlaylistDownloadsCancellable: Hashable {}
private struct FullPlayerDownloadsCancellable: Hashable {}

public enum SleepTimer: Equatable, Sendable {
    case minutes(Int)
    case episodes(Int)

    public var title: String {
        switch self {
        case let .minutes(minutes): return "\(minutes) 分钟"
        case .episodes(1): return "播完本集"
        case let .episodes(count): return "播完 \(count) 集"
        }
    }
}

public final class PlayerRelay: @unchecked Sendable {
    public static let shared = PlayerRelay()
    private let lock = NSLock()
    private var handler: (@Sendable ([QueueTrack], Int, Bool, Double) async -> Void)?

    func unregister() {
        lock.lock()
        handler = nil
        lock.unlock()
    }

    public func register(_ handler: @escaping @Sendable ([QueueTrack], Int, Bool, Double) async -> Void) {
        lock.lock()
        self.handler = handler
        lock.unlock()
    }

    public func play(tracks: [QueueTrack], startIndex: Int, presentPlayer: Bool = false, startPosition: Double = 0) {
        lock.lock()
        let handler = handler
        lock.unlock()
        guard let handler else { return }
        Task { await handler(tracks, startIndex, presentPlayer, startPosition) }
    }
}

public struct PlayerStoreEnvironmentKey: EnvironmentKey {
    public static let defaultValue: StoreOf<PlayerFeature> = Store(
        initialState: PlayerFeature.State()
    ) {
        PlayerFeature()
    }
}

extension EnvironmentValues {
    public var playerStore: StoreOf<PlayerFeature> {
        get { self[PlayerStoreEnvironmentKey.self] }
        set { self[PlayerStoreEnvironmentKey.self] = newValue }
    }
}
