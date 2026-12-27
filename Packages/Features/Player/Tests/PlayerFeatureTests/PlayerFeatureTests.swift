import XCTest
import ComposableArchitecture
import HTZAudio
import NetworkKit
@testable import PlayerFeature

@MainActor
final class PlayerFeatureTests: XCTestCase {
    override func setUp() async throws {
        PlayModeStore.current = .sequential
    }

    override func invokeTest() {
        withDependencies {
            $0.library.favorites = { [] }
        } operation: {
            super.invokeTest()
        }
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let freshURL = URL(string: "https://example.com/a.mp3?sig=new")!

    private func signedState(remaining: Double = 3600, playing: Bool = true) -> PlayerFeature.State {
        let url = URL(string: "https://example.com/a.mp3?sig=old")!
        var state = PlayerFeature.State()
        state.queue = [QueueTrack(id: "a", sutraId: "s", title: "甲", audioURL: url,
                                  expiresAt: now.addingTimeInterval(remaining))]
        state.currentItem = PlayerItem(id: "a", url: url, title: "甲", artist: nil, imageUrl: nil, sutraId: "s")
        state.currentTime = 4012
        state.duration = 7200
        state.isPlaying = playing
        state.rate = 0.75
        return state
    }

    func testResumeNearExpiryRefreshesAtSavedPosition() async {
        let starts = LockIsolated<[Double]>([])
        let audio = ResolvedAudio(audioURL: freshURL, expiresAt: now.addingTimeInterval(14_400))
        let store = TestStore(initialState: signedState(remaining: 600, playing: false)) {
            PlayerFeature()
        } withDependencies: {
            $0.date.now = now
            $0.continuousClock = TestClock()
            $0.trackResolver.resolve = { _, _ in audio }
            $0.playerClient.playFrom = { _, cue in starts.withValue { $0.append(cue) } }
            $0.playerClient.resume = { XCTFail("不应恢复旧地址") }
            $0.trackResolver.markPlayed = { _ in XCTFail("换址不能重复增加播放次数") }
        }
        store.exhaustivity = .off
        await store.send(.remoteCommand(.play))
        await store.receive(\.trackResolved)
        XCTAssertEqual(store.state.queue.first?.expiresAt, audio.expiresAt)
        await store.send(.playerStateUpdated(PlayerState(currentItem: store.state.currentItem, isPlaying: true,
                                                        currentTime: 4012, duration: 7200, rate: 0.75)))
        await store.finish()
        XCTAssertEqual(starts.value, [4012])
        XCTAssertEqual(store.state.rate, 0.75)
    }

    func testValidURLResumesWithoutRefresh() async {
        let resumes = LockIsolated(0)
        let store = TestStore(initialState: signedState(remaining: 601, playing: false)) {
            PlayerFeature()
        } withDependencies: {
            $0.date.now = now
            $0.playerClient.resume = { resumes.withValue { $0 += 1 } }
            $0.trackResolver.resolve = { _, _ in XCTFail(); throw TrackResolveError.accessDenied }
        }
        store.exhaustivity = .off
        await store.send(.playButtonTapped)
        await store.finish()
        XCTAssertEqual(resumes.value, 1)
    }

    func testSignedFailureRetriesOnceAndIgnoresOldURL() async {
        let audio = ResolvedAudio(audioURL: freshURL, expiresAt: now.addingTimeInterval(14_400))
        let attempts = LockIsolated(0)
        let state = signedState(remaining: -1)
        let store = TestStore(initialState: state) {
            PlayerFeature()
        } withDependencies: {
            $0.date.now = now
            $0.continuousClock = TestClock()
            $0.trackResolver.resolve = { _, _ in attempts.withValue { $0 += 1 }; return audio }
        }
        store.exhaustivity = .off
        let failed = PlayerState(currentItem: state.currentItem, currentTime: 4012, error: "403")
        await store.send(.playerStateUpdated(failed))
        await store.receive(\.trackResolved)
        await store.send(.playerStateUpdated(failed))
        XCTAssertEqual(store.state.currentItem?.url, freshURL)
        XCTAssertTrue(store.state.isPlaying)
        await store.send(.playerStateUpdated(PlayerState(currentItem: store.state.currentItem,
                                                        currentTime: 4012, error: "403")))
        await store.finish()
        XCTAssertEqual(attempts.value, 1)
        XCTAssertFalse(store.state.isLoading)
        XCTAssertEqual(store.state.error, "403")
    }

    func testPausePreventsRecoveryFromLateSignedFailure() async {
        let state = signedState(remaining: -1)
        let store = TestStore(initialState: state) {
            PlayerFeature()
        } withDependencies: {
            $0.date.now = now
            $0.trackResolver.resolve = { _, _ in
                XCTFail("暂停后不能自动换址续播")
                throw TrackResolveError.accessDenied
            }
        }
        store.exhaustivity = .off
        await store.send(.playerStateUpdated(PlayerState(currentItem: state.currentItem,
                                                        isPlaying: true, currentTime: 4013)))
        XCTAssertFalse(store.state.isResolving, "正常播放中不主动换址")
        await store.send(.pauseButtonTapped)
        await store.send(.playerStateUpdated(PlayerState(currentItem: state.currentItem,
                                                        currentTime: 4013, error: "403")))
        await store.finish()
        XCTAssertFalse(store.state.isPlaying)
        XCTAssertFalse(store.state.isResolving)
        XCTAssertEqual(store.state.currentTime, 4013)
    }

    func testSignedBufferingTimerCancelsOnProgressAndStopsAfterOneRetry() async {
        let clock = TestClock()
        let audio = ResolvedAudio(audioURL: freshURL, expiresAt: now.addingTimeInterval(14_400))
        let store = TestStore(initialState: signedState()) {
            PlayerFeature()
        } withDependencies: {
            $0.date.now = now
            $0.continuousClock = clock
            $0.trackResolver.resolve = { _, _ in audio }
        }
        store.exhaustivity = .off
        var tick = PlayerState(currentItem: store.state.currentItem, isPlaying: true, isBuffering: true, currentTime: 4012)
        await store.send(.playerStateUpdated(tick))
        await clock.advance(by: .seconds(44))
        tick.isBuffering = false
        await store.send(.playerStateUpdated(tick))
        await clock.advance(by: .seconds(2))
        XCTAssertFalse(store.state.retriedStream)
        tick.isBuffering = true
        await store.send(.playerStateUpdated(tick))
        await clock.advance(by: .seconds(45))
        await store.receive(\.bufferingTimedOut)
        await store.receive(\.trackResolved)
        XCTAssertEqual(store.state.resumeSeek, 4012)
        await clock.advance(by: .seconds(45))
        await store.receive(\.bufferingTimedOut)
        await store.finish()
        XCTAssertFalse(store.state.isPlaying)
        XCTAssertFalse(store.state.isLoading)
        XCTAssertEqual(store.state.resumeSeek, 4012)
    }

    func testLoadingFollowsResolutionBufferingAndPlayback() async throws {
        let url = URL(string: "https://example.com/a.mp3")!
        let store = TestStore(initialState: PlayerFeature.State()) {
            PlayerFeature()
        } withDependencies: {
            $0.trackResolver.resolve = { _, _ in ResolvedAudio(audioURL: url) }
        }
        store.exhaustivity = .off
        await store.send(.playQueue(tracks: [QueueTrack(id: "a", sutraId: "s", title: "甲")],
                                    startIndex: 0, startPosition: 0))
        XCTAssertTrue(store.state.isResolving)
        XCTAssertTrue(store.state.isLoading)
        XCTAssertEqual(store.state.currentItem?.title, "甲")
        await store.receive(\.trackResolved)
        await store.finish()
        XCTAssertFalse(store.state.isResolving)
        XCTAssertTrue(store.state.isLoading, "拿到地址后仍要等播放器就绪")
        let item = try XCTUnwrap(store.state.currentItem)
        var tick = PlayerState(currentItem: item, isPlaying: true, isBuffering: true)
        await store.send(.playerStateUpdated(tick))
        XCTAssertTrue(store.state.isLoading)
        tick.isBuffering = false
        await store.send(.playerStateUpdated(tick))
        XCTAssertFalse(store.state.isLoading)
        tick.isBuffering = true
        await store.send(.playerStateUpdated(tick))
        XCTAssertTrue(store.state.isLoading, "播放中重新缓冲")
        await store.send(.pauseButtonTapped)
        XCTAssertFalse(store.state.isLoading)
        tick.isPlaying = false
        await store.send(.playerStateUpdated(tick))
        XCTAssertFalse(store.state.isLoading)
    }

    func testPauseDuringResolutionIgnoresLateResultAndRetries() async {
        let clock = TestClock()
        let url = URL(string: "https://example.com/a.mp3")!
        let played = LockIsolated<[String]>([])
        let store = TestStore(initialState: PlayerFeature.State()) {
            PlayerFeature()
        } withDependencies: {
            $0.trackResolver.resolve = { _, _ in
                try await clock.sleep(for: .seconds(1))
                return ResolvedAudio(audioURL: url)
            }
            $0.playerClient.play = { item in played.withValue { $0.append(item.id) } }
        }
        store.exhaustivity = .off
        await store.send(.playQueue(tracks: [QueueTrack(id: "a", sutraId: "s", title: "甲")],
                                    startIndex: 0, startPosition: 0))
        await store.send(.pauseButtonTapped)
        await store.send(.trackResolved(itemId: "a", audio: ResolvedAudio(audioURL: url)))
        XCTAssertFalse(store.state.isLoading)
        XCTAssertFalse(store.state.isPlaying)
        XCTAssertTrue(played.value.isEmpty)
        await store.send(.playButtonTapped)
        XCTAssertTrue(store.state.isResolving)
        await clock.advance(by: .seconds(1))
        await store.receive(\.trackResolved)
        await store.finish()
        XCTAssertEqual(played.value, ["a"])
    }

    func testSwitchToCachedTrackCancelsPendingResolution() async {
        let clock = TestClock()
        let url = URL(string: "https://example.com/b.mp3")!
        let played = LockIsolated<[String]>([])
        let store = TestStore(initialState: PlayerFeature.State()) {
            PlayerFeature()
        } withDependencies: {
            $0.trackResolver.resolve = { _, _ in
                try await clock.sleep(for: .seconds(2))
                throw TrackResolveError.accessDenied
            }
            $0.playerClient.play = { item in played.withValue { $0.append(item.id) } }
        }
        store.exhaustivity = .off
        await store.send(.playQueue(tracks: [
            QueueTrack(id: "a", sutraId: "s", title: "甲"),
            QueueTrack(id: "b", sutraId: "s", title: "乙", audioURL: url)
        ], startIndex: 0, startPosition: 0))
        await store.send(.nextTrack)
        await clock.advance(by: .seconds(2))
        await store.finish()
        XCTAssertEqual(played.value, ["b"])
        XCTAssertNil(store.state.toast)
        XCTAssertTrue(store.state.isLoading)
        await store.send(.playerStateUpdated(PlayerState(currentItem: store.state.currentItem, isPlaying: true)))
        XCTAssertFalse(store.state.isLoading)
        let old = PlayerItem(id: "a", url: url, title: "甲", artist: nil, imageUrl: nil)
        await store.send(.playerStateUpdated(PlayerState(currentItem: old, isPlaying: true, isBuffering: true)))
        XCTAssertFalse(store.state.isLoading)
        XCTAssertEqual(store.state.currentItem?.id, "b")
    }

    func testResolutionAndEngineFailureAllowRetry() async {
        let url = URL(string: "https://example.com/a.mp3")!
        let attempts = LockIsolated(0)
        let store = TestStore(initialState: PlayerFeature.State()) {
            PlayerFeature()
        } withDependencies: {
            $0.trackResolver.resolve = { _, _ in
                if attempts.withValue({ $0 += 1; return $0 }) == 1 {
                    throw TrackResolveError.message("断网")
                }
                return ResolvedAudio(audioURL: url)
            }
        }
        store.exhaustivity = .off
        await store.send(.playQueue(tracks: [QueueTrack(id: "a", sutraId: "s", title: "甲")],
                                    startIndex: 0, startPosition: 0))
        await store.receive(\.playbackFailed)
        XCTAssertFalse(store.state.isLoading)
        XCTAssertFalse(store.state.isPlaying)
        await store.send(.playButtonTapped)
        await store.receive(\.trackResolved)
        await store.finish()
        await store.send(.playerStateUpdated(PlayerState(currentItem: store.state.currentItem, error: "断网")))
        XCTAssertFalse(store.state.isLoading)
        XCTAssertFalse(store.state.isPlaying)
        await store.send(.playButtonTapped)
        XCTAssertTrue(store.state.isLoading)
        await store.receive(\.trackResolved)
        await store.finish()
        XCTAssertEqual(attempts.value, 3)
        XCTAssertNil(store.state.error)
    }

    func testQueueAdvancesAndReports() async {
        let audioA = URL(string: "https://example.com/a.mp3")!
        let audioB = URL(string: "https://example.com/b.mp3")!
        let tracks = [
            QueueTrack(id: "a", sutraId: "s", title: "甲", audioURL: audioA),
            QueueTrack(id: "b", sutraId: "s", title: "乙")
        ]
        let played = PlayedBox()
        let store = TestStore(initialState: PlayerFeature.State()) {
            PlayerFeature()
        } withDependencies: {
            $0.playerClient.play = { played.items.append($0) }
            $0.playerClient.playerStateStream = { AsyncStream { $0.finish() } }
            $0.trackResolver.resolve = { _, itemId in
                ResolvedAudio(audioURL: itemId == "b" ? audioB : audioA)
            }
            $0.trackResolver.localFile = { _ in nil }
            $0.nowPlayingClient.commands = { AsyncStream { $0.finish() } }
            $0.library.reportStudyCompleted = { _ in true }
        }
        store.exhaustivity = .off

        await store.send(.playQueue(tracks: tracks, startIndex: 0, startPosition: 0))
        await store.finish()
        XCTAssertEqual(played.items.map(\.id), ["a"])

        await store.send(.nextTrack)
        await store.finish()
        XCTAssertEqual(store.state.index, 1)
        XCTAssertEqual(played.items.map(\.id), ["a", "b"])
    }

    func testFinishedTrackAdvances() async {
        let audio = URL(string: "https://example.com/a.mp3")!
        let store = TestStore(initialState: PlayerFeature.State()) {
            PlayerFeature()
        } withDependencies: {
            $0.playerClient.play = { _ in }
            $0.playerClient.playerStateStream = { AsyncStream { $0.finish() } }
            $0.trackResolver.resolve = { _, _ in ResolvedAudio(audioURL: audio) }
            $0.trackResolver.localFile = { _ in nil }
            $0.nowPlayingClient.commands = { AsyncStream { $0.finish() } }
            $0.library.reportStudyCompleted = { _ in true }
        }
        store.exhaustivity = .off
        await store.send(.playQueue(tracks: [
            QueueTrack(id: "a", sutraId: "s", title: "甲", audioURL: audio),
            QueueTrack(id: "b", sutraId: "s", title: "乙")
        ], startIndex: 0, startPosition: 0))
        await store.skipReceivedActions()
        await store.send(.playerStateUpdated(PlayerState(
            currentItem: PlayerItem(id: "a", url: audio, title: "甲", artist: nil, imageUrl: nil),
            currentTime: 10,
            duration: 10,
            didFinish: true
        )))
        await store.receive(\.trackDidFinish)
        await store.receive(\.trackResolved)
        await store.skipReceivedActions()
        XCTAssertEqual(store.state.index, 1)
    }

    private func advanceState() -> PlayerFeature.State {
        var state = signedState()
        state.queue.append(QueueTrack(id: "b", sutraId: "s", title: "乙"))
        state.currentTime = state.duration
        state.isPlaying = false
        state.didFinish = true
        return state
    }

    func testAutoAdvanceAuthFailureKeepsFinishedTrackStoppedUntilManualNext() async {
        for mode in [PlayMode.loop, .sequential] {
            var state = advanceState()
            state.playMode = mode
            let requests = LockIsolated(0)
            let starts = LockIsolated<[String]>([])
            let audio = ResolvedAudio(audioURL: freshURL)
            let store = TestStore(initialState: state) { PlayerFeature() } withDependencies: {
                $0.date.now = now
                $0.trackResolver.resolve = { _, id in
                    XCTAssertEqual(id, "b")
                    let count = requests.withValue { $0 += 1; return $0 }
                    if count == 1 { throw NetworkError.apiError("HTTP status 401") }
                    return audio
                }
                $0.playerClient.play = { item in starts.withValue { $0.append(item.id) } }
                $0.playerClient.resume = { XCTFail("不能恢复已播完的上一集") }
                $0.playerClient.playFrom = { _, _ in XCTFail("不能重新起播上一集") }
            }
            store.exhaustivity = .off
            await store.send(.trackDidFinish)
            await store.receive(\.playbackFailed)
            await store.finish()
            XCTAssertEqual(requests.value, 1)
            XCTAssertTrue(starts.value.isEmpty)
            XCTAssertEqual(store.state.playMode, mode)
            XCTAssertEqual(store.state.currentItem?.id, "a")
            XCTAssertEqual(store.state.currentTime, 7200)
            XCTAssertEqual(store.state.duration, 7200)
            XCTAssertTrue(store.state.didFinish)
            XCTAssertFalse(store.state.isPlaying)
            XCTAssertFalse(store.state.isLoading)
            XCTAssertNil(store.state.resumeSeek)
            await store.send(.nextTrack)
            await store.receive(\.trackResolved)
            await store.finish()
            XCTAssertEqual(starts.value, ["b"])
        }
    }

    func testAutoAdvanceRetriesTransportOnceAndPlaysNext() async {
        let clock = TestClock()
        let requests = LockIsolated(0)
        let starts = LockIsolated<[String]>([])
        let audio = ResolvedAudio(audioURL: freshURL)
        let store = TestStore(initialState: advanceState()) { PlayerFeature() } withDependencies: {
            $0.date.now = now
            $0.continuousClock = clock
            $0.trackResolver.resolve = { _, id in
                XCTAssertEqual(id, "b")
                if requests.withValue({ $0 += 1; return $0 }) == 1 { throw NetworkError.transport("offline") }
                return audio
            }
            $0.playerClient.play = { item in starts.withValue { $0.append(item.id) } }
        }
        store.exhaustivity = .off
        await store.send(.trackDidFinish)
        await clock.advance(by: .seconds(1))
        await store.receive(\.trackResolved)
        await store.finish()
        XCTAssertEqual(requests.value, 2)
        XCTAssertEqual(starts.value, ["b"])
    }

    func testAutoAdvanceOfflineStopsAfterOneRetryAndRespectsPause() async {
        for pause in [false, true] {
            let clock = TestClock()
            let requests = LockIsolated(0)
            var state = advanceState()
            state.didFinish = false // 跳过片尾触发的切歌也不能重播。
            let store = TestStore(initialState: state) { PlayerFeature() } withDependencies: {
                $0.date.now = now
                $0.continuousClock = clock
                $0.trackResolver.resolve = { _, _ in
                    requests.withValue { $0 += 1 }
                    throw NetworkError.transport("offline")
                }
                $0.playerClient.play = { _ in XCTFail() }
                $0.playerClient.playFrom = { _, _ in XCTFail() }
            }
            store.exhaustivity = .off
            await store.send(.trackDidFinish)
            await clock.advance(by: .milliseconds(500))
            XCTAssertEqual(requests.value, 1)
            if pause { await store.send(.pauseButtonTapped) }
            await clock.advance(by: .seconds(2))
            if !pause { await store.receive(\.playbackFailed) }
            await store.finish()
            XCTAssertEqual(requests.value, pause ? 1 : 2)
            XCTAssertFalse(store.state.isPlaying)
            XCTAssertFalse(store.state.isResolving)
            XCTAssertEqual(store.state.currentItem?.id, pause ? "b" : "a")
        }
    }

    func testLocalPlaybackPreparesCredentialAndCloseClearsIt() async {
        let active = LockIsolated<[Bool]>([])
        let store = TestStore(initialState: PlayerFeature.State()) { PlayerFeature() } withDependencies: {
            $0.trackResolver.setPlaybackActive = { value in active.withValue { $0.append(value) } }
            $0.trackResolver.localFile = { _ in URL(fileURLWithPath: "/tmp/a.mp3") }
        }
        store.exhaustivity = .off
        let tracks = [QueueTrack(id: "a", sutraId: "s", title: "甲")]
        await store.send(.playQueue(tracks: tracks, startIndex: 0, startPosition: 0))
        await store.send(.closeBarTapped)
        await store.send(.playQueue(tracks: tracks, startIndex: 0, startPosition: 0))
        await store.send(.sessionEnded)
        await store.finish()
        XCTAssertEqual(active.value, [true, false, true, false])
    }

    func testDeniedAfterReverseRestoresTrackAndPositionWithoutCountingFailedTrack() async {
        let clock = TestClock()
        let history = LockIsolated<[String]>([])
        let played = LockIsolated<[String]>([])
        var state = PlayerFeature.State()
        state.queue = [
            QueueTrack(id: "a", sutraId: "s", title: "甲", audioURL: URL(string: "https://example.com/a.mp3")),
            QueueTrack(id: "b", sutraId: "s", title: "乙"),
            QueueTrack(id: "c", sutraId: "s", title: "丙")
        ]
        state.currentTime = 90
        let store = TestStore(initialState: state) { PlayerFeature() } withDependencies: {
            $0.trackResolver.resolve = { _, _ in
                try await clock.sleep(for: .seconds(1))
                throw TrackResolveError.accessDenied
            }
            $0.trackResolver.reportHistory = { id, _ in history.withValue { $0.append(id) } }
            $0.trackResolver.markPlayed = { id in played.withValue { $0.append(id) } }
        }
        store.exhaustivity = .off
        await store.send(.nextTrack)
        await store.send(.reverseQueue)
        await clock.advance(by: .seconds(1))
        await store.receive(\.playbackDenied)
        await store.skipReceivedActions()
        XCTAssertEqual(store.state.index, 2)
        XCTAssertEqual(store.state.currentItem?.id, "a")
        XCTAssertEqual(store.state.currentTime, 90)
        XCTAssertEqual(store.state.resumeSeek, 90)
        XCTAssertEqual(history.value, ["a"])
        XCTAssertTrue(played.value.isEmpty)
    }

    func testStartIsCountedOnceOnlyAfterBuffering() async {
        let played = LockIsolated<[String]>([])
        let history = LockIsolated<[String]>([])
        let store = TestStore(initialState: PlayerFeature.State()) { PlayerFeature() } withDependencies: {
            $0.trackResolver.reportHistory = { id, _ in history.withValue { $0.append(id) } }
            $0.trackResolver.markPlayed = { id in played.withValue { $0.append(id) } }
        }
        store.exhaustivity = .off
        let track = QueueTrack(id: "a", sutraId: "s", title: "甲", audioURL: URL(string: "https://example.com/a.mp3"))
        await store.send(.playQueue(tracks: [track], startIndex: 0, startPosition: 0))
        var tick = PlayerState(currentItem: store.state.currentItem, isPlaying: true, isBuffering: true)
        await store.send(.playerStateUpdated(tick))
        XCTAssertTrue(played.value.isEmpty)
        XCTAssertTrue(history.value.isEmpty)
        tick.isBuffering = false
        await store.send(.playerStateUpdated(tick))
        await store.send(.playerStateUpdated(tick))
        await store.finish()
        XCTAssertEqual(played.value, ["a"])
        XCTAssertEqual(history.value, ["a"])
    }

    func testSessionEndedStopsWithoutWritingOldHistory() async {
        var state = PlayerFeature.State()
        state.queue = [QueueTrack(id: "a", sutraId: "s", title: "甲")]
        state.isPlaying = true
        state.showFullPlayer = true
        let stopped = LockIsolated(false)
        let store = TestStore(initialState: state) { PlayerFeature() } withDependencies: {
            $0.playerClient.stop = { stopped.setValue(true) }
            $0.trackResolver.reportHistory = { _, _ in XCTFail("退出后不应上报历史") }
        }
        store.exhaustivity = .off
        await store.send(.sessionEnded)
        await store.finish()
        XCTAssertTrue(stopped.value)
        XCTAssertTrue(store.state.queue.isEmpty)
        XCTAssertFalse(store.state.isPlaying)
        XCTAssertFalse(store.state.showFullPlayer)
    }

    func testDeniedNextDoesNotStayOnBlockedTrack() async {
        let audio = URL(string: "https://example.com/a.mp3")!
        let store = TestStore(initialState: PlayerFeature.State()) {
            PlayerFeature()
        } withDependencies: {
            $0.playerClient.play = { _ in }
            $0.playerClient.pause = {}
            $0.playerClient.playerStateStream = { AsyncStream { $0.finish() } }
            $0.trackResolver.resolve = { _, _ in throw TrackResolveError.accessDenied }
            $0.trackResolver.localFile = { _ in nil }
            $0.nowPlayingClient.commands = { AsyncStream { $0.finish() } }
            $0.library.reportStudyCompleted = { _ in true }
        }
        store.exhaustivity = .off
        await store.send(.playQueue(tracks: [
            QueueTrack(id: "a", sutraId: "s", title: "甲", audioURL: audio),
            QueueTrack(id: "b", sutraId: "s", title: "乙")
        ], startIndex: 0, startPosition: 0))
        await store.skipReceivedActions()
        await store.send(.nextTrack)
        await store.receive(\.playbackDenied)
        await store.skipReceivedActions()
        XCTAssertEqual(store.state.index, 0)
        XCTAssertEqual(store.state.currentItem?.id, "a")
        XCTAssertEqual(store.state.toast, "暂无收听权限")
    }

    func testPreviousGoesToPreviousEpisodeEvenAfterPlayingPastThreeSeconds() async {
        let audioA = URL(string: "https://example.com/a.mp3")!
        let audioB = URL(string: "https://example.com/b.mp3")!
        var initial = PlayerFeature.State()
        initial.queue = [
            QueueTrack(id: "a", sutraId: "s", title: "甲", audioURL: audioA),
            QueueTrack(id: "b", sutraId: "s", title: "乙", audioURL: audioB)
        ]
        initial.index = 1
        initial.currentItem = PlayerItem(id: "b", url: audioB, title: "乙", artist: nil, imageUrl: nil, sutraId: "s")
        initial.currentTime = 42
        initial.isPlaying = true

        let played = PlayedBox()
        let seeks = LockIsolated<[Double]>([])
        let store = TestStore(initialState: initial) {
            PlayerFeature()
        } withDependencies: {
            $0.playerClient.play = { played.items.append($0) }
            $0.playerClient.seek = { seconds in seeks.withValue { $0.append(seconds) } }
            $0.playerClient.playerStateStream = { AsyncStream { $0.finish() } }
            $0.trackResolver.localFile = { _ in nil }
            $0.nowPlayingClient.commands = { AsyncStream { $0.finish() } }
            $0.library.reportStudyCompleted = { _ in true }
        }
        store.exhaustivity = .off

        await store.send(.previousTrack)
        await store.skipReceivedActions()
        await store.finish()

        XCTAssertEqual(store.state.index, 0)
        XCTAssertEqual(store.state.currentItem?.id, "a")
        XCTAssertEqual(played.items.map(\.id), ["a"])
        XCTAssertTrue(seeks.value.isEmpty)
    }

    func testManualNextInShuffleStaysSequential() async {
        var state = PlayerFeature.State()
        state.playMode = .shuffle
        state.queue = [
            QueueTrack(id: "a", sutraId: "s", title: "1"),
            QueueTrack(id: "b", sutraId: "s", title: "2"),
            QueueTrack(id: "c", sutraId: "s", title: "3")
        ]
        state.index = 0
        let store = TestStore(initialState: state) {
            PlayerFeature()
        } withDependencies: {
            $0.playerClient.play = { _ in }
            $0.playerClient.pause = {}
            $0.playerClient.playerStateStream = { AsyncStream { $0.finish() } }
            $0.trackResolver.localFile = { _ in nil }
            $0.trackResolver.resolve = { _, itemId in
                ResolvedAudio(audioURL: URL(string: "https://example.com/\(itemId).mp3")!)
            }
            $0.nowPlayingClient.commands = { AsyncStream { $0.finish() } }
            $0.library.reportStudyCompleted = { _ in true }
        }
        store.exhaustivity = .off
        await store.send(.nextTrack)
        await store.skipReceivedActions()
        XCTAssertEqual(store.state.index, 1)
        XCTAssertEqual(store.state.currentItem?.id, "b")
    }

    func testNextIgnoresStaleEngineTicks() async {
        let audioA = URL(string: "https://example.com/a.mp3")!
        let audioB = URL(string: "https://example.com/b.mp3")!
        let played = PlayedBox()
        let store = TestStore(initialState: PlayerFeature.State()) {
            PlayerFeature()
        } withDependencies: {
            $0.playerClient.play = { played.items.append($0) }
            $0.playerClient.pause = {}
            $0.playerClient.playerStateStream = { AsyncStream { $0.finish() } }
            $0.trackResolver.resolve = { _, itemId in
                ResolvedAudio(audioURL: itemId == "b" ? audioB : audioA)
            }
            $0.trackResolver.localFile = { _ in nil }
            $0.nowPlayingClient.commands = { AsyncStream { $0.finish() } }
            $0.library.reportStudyCompleted = { _ in true }
        }
        store.exhaustivity = .off
        await store.send(.playQueue(tracks: [
            QueueTrack(id: "a", sutraId: "s", title: "甲", audioURL: audioA),
            QueueTrack(id: "b", sutraId: "s", title: "乙", audioURL: audioB)
        ], startIndex: 0, startPosition: 0))
        await store.skipReceivedActions()
        await store.send(.nextTrack)
        await store.skipReceivedActions()
        // Stale tick for the previous item must not pull the queue back.
        await store.send(.playerStateUpdated(PlayerState(
            currentItem: PlayerItem(id: "a", url: audioA, title: "甲", artist: nil, imageUrl: nil),
            isPlaying: true,
            currentTime: 12,
            duration: 100
        )))
        XCTAssertEqual(store.state.index, 1)
        XCTAssertEqual(store.state.currentItem?.id, "b")
        XCTAssertEqual(played.items.map(\.id).last, "b")
    }

    func testNextPlaysResolvedTrackAndKeepsFallbackLyrics() async {
        let audioA = URL(string: "https://example.com/a.mp3")!
        let audioB = URL(string: "https://example.com/b.mp3")!
        let lyricB = URL(string: "https://example.com/b.lrc")!
        let calls = CallLog()
        let store = TestStore(initialState: PlayerFeature.State()) {
            PlayerFeature()
        } withDependencies: {
            $0.playerClient.play = { calls.entries.append("play:\($0.id)") }
            $0.playerClient.pause = { calls.entries.append("pause") }
            $0.playerClient.playerStateStream = { AsyncStream { $0.finish() } }
            $0.trackResolver.resolve = { _, _ in ResolvedAudio(audioURL: audioB) }
            $0.trackResolver.localFile = { _ in nil }
            $0.trackResolver.reportHistory = { _, _ in }
            $0.nowPlayingClient.commands = { AsyncStream { $0.finish() } }
            $0.library.reportStudyCompleted = { _ in true }
        }
        store.exhaustivity = .off
        await store.send(.playQueue(tracks: [
            QueueTrack(id: "a", sutraId: "s", title: "甲", audioURL: audioA),
            QueueTrack(id: "b", sutraId: "s", title: "乙", explanationLyricURL: lyricB)
        ], startIndex: 0, startPosition: 0))
        await store.finish()
        calls.entries.removeAll()

        await store.send(.nextTrack)
        await store.receive(\.trackResolved)
        await store.finish()
        XCTAssertEqual(calls.entries, ["pause", "play:b"])
        XCTAssertEqual(store.state.currentItem?.url, audioB)
        XCTAssertEqual(store.state.queue[1].explanationLyricURL, lyricB)
        XCTAssertFalse(store.state.isResolving)
    }

    func testSingleModeReplaysOnFinish() async {
        let audio = URL(string: "https://example.com/a.mp3")!
        var seekSeconds: [Double] = []
        let store = TestStore(initialState: PlayerFeature.State()) {
            PlayerFeature()
        } withDependencies: {
            $0.playerClient.play = { _ in }
            $0.playerClient.seek = { seekSeconds.append($0) }
            $0.playerClient.resume = {}
            $0.playerClient.playerStateStream = { AsyncStream { $0.finish() } }
            $0.trackResolver.localFile = { _ in nil }
            $0.nowPlayingClient.commands = { AsyncStream { $0.finish() } }
            $0.library.reportStudyCompleted = { _ in true }
        }
        store.exhaustivity = .off
        await store.send(.playQueue(tracks: [
            QueueTrack(id: "a", sutraId: "s", title: "甲", audioURL: audio)
        ], startIndex: 0, startPosition: 0))
        await store.skipReceivedActions()
        await store.send(.cyclePlayMode)
        await store.send(.cyclePlayMode)
        await store.send(.cyclePlayMode)
        XCTAssertEqual(store.state.playMode, .single)
        await store.send(.trackDidFinish)
        await store.finish()
        XCTAssertEqual(store.state.index, 0)
        XCTAssertEqual(seekSeconds.last, 0)
    }

    func testEpisodeSleepTimerPausesInsteadOfAdvancing() async {
        var paused = false
        var state = PlayerFeature.State()
        state.queue = [
            QueueTrack(id: "a", sutraId: "s", title: "1"),
            QueueTrack(id: "b", sutraId: "s", title: "2")
        ]
        let store = TestStore(initialState: state) {
            PlayerFeature()
        } withDependencies: {
            $0.playerClient.pause = { paused = true }
        }
        await store.send(.setSleepTimer(.episodes(1))) {
            $0.sleepTimer = .episodes(1)
            $0.toast = "播完本集后关闭"
        }
        await store.send(.trackDidFinish) {
            $0.sleepTimer = nil
        }
        XCTAssertTrue(paused)
        XCTAssertEqual(store.state.index, 0)
    }

    func testMinuteSleepTimerCountsDownAndPauses() async {
        let clock = TestClock()
        let store = TestStore(initialState: PlayerFeature.State()) {
            PlayerFeature()
        } withDependencies: {
            $0.continuousClock = clock
            $0.playerClient.pause = {}
            $0.trackResolver.reportHistory = { _, _ in }
        }
        store.exhaustivity = .off
        await store.send(.setSleepTimer(.minutes(1))) {
            $0.sleepTimer = .minutes(1)
            $0.sleepSecondsLeft = 60
        }
        await clock.advance(by: .seconds(60))
        await store.receive(\.pauseButtonTapped)
        XCTAssertNil(store.state.sleepTimer)
        XCTAssertNil(store.state.sleepSecondsLeft)
    }

    func testCloseBarStopsPlaybackAndClearsItem() async {
        var stopped = false
        var state = PlayerFeature.State()
        state.queue = [QueueTrack(id: "a", sutraId: "s", title: "1")]
        state.currentItem = PlayerItem(id: "a", url: URL(string: "about:blank")!, title: "1", artist: nil, imageUrl: nil)
        state.isPlaying = true
        state.isBuffering = true
        let store = TestStore(initialState: state) {
            PlayerFeature()
        } withDependencies: {
            $0.playerClient.stop = { stopped = true }
            $0.trackResolver.reportHistory = { _, _ in }
        }
        store.exhaustivity = .off
        await store.send(.closeBarTapped)
        await store.finish()
        XCTAssertTrue(stopped)
        XCTAssertFalse(store.state.isLoading)
        XCTAssertNil(store.state.currentItem)
        XCTAssertTrue(store.state.queue.isEmpty)
        // A late engine tick must not bring the bar back.
        await store.send(.playerStateUpdated(PlayerState(
            currentItem: PlayerItem(id: "a", url: URL(string: "about:blank")!, title: "1", artist: nil, imageUrl: nil),
            isPlaying: true
        )))
        XCTAssertNil(store.state.currentItem)
    }

    func testDownloadCurrentResolvesSignedLyricsEvenWhenAudioURLIsFresh() async {
        let audio = URL(string: "https://example.com/a.mp3")!
        let unsigned = URL(string: "https://htz-sutra.oss-cn-shanghai.aliyuncs.com/old.lrc")!
        let signedOriginal = URL(string: "https://htz-sutra.oss-cn-shanghai.aliyuncs.com/original.lrc?sig=1")!
        let signedExplanation = URL(string: "https://htz-sutra.oss-cn-shanghai.aliyuncs.com/explain.lrc?sig=2")!
        var state = PlayerFeature.State()
        state.queue = [QueueTrack(
            id: "a",
            sutraId: "s",
            title: "甲",
            audioURL: audio,
            originalLyricURL: unsigned,
            explanationLyricURL: unsigned,
            expiresAt: Date().addingTimeInterval(3600)
        )]
        state.currentItem = PlayerItem(id: "a", url: audio, title: "甲", artist: nil, imageUrl: nil, sutraId: "s")
        let captured = LockIsolated<DownloadRequest?>(nil)
        let resolved = LockIsolated(0)
        let store = TestStore(initialState: state) {
            PlayerFeature()
        } withDependencies: {
            $0.downloads.isDownloaded = { _ in false }
            $0.downloads.download = { request in captured.setValue(request) }
            $0.trackResolver.resolve = { _, _ in
                resolved.withValue { $0 += 1 }
                return ResolvedAudio(
                    audioURL: audio,
                    originalLyricURL: signedOriginal,
                    explanationLyricURL: signedExplanation
                )
            }
        }
        store.exhaustivity = .off

        await store.send(.downloadCurrent)
        await store.receive(\.downloadQueued)
        await store.finish()

        XCTAssertEqual(resolved.value, 1)
        XCTAssertEqual(captured.value?.originalLyricURL, signedOriginal)
        XCTAssertEqual(captured.value?.explanationLyricURL, signedExplanation)
        XCTAssertEqual(captured.value?.remoteURL, audio)
    }

    func testFullPlayerDismissOnlyClosesFromLeftEdgeSwipe() {
        XCTAssertTrue(FullPlayerDismiss.isEdgeStart(12))
        XCTAssertFalse(FullPlayerDismiss.isEdgeStart(40))
        XCTAssertTrue(FullPlayerDismiss.shouldClose(
            translation: CGSize(width: 96, height: 10),
            predicted: CGSize(width: 110, height: 12)
        ))
        XCTAssertTrue(FullPlayerDismiss.shouldClose(
            translation: CGSize(width: 36, height: 4),
            predicted: CGSize(width: 180, height: 8)
        ))
        XCTAssertFalse(FullPlayerDismiss.shouldClose(
            translation: CGSize(width: 40, height: 6),
            predicted: CGSize(width: 70, height: 8)
        ))
        XCTAssertFalse(FullPlayerDismiss.shouldClose(
            translation: CGSize(width: 90, height: 120),
            predicted: CGSize(width: 100, height: 140)
        ))
    }

    func testLyricFetcherRejectsErrorPages() {
        XCTAssertTrue(LyricFetcher.isUsableLyric(Data("[00:01.00]字幕\n".utf8)))
        XCTAssertFalse(LyricFetcher.isUsableLyric(Data("<html>denied</html>".utf8)))
        XCTAssertFalse(LyricFetcher.isUsableLyric(Data()))
    }

    func testPlayerFeedbackUsesToastAndKeepsFullPlayerOpen() async {
        var state = PlayerFeature.State()
        state.showFullPlayer = true
        state.queue = [QueueTrack(id: "a", sutraId: "s", title: "1")]
        let store = TestStore(initialState: state) {
            PlayerFeature()
        } withDependencies: {
            $0.downloads.isDownloaded = { _ in true }
        }
        await store.send(.cyclePlayMode) {
            $0.playMode = .shuffle
            $0.toast = PlayMode.shuffle.title
        }
        await store.send(.downloadCurrent) {
            $0.toast = "已下载"
        }
        XCTAssertTrue(store.state.showFullPlayer)
    }

    func testReverseQueueKeepsCurrentTrack() async {
        var state = PlayerFeature.State()
        state.queue = ["a", "b", "c"].map { QueueTrack(id: $0, sutraId: "s", title: $0) }
        state.index = 0
        let store = TestStore(initialState: state) { PlayerFeature() }
        await store.send(.reverseQueue) {
            $0.queue = ["c", "b", "a"].map { QueueTrack(id: $0, sutraId: "s", title: $0) }
            $0.index = 2
            $0.isQueueDescending = true
        }
    }

    func testPlaylistRowFavoriteAndDownloadStates() async {
        var state = PlayerFeature.State()
        state.queue = ["a", "b"].map { QueueTrack(id: $0, sutraId: "s", title: $0) }
        let store = TestStore(initialState: state) {
            PlayerFeature()
        } withDependencies: {
            $0.library.favorites = { [FavoriteItem(id: "b", serverId: "srv-b", sutraItemId: "b", sutraId: "s", title: "b", sutraName: "", cover: "")] }
            $0.library.addFavorite = { _ in }
            $0.library.deleteFavorite = { _ in }
            $0.downloads.updates = {
                AsyncStream { continuation in
                    continuation.yield([DownloadRecord(id: "a", title: "a", state: .finished), DownloadRecord(id: "b", title: "b", state: .paused)])
                    continuation.finish()
                }
            }
        }
        store.exhaustivity = .off

        await store.send(.playlistAppeared)
        await store.receive(\.queueFavoritesLoaded)
        await store.receive(\.downloadsUpdated)
        XCTAssertEqual(store.state.queueFavorites, ["b": "srv-b"])
        XCTAssertEqual(store.state.downloadedIDs, ["a"])

        // Un-favorite b, favorite a: only the tapped row changes.
        await store.send(.toggleQueueFavorite(1))
        await store.receive(\.queueFavoriteToggled)
        XCTAssertNil(store.state.queueFavorites["b"])
        await store.send(.toggleQueueFavorite(0))
        await store.receive(\.queueFavoriteToggled)
        XCTAssertNotNil(store.state.queueFavorites["a"])
        await store.send(.playlistDisappeared)
    }

    func testDownloadedTrackLoadsSavedLyricsOffline() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let lrc = dir.appendingPathComponent("a.lrc")
        try "[00:01.00]离线字幕\n".write(to: lrc, atomically: true, encoding: .utf8)
        let audio = dir.appendingPathComponent("a.mp3")

        let store = TestStore(initialState: PlayerFeature.State()) {
            PlayerFeature()
        } withDependencies: {
            $0.playerClient.play = { _ in }
            $0.playerClient.playerStateStream = { AsyncStream { $0.finish() } }
            $0.trackResolver.localFile = { _ in audio }
            $0.trackResolver.localLyric = { _, kind in kind == .explanation ? lrc : nil }
            $0.trackResolver.resolve = { _, _ in throw TrackResolveError.message("offline") }
            $0.nowPlayingClient.commands = { AsyncStream { $0.finish() } }
        }
        store.exhaustivity = .off

        await store.send(.playQueue(
            tracks: [QueueTrack(id: "a", sutraId: "s", title: "甲")],
            startIndex: 0,
            startPosition: 0
        ))
        await store.receive(\.lyricsLoaded)
        XCTAssertEqual(store.state.lyricLines.map(\.text), ["离线字幕"])
    }

