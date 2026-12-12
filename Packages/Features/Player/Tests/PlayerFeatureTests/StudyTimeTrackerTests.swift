import XCTest
@testable import PlayerFeature

final class StudyTimeTrackerTests: XCTestCase {
    private final class Clock: @unchecked Sendable {
        var time: TimeInterval = 100
    }

    private func makeTracker(clock: Clock, user: String? = "u1") -> StudyTimeTracker {
        let suite = "study-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return StudyTimeTracker(defaults: defaults, now: { clock.time }, userId: { user }, reportInterval: 60)
    }

    func testCountsOnlyWhilePlayingAndIgnoresGaps() {
        let clock = Clock()
        let tracker = makeTracker(clock: clock)
        _ = tracker.tick(isPlaying: true)
        clock.time += 1
        _ = tracker.tick(isPlaying: true)
        clock.time += 1
        _ = tracker.tick(isPlaying: true)
        // Paused for a long time: nothing accrues.
        clock.time += 30
        _ = tracker.tick(isPlaying: false)
        clock.time += 30
        _ = tracker.tick(isPlaying: false)
        // A long gap while "playing" (e.g. app suspended) is not counted either.
        clock.time += 10
        _ = tracker.tick(isPlaying: true)
        XCTAssertEqual(tracker.totals().values.reduce(0, +), 2000)
    }

    func testReportDueOnPauseAndEveryInterval() {
        let clock = Clock()
        let tracker = makeTracker(clock: clock)
        XCTAssertEqual(tracker.tick(isPlaying: true), .due) // first tick, never reported
        clock.time += 1
        XCTAssertEqual(tracker.tick(isPlaying: true), .none)
        clock.time += 61
        XCTAssertEqual(tracker.tick(isPlaying: true), .due)
        clock.time += 1
        XCTAssertEqual(tracker.tick(isPlaying: false), .due) // paused
        clock.time += 1
        XCTAssertEqual(tracker.tick(isPlaying: false), .none)
    }

    func testNoAccountMeansNoTracking() {
        let clock = Clock()
        let tracker = makeTracker(clock: clock, user: nil)
        _ = tracker.tick(isPlaying: true)
        clock.time += 1
        _ = tracker.tick(isPlaying: true)
        XCTAssertTrue(tracker.totals().isEmpty)
    }

    func testRecordsUniqueAlbumNamesInOrder() {
        let clock = Clock()
        let tracker = makeTracker(clock: clock)
        _ = tracker.tick(isPlaying: true, albumName: "黄庭经")
        clock.time += 1
        _ = tracker.tick(isPlaying: true, albumName: "黄庭经")
        clock.time += 1
        _ = tracker.tick(isPlaying: true, albumName: "道德经")
        clock.time += 1
        _ = tracker.tick(isPlaying: true, albumName: "  ")
        XCTAssertEqual(tracker.albumNames(), ["黄庭经", "道德经"])
    }

    func testExcludesSleepAlbumFromClassicStudyButKeepsOverallTotals() {
        let clock = Clock()
        let tracker = makeTracker(clock: clock)

        // 黄庭经 2 秒 → 经典 + 总时长
        _ = tracker.tick(isPlaying: true, albumName: "黄庭经")
        clock.time += 1
        _ = tracker.tick(isPlaying: true, albumName: "黄庭经")
        clock.time += 1
        _ = tracker.tick(isPlaying: true, albumName: "黄庭经")
        _ = tracker.tick(isPlaying: false, albumName: "黄庭经")

        // 助眠 2 秒 → 只进总时长
        clock.time += 5
        _ = tracker.tick(isPlaying: true, albumName: "黄庭禅静心助眠养生（站桩静坐）")
        clock.time += 1
        _ = tracker.tick(isPlaying: true, albumName: "黄庭禅静心助眠养生（站桩静坐）")
        clock.time += 1
        _ = tracker.tick(isPlaying: true, albumName: "黄庭禅静心助眠养生（站桩静坐）")
        _ = tracker.tick(isPlaying: false, albumName: "黄庭禅静心助眠养生（站桩静坐）")

        // 道德经 2 秒 → 经典 + 总时长
        clock.time += 5
        _ = tracker.tick(isPlaying: true, albumName: "道德经")
        clock.time += 1
        _ = tracker.tick(isPlaying: true, albumName: "道德经")
        clock.time += 1
        _ = tracker.tick(isPlaying: true, albumName: "道德经")

        XCTAssertEqual(tracker.totals().values.reduce(0, +), 6000)
        XCTAssertEqual(tracker.classicTotals().values.reduce(0, +), 4000)
        XCTAssertEqual(tracker.albumNames(), ["黄庭经", "道德经"])
        XCTAssertTrue(StudyTimeTracker.isExcludedFromClassicStudy("静心助眠养生"))
        XCTAssertTrue(StudyTimeTracker.isExcludedFromClassicStudy("黄庭禅静心助眠养生"))
        XCTAssertFalse(StudyTimeTracker.isExcludedFromClassicStudy("黄庭经"))
    }
}
