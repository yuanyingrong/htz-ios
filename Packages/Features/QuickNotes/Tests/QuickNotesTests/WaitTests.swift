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
        // 都不到每天 20 次目标 → 总次数 0
        XCTAssertEqual(WaitLogic.stats(all, stage: .wide, now: noon), NoteStats(today: 2, total: 0))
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
        XCTAssertEqual(store.state.stats, NoteStats(today: 2, total: 0))
        XCTAssertEqual(store.state.entryCount, 2)
        XCTAssertTrue(store.state.canUndo)

        await store.send(.undoTapped)
        await store.receive(\.loaded)
        XCTAssertEqual(store.state.stats, NoteStats(today: 1, total: 0))
        XCTAssertEqual(store.state.entryCount, 1)
        await store.send(.undoTapped)
        await store.receive(\.loaded)
        XCTAssertEqual(store.state.stats, NoteStats(today: 0, total: 0))
        XCTAssertEqual(store.state.entryCount, 0)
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

    /// 昨天为止的累计还在、今天没到目标：页面据此说「累计还在」；今天练到目标后这行就不再出现。
    func testCarriedTotalShowsUntilTodaysGoalIsReached() async {
        let seeded = WaitStoreClient.testValue
        for dayOffset in [2, 1] {
            let day = noon.addingTimeInterval(-86_400 * Double(dayOffset))
            for i in 0..<20 {
                seeded.add(WaitEntry(id: UUID(), occurredAt: day.addingTimeInterval(Double(i)), stage: .wide))
            }
        }
        let store = TestStore(initialState: WaitFeature.State()) {
            WaitFeature()
        } withDependencies: {
            $0.date.now = noon
            $0.uuid = .incrementing
            $0.waitStore = seeded
        }
        store.exhaustivity = .off
        await store.send(.onAppear)
        await store.receive(\.stageLoaded)
        XCTAssertEqual(store.state.carried, 40)
        // 未达标：总次数先显示到昨天的累计，和打卡页「累计还在」的感受对齐。
        XCTAssertEqual(store.state.stats, NoteStats(today: 0, total: 40))

        for _ in 0..<20 {
            await store.send(.plusTapped)
            await store.receive(\.loaded)
        }
        XCTAssertTrue(store.state.progress.isDone)
        // 到了目标，总次数 = 累计 + 今天；carried 仍是昨天为止的数。
        XCTAssertEqual(store.state.stats.total, 60)
        XCTAssertEqual(store.state.carried, 40)
    }

    /// 宽两秒的提醒默认开、三档时间可改；别的模块仍默认关、一天一次。
    func testWaitReminderIsOnByDefaultWithThreeAdjustableTimes() {
        XCTAssertTrue(NoteModule.wait.defaultReminderIsOn)
        XCTAssertTrue(NoteModule.wait.usesWaitSlots)
        XCTAssertTrue(ReminderSettingsFeature.State(module: .wait).setting.isOn)
        XCTAssertEqual(ReminderSettingsFeature.State(module: .wait).setting.waitTimes, .standard)
        for module in NoteModule.allCases where module != .wait {
            XCTAssertFalse(module.defaultReminderIsOn)
            XCTAssertFalse(module.usesWaitSlots)
            XCTAssertFalse(ReminderSettingsFeature.State(module: module).setting.isOn)
        }
        XCTAssertEqual(NoteModule.wait.reminderBody, "心情来的时候，宽两秒。")
    }

    func testWaitReminderTimesCanMoveButStayOrdered() async {
        let store = TestStore(initialState: ReminderSettingsFeature.State(module: .wait)) {
            ReminderSettingsFeature()
        } withDependencies: {
            $0.reminders = .testValue
        }
        store.exhaustivity = .off
        await store.send(.minutesChanged(9 * 60))
        XCTAssertEqual(store.state.setting.minutes, 9 * 60)
        await store.send(.eveningMinutesChanged(15 * 60))
        XCTAssertEqual(store.state.setting.eveningMinutes, 15 * 60)
        await store.send(.bedtimeMinutesChanged(21 * 60 + 30))
        XCTAssertEqual(store.state.setting.bedtimeMinutes, WaitReminderTimes.latestBedtime)
        await store.send(.eveningMinutesChanged(8 * 60))
        XCTAssertEqual(store.state.setting.eveningMinutes, 9 * 60 + 1)
    }

    func testOldWaitReminderSettingWithoutSlotsKeepsTheDefaultTimes() throws {
        let data = Data(#"{"isOn":true,"minutes":720}"#.utf8)
        let setting = try JSONDecoder().decode(ReminderSetting.self, from: data)
        XCTAssertTrue(setting.isOn)
        XCTAssertEqual(setting.waitTimes, .standard)
    }

    /// 默认开着的提醒：第一次来到页面时请求通知权限，允许了就排上，拒绝了就关掉并说明。
    func testFirstVisitAsksForNotificationPermissionAndSchedules() async {
        let applied = LockIsolated<[(NoteModule, ReminderSetting)]>([])
        let asked = LockIsolated(0)
        let status = LockIsolated(ReminderAuthorization.notDetermined)
        let store = TestStore(initialState: ReminderSettingsFeature.State(module: .wait)) {
            ReminderSettingsFeature()
        } withDependencies: {
            $0.reminders = ReminderClient(
                authorization: { status.value },
                requestAuthorization: {
                    asked.withValue { $0 += 1 }
                    status.setValue(.allowed)
                    return true
                },
                load: { ReminderSetting(isOn: $0.defaultReminderIsOn, minutes: $0.defaultReminderMinutes) },
                apply: { module, setting in applied.withValue { $0.append((module, setting)) } }
            )
        }
        store.exhaustivity = .off
        await store.send(.onAppear)
        await store.receive(\.loaded)
        XCTAssertEqual(asked.value, 1)
        XCTAssertTrue(store.state.setting.isOn)
        XCTAssertEqual(applied.value.count, 1)
        XCTAssertEqual(applied.value.first?.0, .wait)
        XCTAssertEqual(applied.value.first?.1.isOn, true)

        // 拒绝：关掉并保存，不再假装开着。
        applied.setValue([])
        status.setValue(.denied)
        await store.send(.onAppear)
        await store.receive(\.loaded)
        XCTAssertFalse(store.state.setting.isOn)
        XCTAssertEqual(applied.value.last?.1.isOn, false)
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
        for text in [WaitContent.goalDone, WaitContent.goalLabel, WaitContent.carryHint] {
            XCTAssertFalse(text.contains("还差"))
            XCTAssertFalse(text.contains("倒数"))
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