    func testPickingTheLoadedEpisodeOpensPlayerAndResumesOnlyWhenPaused() async {
        let audio = URL(string: "https://example.com/a.mp3")!
        let played = PlayedBox()
        let resumes = LockIsolated(0)
        let track = QueueTrack(id: "a", sutraId: "s", title: "甲", audioURL: audio)

        func makeStore(isPlaying: Bool) -> TestStoreOf<PlayerFeature> {
            var initial = PlayerFeature.State()
            initial.queue = [track, QueueTrack(id: "b", sutraId: "s", title: "乙")]
            initial.index = 0
            initial.currentItem = PlayerItem(id: "a", url: audio, title: "甲", artist: nil, imageUrl: nil, sutraId: "s")
            initial.currentTime = 42
            initial.isPlaying = isPlaying
            let store = TestStore(initialState: initial) {
                PlayerFeature()
            } withDependencies: {
                $0.playerClient.play = { played.items.append($0) }
                $0.playerClient.resume = { resumes.withValue { $0 += 1 } }
                $0.trackResolver.localFile = { _ in nil }
            }
            store.exhaustivity = .off
            return store
        }

        // Paused: opens the player and continues from the same spot.
        let paused = makeStore(isPlaying: false)
        await paused.send(.playRequested(tracks: [track], startIndex: 0, present: true, startPosition: 0))
        await paused.receive(\.playButtonTapped)
        await paused.receive(\.openFullPlayer)
        await paused.finish()
        XCTAssertTrue(paused.state.showFullPlayer)
        XCTAssertEqual(resumes.value, 1)
        XCTAssertEqual(paused.state.currentTime, 42)
        XCTAssertEqual(paused.state.queue.count, 2)

        // Playing: only opens the player.
        let playing = makeStore(isPlaying: true)
        await playing.send(.playRequested(tracks: [track], startIndex: 0, present: true, startPosition: 0))
        await playing.receive(\.openFullPlayer)
        await playing.finish()
        XCTAssertTrue(playing.state.showFullPlayer)
        XCTAssertEqual(resumes.value, 1)
        XCTAssertTrue(played.items.isEmpty)
    }

