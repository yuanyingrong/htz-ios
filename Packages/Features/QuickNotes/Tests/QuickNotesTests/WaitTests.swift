import ComposableArchitecture
import XCTest
@testable import QuickNotes

@MainActor
final class WaitTests: XCTestCase {
    private var noon: Date { NoteCalendar.date(year: 2026, month: 11, day: 11, hour: 12) }

    private func entry(_ n: Int, at date: Date, stage: WaitStage = .wide) -> WaitEntry {
        WaitEntry(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000\(n)")!, occurredAt: date, stage: stage)
    }

    func testStatsAndLatestToday() {
        let yesterday = noon.addingTimeInterval(-86_400)
        let all = [entry(1, at: noon), entry(2, at: noon.addingTimeInterval(60)), entry(3, at: yesterday)]
        XCTAssertEqual(WaitLogic.stats(all, now: noon), NoteStats(today: 2, total: 3))
        XCTAssertEqual(WaitLogic.latestToday(all, now: noon)?.id, entry(2, at: noon).id)
        XCTAssertNil(WaitLogic.latestToday([entry(3, at: yesterday)], now: noon))
    }

    func testFirstVisitAsksForAStageOnce() async {
        let seeded = WaitStoreClient.testValue
        let store = TestStore(initialState: WaitFeature.State()) {
            WaitFeature()
        } withDependencies: {
            $0.date.now = noon
            $0.waitStore = seeded
        }
        store.exhaustivity = .off
        await store.send(.onAppear)
        await store.receive(\.stageLoaded)
        XCTAssertTrue(store.state.isStagePickerPresented)
        XCTAssertFalse(store.state.hasChosenStage)

        await store.send(.stageSelected(.chengRen))
        XCTAssertEqual(seeded.stage(), .chengRen)
        XCTAssertFalse(store.state.isStagePickerPresented)

        await store.send(.onAppear)
        await store.receive(\.stageLoaded)
        XCTAssertFalse(store.state.isStagePickerPresented)
        XCTAssertEqual(store.state.stage, .chengRen)
    }

    func testDismissingThePickerKeepsTheDefaultAndStopsAsking() async {
        let seeded = WaitStoreClient.testValue
        let store = TestStore(initialState: WaitFeature.State()) {
            WaitFeature()
        } withDependencies: {
            $0.date.now = noon
            $0.waitStore = seeded
        }
        store.exhaustivity = .off
        await store.send(.onAppear)
        await store.receive(\.stageLoaded)
        await store.send(.pickerDismissed)
        XCTAssertEqual(seeded.stage(), .wide)
    }

    func testPlusCountsAndUndoOnlyRemovesTheLatest() async {
        let seeded = WaitStoreClient.testValue
        let store = TestStore(initialState: WaitFeature.State()) {
            WaitFeature()
        } withDependencies: {
            $0.date.now = noon
            $0.uuid = .incrementing
            $0.waitStore = seeded
        }
        store.exhaustivity = .off
        await store.send(.plusTapped)
        await store.receive(\.loaded)
        await store.send(.plusTapped)
        await store.receive(\.loaded)
        XCTAssertEqual(store.state.stats, NoteStats(today: 2, total: 2))
        XCTAssertTrue(store.state.canUndo)

        await store.send(.undoTapped)
        await store.receive(\.loaded)
        XCTAssertEqual(store.state.stats, NoteStats(today: 1, total: 1))
        await store.send(.undoTapped)
        await store.receive(\.loaded)
        XCTAssertEqual(store.state.stats, NoteStats(today: 0, total: 0))
        XCTAssertFalse(store.state.canUndo)
    }

    func testNoteIsSavedPerDayAndComesBack() async {
        let seeded = WaitStoreClient.testValue
        let store = TestStore(initialState: WaitFeature.State()) {
            WaitFeature()
        } withDependencies: {
            $0.date.now = noon
            $0.waitStore = seeded
        }
        store.exhaustivity = .off
        await store.send(.noteChanged("今天停了一下，心宽了")) { $0.note = "今天停了一下，心宽了" }
        XCTAssertEqual(seeded.note(noon), "今天停了一下，心宽了")
        XCTAssertEqual(seeded.note(noon.addingTimeInterval(-86_400)), "")

        let reopened = TestStore(initialState: WaitFeature.State()) {
            WaitFeature()
        } withDependencies: {
            $0.date.now = noon
            $0.waitStore = seeded
        }
        reopened.exhaustivity = .off
        await reopened.send(.onAppear)
        XCTAssertEqual(reopened.state.note, "今天停了一下，心宽了")
    }

    func testUndoNeverTouchesEarlierDays() async {
        let seeded = WaitStoreClient.testValue
        seeded.add(entry(1, at: noon.addingTimeInterval(-86_400)))
        let store = TestStore(initialState: WaitFeature.State()) {
            WaitFeature()
        } withDependencies: {
            $0.date.now = noon
            $0.waitStore = seeded
        }
        store.exhaustivity = .off
        await store.send(.undoTapped)
        XCTAssertEqual(seeded.all().count, 1)
    }

    func testEveryStageUsesTheSameSentence() {
        XCTAssertEqual(WaitContent.tagline(.wide), "心情来的时候，宽两秒，再继续说话做事。")
        XCTAssertEqual(WaitContent.tagline(.chengRen), "心情来的时候，宽两秒，再做成人成己的事。")
        XCTAssertEqual(WaitContent.tagline(.daXiao), "心情来的时候，宽两秒，做事情时要分大小先后。")
    }

    func testStageIsStampedOnEachTap() async {
        let seeded = WaitStoreClient.testValue
        var state = WaitFeature.State()
        state.stage = .daXiao
        let store = TestStore(initialState: state) {
            WaitFeature()
        } withDependencies: {
            $0.date.now = noon
            $0.uuid = .incrementing
            $0.waitStore = seeded
        }
        store.exhaustivity = .off
        await store.send(.plusTapped)
        await store.receive(\.loaded)
        XCTAssertEqual(seeded.all().first?.stage, .daXiao)
    }

    /// 宽两秒 is not emotion management; none of the words the student reads may say so.
    func testWordingNeverSaysEmotionManagement() {
        let banned = ["情绪管理", "管理情绪", "调节", "控制情绪", "消除", "治疗", "压抑"]
        for text in WaitContent.allText {
            for word in banned {
                XCTAssertFalse(text.contains(word), "「\(text)」含有「\(word)」")
            }
        }
    }

    func testStagesShareTheFirstThreeStepsAndDifferOnTheLast() {
        let first = WaitContent.steps(for: .wide).map(\.title)
        XCTAssertEqual(first, ["觉知心情来了", "用手按着内心", "感受能量自由", "继续说话动作"])
        for stage in [WaitStage.chengRen, .daXiao] {
            let steps = WaitContent.steps(for: stage)
            XCTAssertEqual(steps.count, 4)
            XCTAssertEqual(steps.prefix(3).map(\.title), Array(first.prefix(3)))
        }
        XCTAssertEqual(WaitContent.steps(for: .chengRen).last?.title, "做成人成己的事")
        XCTAssertEqual(WaitContent.steps(for: .daXiao).last?.title, "做事情要大小先后")
    }

    // MARK: daily goal

    func testGoalFollowsTheStage() {
        var state = WaitFeature.State()
        state.stats = NoteStats(today: 7, total: 90)
        state.stage = .wide
        XCTAssertEqual(state.progress, WaitProgress(today: 7, goal: 20))
        state.stage = .chengRen
        XCTAssertEqual(state.progress, WaitProgress(today: 7, goal: 30))
        state.stage = .daXiao
        XCTAssertEqual(state.progress, WaitProgress(today: 7, goal: 40))
    }

    func testReachingTheGoalIsMarkedButTheCountGoesOn() async {
        let seeded = WaitStoreClient.testValue
        for i in 0..<19 {
            seeded.add(WaitEntry(id: UUID(), occurredAt: noon.addingTimeInterval(Double(i)), stage: .wide))
        }
        let store = TestStore(initialState: WaitFeature.State()) {
            WaitFeature()
        } withDependencies: {
            $0.date.now = noon.addingTimeInterval(100)
            $0.uuid = .incrementing
            $0.waitStore = seeded
        }
        store.exhaustivity = .off
        await store.send(.onAppear)
        await store.receive(\.loaded)
        XCTAssertFalse(store.state.progress.isDone)
        await store.send(.plusTapped)
        await store.receive(\.loaded)
        XCTAssertTrue(store.state.progress.isDone)
        await store.send(.plusTapped)
        await store.receive(\.loaded)
        XCTAssertEqual(store.state.progress.today, 21)
        XCTAssertEqual(store.state.progress.fraction, 1)
    }

    func testGoalWordsAreCalm() {
        XCTAssertEqual(WaitContent.goalText(.wide), "每天练习 20 次")
        XCTAssertEqual(WaitContent.goalText(.chengRen), "每天练习 30 次")
        XCTAssertEqual(WaitContent.goalShort(.daXiao), "每天 40 次")
        // No counting down and no "still missing": the checked-wording test covers goalDone and goalLabel too.
        for text in [WaitContent.goalDone, WaitContent.goalLabel] {
            XCTAssertFalse(text.contains("还差"))
            XCTAssertFalse(text.contains("未完成"))
        }
    }

    func testHubShowsTheCurrentStagesGoal() async {
        let seeded = WaitStoreClient.testValue
        seeded.saveStage(.daXiao)
        let store = TestStore(initialState: QuickNotesFeature.State()) {
            QuickNotesFeature()
        } withDependencies: {
            $0.date.now = noon
            $0.waitStore = seeded
        }
        store.exhaustivity = .off
        await store.send(.onAppear)
        await store.receive(\.waitStageLoaded)
        XCTAssertEqual(store.state.waitStage, .daXiao)
        XCTAssertEqual(store.state.waitStage.dailyGoal, 40)
    }
}
