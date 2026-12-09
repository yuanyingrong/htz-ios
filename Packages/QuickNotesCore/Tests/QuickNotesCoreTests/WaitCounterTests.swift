import XCTest
@testable import QuickNotesCore

final class WaitCounterTests: XCTestCase {
    private var noon: Date { NoteCalendar.date(year: 2026, month: 11, day: 11, hour: 12) }

    private func memoryStore() -> RecordStore<WaitEntry> {
        RecordStore<WaitEntry>(name: "wait", directory: nil, account: { "alice" })
    }

    func testIncrementAddsOneAndReturnsTheCounts() {
        let store = memoryStore()
        // 宽两秒目标 20：不到目标时页面总次数仍显示到昨天的累计（这里没有昨天，所以是 0）
        XCTAssertEqual(WaitCounter.increment(now: noon, store: store, account: "alice"), NoteStats(today: 1, total: 0))
        XCTAssertEqual(WaitCounter.increment(now: noon.addingTimeInterval(5), store: store, account: "alice"), NoteStats(today: 2, total: 0))
        XCTAssertEqual(WaitCounter.stats(now: noon, store: store, account: "alice"), NoteStats(today: 2, total: 0))
    }

    func testSignedOutRecordsNothing() {
        let store = memoryStore()
        XCTAssertNil(WaitCounter.increment(now: noon, store: store, account: nil))
        XCTAssertNil(WaitCounter.increment(now: noon, store: store, account: ""))
        XCTAssertNil(WaitCounter.stats(now: noon, store: store, account: nil))
        XCTAssertTrue(store.all().isEmpty)
    }

    func testStampsTheChosenStage() {
        let store = memoryStore()
        WaitCounter.increment(now: noon, store: store, account: "alice", stage: .daXiao)
        XCTAssertEqual(store.all().first?.stage, .daXiao)
    }

    func testTodayResetsAtMidnightAndCheckInTotalStaysZeroBelowGoal() {
        let store = memoryStore()
        WaitCounter.increment(now: noon, store: store, account: "alice")
        let tomorrow = noon.addingTimeInterval(86_400)
        XCTAssertEqual(WaitCounter.stats(now: tomorrow, store: store, account: "alice"), NoteStats(today: 0, total: 0))
    }

    func testCheckInStyleTotalMatchesH5ThresholdAndChain() {
        let store = memoryStore()
        let day1 = noon
        let day2 = noon.addingTimeInterval(86_400)
        let day3 = noon.addingTimeInterval(86_400 * 2)
        for i in 0..<20 {
            WaitCounter.increment(now: day1.addingTimeInterval(Double(i)), store: store, account: "alice")
        }
        XCTAssertEqual(
            WaitLogic.checkInStyleTotal(store.all(), stage: .wide, now: day1),
            20,
            "第一天到目标：总次数 = 当天"
        )
        for i in 0..<10 {
            WaitCounter.increment(now: day2.addingTimeInterval(Double(i)), store: store, account: "alice")
        }
        XCTAssertEqual(
            WaitLogic.checkInStyleTotal(store.all(), stage: .wide, now: day2),
            0,
            "第二天没到目标：写入打卡的总次数归零"
        )
        XCTAssertEqual(
            WaitLogic.stats(store.all(), stage: .wide, now: day2),
            NoteStats(today: 10, total: 20),
            "页面展示：未达标时总次数仍显示到昨天的累计"
        )
        for i in 0..<20 {
            WaitCounter.increment(now: day3.addingTimeInterval(Double(i)), store: store, account: "alice")
        }
        XCTAssertEqual(
            WaitLogic.checkInStyleTotal(store.all(), stage: .wide, now: day3),
            20,
            "第三天到目标：前一天空档按 0，总次数 = 当天"
        )
        let day4 = noon.addingTimeInterval(86_400 * 3)
        for i in 0..<25 {
            WaitCounter.increment(now: day4.addingTimeInterval(Double(i)), store: store, account: "alice")
        }
        XCTAssertEqual(
            WaitLogic.checkInStyleTotal(store.all(), stage: .wide, now: day4),
            45,
            "连续两天都到目标：20 + 25"
        )
    }

    /// The widget process and the app open the same file separately; each must see the other's writes.
    func testTwoStoresOnTheSameFolderSeeEachOther() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let app = RecordStore<WaitEntry>(name: "wait", directory: dir, account: { "alice" })
        let widget = RecordStore<WaitEntry>(name: "wait", directory: dir, account: { "alice" })

        WaitCounter.increment(now: noon, store: widget, account: "alice")
        XCTAssertEqual(app.all().count, 1)
        WaitCounter.increment(now: noon, store: app, account: "alice")
        XCTAssertEqual(widget.all().count, 2)
    }

    func testEachAccountKeepsItsOwnCount() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let alice = RecordStore<WaitEntry>(name: "wait", directory: dir, account: { "alice" })
        let bob = RecordStore<WaitEntry>(name: "wait", directory: dir, account: { "bob" })
        WaitCounter.increment(now: noon, store: alice, account: "alice")
        XCTAssertEqual(WaitCounter.stats(now: noon, store: bob, account: "bob"), NoteStats(today: 0, total: 0))
    }
}

final class WaitGoalTests: XCTestCase {
    private var noon: Date { NoteCalendar.date(year: 2026, month: 11, day: 11, hour: 12) }

    func testEachStageHasItsOwnDailyGoal() {
        XCTAssertEqual(WaitStage.wide.dailyGoal, 20)
        XCTAssertEqual(WaitStage.chengRen.dailyGoal, 30)
        XCTAssertEqual(WaitStage.daXiao.dailyGoal, 40)
    }

    func testProgressFractionStopsAtFullButTheCountKeepsGoing() {
        XCTAssertEqual(WaitProgress(today: 0, goal: 20).fraction, 0)
        XCTAssertEqual(WaitProgress(today: 5, goal: 20).fraction, 0.25, accuracy: 0.0001)
        XCTAssertFalse(WaitProgress(today: 19, goal: 20).isDone)
        XCTAssertTrue(WaitProgress(today: 20, goal: 20).isDone)
        let over = WaitProgress(today: 27, goal: 20)
        XCTAssertEqual(over.fraction, 1)
        XCTAssertTrue(over.isDone)
        XCTAssertEqual(over.today, 27)
    }

    func testProgressUsesTheStagesGoalAndOnlyTodaysCount() {
        let store = RecordStore<WaitEntry>(name: "wait", directory: nil, account: { "alice" })
        let yesterday = noon.addingTimeInterval(-86_400)
        for i in 0..<3 { WaitCounter.increment(now: noon.addingTimeInterval(Double(i)), store: store, account: "alice") }
        WaitCounter.increment(now: yesterday, store: store, account: "alice")
        XCTAssertEqual(
            WaitCounter.progress(now: noon, store: store, account: "alice", stage: .chengRen),
            WaitProgress(today: 3, goal: 30)
        )
        XCTAssertEqual(
            WaitCounter.progress(now: noon, store: store, account: "alice", stage: .daXiao),
            WaitProgress(today: 3, goal: 40)
        )
    }

    func testSignedOutHasNoProgress() {
        let store = RecordStore<WaitEntry>(name: "wait", directory: nil, account: { "alice" })
        XCTAssertNil(WaitCounter.progress(now: noon, store: store, account: nil))
    }
}