    func testPlayRequestedWithCueReplacesQueueAndSeeks() async {
        let audio = URL(string: "https://example.com/a.mp3")!
        let track = QueueTrack(id: "a", sutraId: "s", title: "甲", audioURL: audio)
        var initial = PlayerFeature.State()
        // 当前在播「乙」；搜索命中「甲」带定位 → 换队列并起播定位（不是同集原地 seek）。
        initial.queue = [track, QueueTrack(id: "b", sutraId: "s", title: "乙", audioURL: audio)]
        initial.index = 1
        initial.currentItem = PlayerItem(id: "b", url: audio, title: "乙", artist: nil, imageUrl: nil, sutraId: "s")
        initial.currentTime = 42
        initial.isPlaying = true

        let searchTracks = [
            QueueTrack(id: "a", sutraId: "s", title: "甲", audioURL: audio, cueSeconds: 90),
            QueueTrack(id: "c", sutraId: "s2", title: "丙", audioURL: audio, cueSeconds: 12),
        ]
        let store = TestStore(initialState: initial) {
            PlayerFeature()
        } withDependencies: {
            $0.playerClient.play = { _ in }
            $0.playerClient.seek = { _ in }
            $0.playerClient.playFrom = { _, _ in }
            $0.playerClient.resume = {}
            $0.playerClient.playerStateStream = { AsyncStream { $0.finish() } }
            $0.trackResolver.localFile = { _ in nil }
            $0.nowPlayingClient.commands = { AsyncStream { $0.finish() } }
            $0.library.reportStudyCompleted = { _ in true }
        }
        store.exhaustivity = .off

        await store.send(.playRequested(tracks: searchTracks, startIndex: 0, present: true, startPosition: 90))
        await store.skipReceivedActions()
        await store.finish()

        XCTAssertEqual(store.state.queue.map(\.id), ["a", "c"])
        XCTAssertEqual(store.state.resumeSeek, 90)
        XCTAssertTrue(store.state.showFullPlayer)
    }

    func testSameEpisodeHistoryResumeDoesNotSeekBackToLastPause() async {
        let audio = URL(string: "https://example.com/a.mp3")!
        let track = QueueTrack(id: "a", sutraId: "s", title: "甲", audioURL: audio)
        var initial = PlayerFeature.State()
        initial.queue = [track, QueueTrack(id: "b", sutraId: "s", title: "乙")]
        initial.index = 0
        initial.currentItem = PlayerItem(id: "a", url: audio, title: "甲", artist: nil, imageUrl: nil, sutraId: "s")
        initial.currentTime = 200
        initial.duration = 600
        initial.isPlaying = true

        let seeks = LockIsolated<[Double]>([])
        let plays = LockIsolated(0)
        let store = TestStore(initialState: initial) {
            PlayerFeature()
        } withDependencies: {
            $0.playerClient.play = { _ in plays.withValue { $0 += 1 } }
            $0.playerClient.playFrom = { _, _ in plays.withValue { $0 += 1 } }
            $0.playerClient.seek = { seconds in seeks.withValue { $0.append(seconds) } }
            $0.playerClient.resume = {}
            $0.playerClient.playerStateStream = { AsyncStream { $0.finish() } }
            $0.trackResolver.localFile = { _ in nil }
            $0.nowPlayingClient.commands = { AsyncStream { $0.finish() } }
            $0.library.reportStudyCompleted = { _ in true }
        }
        store.exhaustivity = .off

        // 专辑列表点正在播放的这一集时，会带上收听历史里的上次暂停点。
        await store.send(.playRequested(tracks: [track], startIndex: 0, present: true, startPosition: 84))
        await store.skipReceivedActions()
        await store.finish()

        XCTAssertTrue(seeks.value.isEmpty, "正在播放的这一集不能跳回上次暂停点")
        XCTAssertEqual(plays.value, 0)
        XCTAssertEqual(store.state.currentTime, 200)
        XCTAssertTrue(store.state.showFullPlayer)
    }

    func testSameEpisodeSecondCueSeeksInPlaceWithoutRestarting() async {
        let audio = URL(string: "https://example.com/a.mp3")!
        let track = QueueTrack(id: "a", sutraId: "s", title: "甲", audioURL: audio)
        var initial = PlayerFeature.State()
        initial.queue = [track, QueueTrack(id: "b", sutraId: "s", title: "乙")]
        initial.index = 0
        initial.currentItem = PlayerItem(id: "a", url: audio, title: "甲", artist: nil, imageUrl: nil, sutraId: "s")
        initial.currentTime = 42
        initial.duration = 600
        initial.isPlaying = true

        let seeks = LockIsolated<[Double]>([])
        let plays = LockIsolated(0)
        let playFroms = LockIsolated(0)
        let secondHit = [
            QueueTrack(id: "a", sutraId: "s", title: "甲", cueSeconds: 120),
            QueueTrack(id: "b", sutraId: "s", title: "乙", audioURL: audio),
        ]
        let store = TestStore(initialState: initial) {
            PlayerFeature()
        } withDependencies: {
            $0.playerClient.play = { _ in plays.withValue { $0 += 1 } }
            $0.playerClient.playFrom = { _, _ in playFroms.withValue { $0 += 1 } }
            $0.playerClient.seek = { seconds in seeks.withValue { $0.append(seconds) } }
            $0.playerClient.resume = {}
            $0.playerClient.playerStateStream = { AsyncStream { $0.finish() } }
            $0.trackResolver.localFile = { _ in nil }
            $0.nowPlayingClient.commands = { AsyncStream { $0.finish() } }
            $0.library.reportStudyCompleted = { _ in true }
        }
        store.exhaustivity = .off

        await store.send(.playRequested(tracks: secondHit, startIndex: 0, present: true, startPosition: 120))
        await store.skipReceivedActions()
        await store.finish()

        XCTAssertEqual(seeks.value, [120])
        XCTAssertEqual(plays.value, 0, "同一集已在播时不要重开")
        XCTAssertEqual(playFroms.value, 0)
        XCTAssertEqual(store.state.currentTime, 120)
        XCTAssertEqual(store.state.queue[0].audioURL, audio)
        XCTAssertNil(store.state.resumeSeek)
        XCTAssertTrue(store.state.showFullPlayer)
        XCTAssertEqual(store.state.queue.map(\.id), ["a", "b"])
    }

    func testPlayRequestedWithCueStartsAtCueInsteadOfPlayingFromZeroThenSeeking() async {
        let audio = URL(string: "https://example.com/a.mp3")!
        let started = LockIsolated<[(String, Double)]>([])
        let seeks = LockIsolated<[Double]>([])
        let plays = LockIsolated(0)
        let tracks = [QueueTrack(id: "a", sutraId: "s", title: "甲", audioURL: audio, cueSeconds: 90)]
        let store = TestStore(initialState: PlayerFeature.State()) {
            PlayerFeature()
        } withDependencies: {
            $0.playerClient.play = { _ in plays.withValue { $0 += 1 } }
            $0.playerClient.seek = { seconds in seeks.withValue { $0.append(seconds) } }
            $0.playerClient.playFrom = { item, cue in started.withValue { $0.append((item.id, cue)) } }
            $0.playerClient.resume = {}
            $0.playerClient.playerStateStream = { AsyncStream { $0.finish() } }
            $0.trackResolver.localFile = { _ in nil }
            $0.nowPlayingClient.commands = { AsyncStream { $0.finish() } }
            $0.library.reportStudyCompleted = { _ in true }
        }
        store.exhaustivity = .off

        await store.send(.playRequested(tracks: tracks, startIndex: 0, present: false, startPosition: 90))
        await store.skipReceivedActions()
        await store.finish()

        XCTAssertEqual(started.value.map(\.0), ["a"])
        XCTAssertEqual(started.value.map(\.1), [90])
        XCTAssertEqual(plays.value, 0, "不能先 play 再 seek：会先从头出声")
        XCTAssertTrue(seeks.value.isEmpty)
    }

    func testLyricParser() {
        let parsed = LyricParser.parse("[00:01.50]第一句\n[00:03]第二句\n")
        XCTAssertEqual(parsed.map(\.text), ["第一句", "第二句"])
        XCTAssertEqual(parsed[0].millisecond, 1500)
        XCTAssertEqual(parsed[1].millisecond, 3000)
        let plain = LyricParser.lines(from: "哪三个方向呢\n第一个是生理的健康\n")
        XCTAssertEqual(plain.map(\.text), ["哪三个方向呢", "第一个是生理的健康"])
    }

    func testActiveLyricScanOncePerTick() {
        let lines = (0..<800).map { LyricLine(millisecond: $0 * 500, text: "讲解") }
        let start = CFAbsoluteTimeGetCurrent()
        for _ in 0..<4 {
            _ = lines.lastIndex { $0.millisecond <= 200_000 }
        }
        let milliseconds = (CFAbsoluteTimeGetCurrent() - start) * 1000
        XCTAssertLessThan(milliseconds, 5)
    }

    func testDidFinishAdvancesInLoopEvenWhenDurationDiffersByMoreThanTwoSeconds() async {
        let audioA = URL(string: "https://example.com/a.mp3")!
        let audioB = URL(string: "https://example.com/b.mp3")!
        var initial = PlayerFeature.State()
        initial.playMode = .loop
        let store = TestStore(initialState: initial) {
            PlayerFeature()
        } withDependencies: {
            $0.playerClient.play = { _ in }
            $0.playerClient.pause = {}
            $0.playerClient.playerStateStream = { AsyncStream { $0.finish() } }
            $0.trackResolver.localFile = { _ in nil }
            $0.trackResolver.resolve = { _, _ in ResolvedAudio(audioURL: audioB) }
            $0.nowPlayingClient.commands = { AsyncStream { $0.finish() } }
            $0.library.reportStudyCompleted = { _ in true }
        }
        store.exhaustivity = .off

        await store.send(.playQueue(tracks: [
            QueueTrack(id: "a", sutraId: "s", title: "甲", audioURL: audioA),
            QueueTrack(id: "b", sutraId: "s", title: "乙", audioURL: audioB)
        ], startIndex: 0, startPosition: 0))
        await store.skipReceivedActions()

        // VBR MP3 实际流比头部时长短 3 秒时仍会触发 didFinish，应照常切下一集而非停在暂停。
        await store.send(.playerStateUpdated(PlayerState(
            currentItem: PlayerItem(id: "a", url: audioA, title: "甲", artist: nil, imageUrl: nil),
            isPlaying: false,
            currentTime: 602,
            duration: 605,
            didFinish: true
        )))
        await store.receive(\.trackDidFinish)
        await store.skipReceivedActions()
        XCTAssertEqual(store.state.index, 1)
    }

    func testRemoteTogglePlayPauseSwitchesState() async {
        let paused = LockIsolated(0)
        let resumed = LockIsolated(0)
        var initial = PlayerFeature.State()
        initial.isPlaying = true
        initial.queue = [QueueTrack(id: "a", sutraId: "s", title: "甲", audioURL: URL(string: "https://example.com/a.mp3")!)]
        let store = TestStore(initialState: initial) {
            PlayerFeature()
        } withDependencies: {
            $0.playerClient.pause = { paused.withValue { $0 += 1 } }
            $0.playerClient.resume = { resumed.withValue { $0 += 1 } }
            $0.playerClient.playerStateStream = { AsyncStream { $0.finish() } }
            $0.nowPlayingClient.commands = { AsyncStream { $0.finish() } }
        }
        store.exhaustivity = .off

        await store.send(.remoteCommand(.togglePlayPause))
        await store.receive(\.pauseButtonTapped)
        await store.finish()
        XCTAssertEqual(paused.value, 1)

        await store.send(.playerStateUpdated(PlayerState(
            currentItem: PlayerItem(id: "a", url: URL(string: "https://example.com/a.mp3")!, title: "甲", artist: nil, imageUrl: nil),
            isPlaying: false
        )))
        await store.send(.remoteCommand(.togglePlayPause))
        await store.receive(\.playButtonTapped)
        await store.finish()
        XCTAssertEqual(resumed.value, 1)
    }

    func testCorruptedLocalFileFallsBackToRemoteOnce() async {
        let localURL = URL(fileURLWithPath: "/tmp/corrupted.mp3")
        let remoteURL = URL(string: "https://example.com/remote.mp3")!
        let removedIds = LockIsolated<[String]>([])
        let hasLocal = LockIsolated(true)
        let played = LockIsolated<[URL]>([])

        let store = TestStore(initialState: PlayerFeature.State()) {
            PlayerFeature()
        } withDependencies: {
            $0.playerClient.play = { item in played.withValue { $0.append(item.url) } }
            $0.playerClient.playFrom = { item, _ in played.withValue { $0.append(item.url) } }
            $0.playerClient.pause = {}
            $0.playerClient.playerStateStream = { AsyncStream { $0.finish() } }
            $0.trackResolver.localFile = { _ in hasLocal.value ? localURL : nil }
            $0.trackResolver.removeCorruptedLocalFile = { id in
                removedIds.withValue { $0.append(id) }
                hasLocal.setValue(false)
            }
            $0.trackResolver.resolve = { _, _ in ResolvedAudio(audioURL: remoteURL) }
            $0.nowPlayingClient.commands = { AsyncStream { $0.finish() } }
            $0.library.reportStudyCompleted = { _ in true }
        }
        store.exhaustivity = .off

        await store.send(.playQueue(tracks: [
            QueueTrack(id: "a", sutraId: "s", title: "甲")
        ], startIndex: 0, startPosition: 0))
        await store.skipReceivedActions()
        XCTAssertEqual(played.value, [localURL])

        await store.send(.playerStateUpdated(PlayerState(
            currentItem: PlayerItem(id: "a", url: localURL, title: "甲", artist: nil, imageUrl: nil),
            isPlaying: false,
            error: "Cannot Open"
        )))
        await store.receive(\.trackResolved)
        await store.skipReceivedActions()
        await store.finish()

        XCTAssertEqual(removedIds.value, ["a"])
        XCTAssertEqual(played.value, [localURL, remoteURL])
    }
}

final class MiniPlayerMarqueeTests: XCTestCase {
    func testTitleLoopsContinuouslyWithFollowingCopy() {
        let textWidth = 300.0
        let boxWidth = 180.0
        let distance = MiniPlayerMarquee.repeatDistance(textWidth: textWidth, boxWidth: boxWidth)
        XCTAssertEqual(distance, 360, accuracy: 0.001)

        func frame(_ elapsed: Double) -> (offset: Double, leftFade: Double) {
            MiniPlayerMarquee.frame(elapsed: elapsed, textWidth: textWidth, boxWidth: boxWidth)
        }

        XCTAssertEqual(frame(0).offset, 0, accuracy: 0.001)
        XCTAssertEqual(frame(0).leftFade, 0, accuracy: 0.001)
        XCTAssertEqual(frame(2).offset, 2 * MiniPlayerMarquee.speed, accuracy: 0.001)
        XCTAssertEqual(frame(2).leftFade, 1, accuracy: 0.001)

        let travel = distance / MiniPlayerMarquee.speed
        let beforeEnd = frame(travel - 0.01)
        XCTAssertEqual(distance - beforeEnd.offset, 0.01 * MiniPlayerMarquee.speed, accuracy: 0.001)
        XCTAssertEqual(beforeEnd.leftFade, 0, accuracy: 0.001)
        XCTAssertEqual(frame(travel + 0.6).offset, 0, accuracy: 0.001)

        let nextCycle = travel + MiniPlayerMarquee.restartPause
        XCTAssertEqual(frame(nextCycle + 2).offset, frame(2).offset, accuracy: 0.001)

        let short = MiniPlayerMarquee.frame(elapsed: 2, textWidth: 100, boxWidth: boxWidth)
        XCTAssertEqual(short.offset, 0)
    }
}

private final class PlayedBox: @unchecked Sendable {
    var items: [PlayerItem] = []
}

private final class CallLog: @unchecked Sendable {
    var entries: [String] = []
}
