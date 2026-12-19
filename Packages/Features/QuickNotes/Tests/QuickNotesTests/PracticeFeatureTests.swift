import ComposableArchitecture
import NetworkKit
import XCTest
@testable import QuickNotes

@MainActor
final class PracticeFeatureTests: XCTestCase {
    private let calendar = NoteCalendar.calendar

    private func date(_ day: Int, _ hour: Int = 12, _ minute: Int = 0, month: Int = 11) -> Date {
        NoteCalendar.date(year: 2026, month: month, day: day, hour: hour, minute: minute)
    }

    private func taps(_ n: Int, _ stage: WaitStage, on day: Date) -> [WaitEntry] {
        (0..<n).map { WaitEntry(id: UUID(), occurredAt: day.addingTimeInterval(Double($0)), stage: stage) }
    }

    private func store(
        practice: PracticeStoreClient = .testValue,
        wait: WaitStoreClient = .testValue,
        listen: Int? = nil,
        now: Date? = nil
    ) -> TestStore<PracticeFeature.State, PracticeFeature.Action> {
        let store = TestStore(initialState: PracticeFeature.State()) {
            PracticeFeature()
        } withDependencies: {
            $0.practiceStore = practice
            $0.waitStore = wait
            $0.listenTime = ListenTimeClient(todayMinutes: { listen })
            $0.date.now = now ?? date(11)
        }
        store.exhaustivity = .off
        return store
    }

    func testFirstEditAfterMidnightUsesNewDay() async {
        let practice = PracticeStoreClient.testValue
        let store = store(practice: practice, now: date(11))
        await store.send(.onAppear)
        await store.receive(\.loaded)
        await store.send(.minutesChanged(.move, 18))
        store.dependencies.date.now = date(12)
        await store.send(.minutesChanged(.move, 25))
        await store.receive(\.onAppear)
        await store.receive(\.loaded)
        XCTAssertEqual(practice.all().first { $0.id == "2026-11-11" }?.moveMinutes, 18)
        XCTAssertEqual(practice.all().first { $0.id == "2026-11-12" }?.moveMinutes, 25)
    }

    func testTodayStartsEmpty() async {
        let store = store()
        await store.send(.onAppear)
        await store.receive(\.loaded)
        XCTAssertEqual(store.state.breakdown.displayTotal, 0)
        XCTAssertEqual(store.state.day.id, "2026-11-11")
    }

    func testWaitCountAndGoalComeFromTheWaitModule() async {
        let wait = WaitStoreClient.testValue
        taps(15, .chengRen, on: date(11)).forEach(wait.add)
        wait.saveStage(.chengRen)
        let store = store(wait: wait)
        await store.send(.onAppear)
        await store.receive(\.loaded)
        XCTAssertEqual(store.state.waitCount, 15)
        XCTAssertEqual(store.state.waitGoal, 30)
        XCTAssertEqual(store.state.breakdown.points(for: .emotion), 8, accuracy: 0.01)
    }

    func testSleepAndWakeAreFilledPickedAndCleared() async {
        let practice = PracticeStoreClient.testValue
        let store = store(practice: practice)
        await store.send(.onAppear)
        await store.receive(\.loaded)

        await store.send(.sleepFilled)
        XCTAssertEqual(store.state.breakdown.points(for: .sleep), 12, accuracy: 0.01, "21:30 last night, 5:30 not yet filled")
        await store.send(.wakeFilled)
        XCTAssertEqual(store.state.breakdown.points(for: .sleep), 24, accuracy: 0.01)

        // An evening time picked today still lands on the night before.
        await store.send(.sleepPicked(date(11, 22, 0)))
        let sleep = try! XCTUnwrap(store.state.day.sleepAt)
        XCTAssertEqual(calendar.component(.day, from: sleep), 10)
        XCTAssertEqual(store.state.breakdown.points(for: .sleep), 9 + 12, accuracy: 0.01)

        await store.send(.sleepCleared)
        XCTAssertNil(store.state.day.sleepAt)
        XCTAssertEqual(practice.all().first?.sleepAt, nil, "cleared and saved")
    }

    func testEveryChangeIsSavedAtOnce() async {
        let practice = PracticeStoreClient.testValue
        let store = store(practice: practice)
        await store.send(.onAppear)
        await store.receive(\.loaded)
        await store.send(.minutesChanged(.zuoFirst, 90))
        await store.send(.minutesChanged(.zhanFirst, 30))
        await store.send(.mealChanged(.breakfast, .seven))
        await store.send(.snacksToggled)

        XCTAssertEqual(practice.all().count, 1, "one record per day, updated in place")
        let saved = try! XCTUnwrap(practice.all().first)
        XCTAssertEqual(saved.zuoFirstMinutes, 90)
        XCTAssertEqual(saved.zhanFirstMinutes, 30)
        XCTAssertEqual(saved.breakfast, .seven)
        XCTAssertTrue(saved.noSnacks)
        XCTAssertEqual(saved.touchedMinuteGroups, [.zuo, .zhan])
        XCTAssertEqual(store.state.breakdown.points(for: .zuo), 15, accuracy: 0.01)
        XCTAssertEqual(store.state.breakdown.points(for: .zhan), 6, accuracy: 0.01)
        XCTAssertEqual(store.state.breakdown.points(for: .diet), 4, accuracy: 0.01)

        // 清成 0 仍算动过，同步才能把十年持志里的旧值盖掉。
        await store.send(.minutesChanged(.zhanFirst, 0))
        XCTAssertEqual(practice.all().first?.zhanFirstMinutes, 0)
        XCTAssertTrue(practice.all().first?.hasTouched(.zhan) == true)
    }

    func testMinutesNeverGoNegative() async {
        let store = store()
        await store.send(.onAppear)
        await store.receive(\.loaded)
        await store.send(.minutesChanged(.move, -5))
        XCTAssertEqual(store.state.day.moveMinutes, 0)
        XCTAssertTrue(store.state.day.hasTouched(.move))
    }

    func testTodayLoadsWhatWasSavedEarlier() async {
        let practice = PracticeStoreClient.testValue
        var saved = PracticeDay(dayStart: date(11))
        saved.classicMinutes = 40
        practice.upsert(saved)
        practice.upsert(PracticeDay(dayStart: date(10)))
        let store = store(practice: practice)
        await store.send(.onAppear)
        await store.receive(\.loaded)
        XCTAssertEqual(store.state.day.classicMinutes, 40)
    }

    func testListeningHintFillsClassicMinutesWithoutLoweringThem() async {
        let store = store(listen: 25)
        await store.send(.onAppear)
        await store.receive(\.loaded)
        XCTAssertEqual(store.state.listenMinutes, 25)
        await store.send(.fillListenTapped)
        XCTAssertEqual(store.state.day.classicMinutes, 25)

        await store.send(.minutesChanged(.classic, 40))
        await store.send(.fillListenTapped)
        XCTAssertEqual(store.state.day.classicMinutes, 40, "never lower than what was typed")
    }

    func testNoHintWhenNothingWasListenedTo() async {
        let store = store(listen: nil)
        await store.send(.onAppear)
        await store.receive(\.loaded)
        XCTAssertNil(store.state.listenMinutes)
        await store.send(.fillListenTapped)
        XCTAssertEqual(store.state.day.classicMinutes, 0)
    }

    func testAFullDayShowsTheTopPhrase() async {
        let wait = WaitStoreClient.testValue
        taps(20, .wide, on: date(11)).forEach(wait.add)
        wait.saveStage(.wide)
        let store = store(wait: wait)
        await store.send(.onAppear)
        await store.receive(\.loaded)
        await store.send(.sleepFilled)
        await store.send(.wakeFilled)
        await store.send(.minutesChanged(.zuoFirst, 120))
        await store.send(.minutesChanged(.zhanFirst, 30))
        await store.send(.minutesChanged(.zhanSecond, 30))
        await store.send(.minutesChanged(.classic, 60))
        await store.send(.minutesChanged(.move, 30))
        for meal in [PracticeFeature.Meal.breakfast, .lunch, .dinner] { await store.send(.mealChanged(meal, .seven)) }
        await store.send(.snacksToggled)
        await store.send(.additivesToggled)
        XCTAssertEqual(store.state.breakdown.displayTotal, 100)
        XCTAssertEqual(ScoreCopy.phrase(for: store.state.breakdown.displayTotal), "满面春风")
    }

    func testClassicCombinesReadAndAutoListenMinutes() async {
        let practice = PracticeStoreClient.testValue
        let store = store(practice: practice, listen: 40)
        await store.send(.onAppear)
        await store.receive(\.loaded)
        XCTAssertEqual(store.state.day.classicStudyMinutes, 40)
        await store.send(.minutesChanged(.classic, 20))
        XCTAssertEqual(store.state.breakdown.points(for: .classic), 12, accuracy: 0.01)
    }

    func testCheckInPayloadMapsAllFieldsAndKeepsExisting() {
        var day = PracticeDay(dayStart: date(11))
        day.sleepAt = date(11, 21, 20)
        day.wakeAt = date(11, 5, 25)
        day.zuoFirstMinutes = 90
        day.zuoSecondMinutes = 60
        day.zhanFirstMinutes = 30
        day.zhanSecondMinutes = 30
        day.classicMinutes = 20
        day.classicReadTitle = "中庸"
        day.classicStudyMinutes = 40
        day.classicStudyAlbumNames = ["黄庭经", "道德经"]
        day.moveMinutes = 30

        let context = CheckInContext(
            templateId: "tpl_1",
            titles: ["静坐", "站桩", "诵读经典", "经典学习", "宽两秒", "早睡", "早起", "运动", "自定义项"],
            existing: ["share": "今天很安宁", "note": "备注", "value9": "已完成", "sutraStudy": "旧名字"]
        )
        let fields = PracticeCheckInSync.buildPayload(
            userId: "u_1",
            day: day,
            waitCount: 25,
            stage: .chengRen,
            context: context,
            now: date(11, 20, 0)
        )
        XCTAssertEqual(fields["userId"], "u_1")
        XCTAssertEqual(fields["templateId"], "tpl_1")
        XCTAssertEqual(fields["date"], "2026-11-11")
        XCTAssertEqual(fields["value1"], "90+60")
        XCTAssertEqual(fields["value2"], "30+30")
        XCTAssertEqual(fields["value3"], "20")
        XCTAssertEqual(fields["value4"], "40")
        XCTAssertEqual(fields["value5"], "25")
        XCTAssertEqual(fields["value6"], "1")
        XCTAssertEqual(fields["value7"], "1")
        XCTAssertEqual(fields["value8"], "30")
        XCTAssertEqual(fields["value9"], "已完成")
        XCTAssertEqual(fields["kuanLiangMiao"], "成人成己")
        XCTAssertEqual(fields["zaoShuiTime"], "21:20")
        XCTAssertEqual(fields["zaoQiTime"], "05:25")
        XCTAssertEqual(fields["share"], "今天很安宁")
        XCTAssertEqual(fields["note"], "备注")
        XCTAssertEqual(fields["sutraRead"], "中庸")
        XCTAssertEqual(fields["sutraStudy"], "黄庭经、道德经")
    }

    func testCheckInPayloadMarksLateSleepAndWakeAsNotDone() {
        var day = PracticeDay(dayStart: date(11))
        day.sleepAt = date(10, 22, 5)
        day.wakeAt = date(11, 6, 1)

        let context = CheckInContext(
            templateId: "tpl_1",
            titles: ["早睡", "早起"],
            existing: [:]
        )
        let fields = PracticeCheckInSync.buildPayload(
            userId: "u_1", day: day, waitCount: 0, stage: .wide, context: context, now: date(11, 20, 0)
        )
        XCTAssertEqual(fields["value1"], "0", "22:00 后睡未做到")
        XCTAssertEqual(fields["value2"], "0", "6:00 后起未做到")
        XCTAssertEqual(fields["zaoShuiTime"], "22:05")
        XCTAssertEqual(fields["zaoQiTime"], "06:01")
    }

    func testCheckInPayloadMapsDietSevenFullMeals() {
        var day = PracticeDay(dayStart: date(11))
        day.breakfast = .seven
        day.lunch = .eight
        day.dinner = .ninePlus

        let mapped = PracticeCheckInSync.buildPayload(
            userId: "u_1",
            day: day,
            waitCount: 0,
            stage: .wide,
            context: .init(templateId: "1", titles: ["七分饱"], existing: ["value1": "旧"]),
            now: date(11, 20, 0)
        )
        XCTAssertEqual(mapped["value1"], "789")

        var partial = PracticeDay(dayStart: date(11))
        partial.breakfast = .seven
        partial.dinner = .ninePlus
        let withUnset = PracticeCheckInSync.buildPayload(
            userId: "u_1",
            day: partial,
            waitCount: 0,
            stage: .wide,
            context: .init(templateId: "1", titles: ["七分饱"], existing: [:]),
            now: date(11, 20, 0)
        )
        XCTAssertEqual(withUnset["value1"], "709", "未记的午写成 0")

        let unset = PracticeCheckInSync.buildPayload(
            userId: "u_1",
            day: PracticeDay(dayStart: date(11)),
            waitCount: 0,
            stage: .wide,
            context: .init(templateId: "1", titles: ["七分饱"], existing: ["value1": "保留"]),
            now: date(11, 20, 0)
        )
        XCTAssertEqual(unset["value1"], "保留", "三餐都未记：保留十年持志已有值")
    }

    func testCheckInPayloadKeepsEveryExistingFieldTheBackendWouldOverwrite() {
        let day = PracticeDay(dayStart: date(11))
        let context = CheckInContext(
            templateId: "tpl_1",
            titles: ["静坐"],
            existing: ["value15": "保留", "value2": "旧站桩", "share": "分享", "extraField": "x"]
        )
        let fields = PracticeCheckInSync.buildPayload(
            userId: "u_1", day: day, waitCount: 0, stage: .wide, context: context, now: date(11, 20, 0)
        )
        XCTAssertEqual(fields["value15"], "保留")
        XCTAssertEqual(fields["extraField"], "x")
        XCTAssertEqual(fields["share"], "分享")
        XCTAssertEqual(fields["value2"], "旧站桩", "模板外的旧值不能被清空")
    }

    /// 页面只存盘，发十年持志交给 CheckInSyncCenter；进度靠 status 通知回写，不再自己发请求。
    func testEditsSaveAndSyncStatusComesFromTheCenter() async {
        let syncCount = LockIsolated(0)
        let enabled = LockIsolated(false)
        let practice = PracticeStoreClient.testValue
        let store = TestStore(initialState: PracticeFeature.State()) {
            PracticeFeature()
        } withDependencies: {
            $0.practiceStore = practice
            $0.waitStore = .testValue
            $0.listenTime = ListenTimeClient(todayMinutes: { nil })
            $0.date.now = date(11)
            $0.practiceCheckIn = PracticeCheckInClient(
                isAutoSyncEnabled: { enabled.value },
                setAutoSyncEnabled: { enabled.setValue($0) },
                sync: { _, _, _, _ in syncCount.withValue { $0 += 1 } }
            )
        }
        store.exhaustivity = .off

        await store.send(.onAppear)
        await store.receive(\.loaded)
        XCTAssertFalse(store.state.isAutoSyncEnabled)
        await store.send(.minutesChanged(.zhanFirst, 30))
        XCTAssertEqual(practice.all().first?.zhanFirstMinutes, 30)
        XCTAssertEqual(syncCount.value, 0, "页面不再自己发十年持志")

        enabled.setValue(true)
        await store.send(.onAppear)
        await store.receive(\.loaded)
        XCTAssertTrue(store.state.isAutoSyncEnabled)
        await store.send(.minutesChanged(.zhanSecond, 30))
        XCTAssertEqual(practice.all().first?.zhanSecondMinutes, 30)
        XCTAssertEqual(syncCount.value, 0, "开着也不走页面请求，交给 CheckInSyncCenter")

        await store.send(.syncStatusChanged(.syncing))
        XCTAssertEqual(store.state.syncStatusText, "正在同步到每日打卡…")
        await store.send(.syncStatusChanged(.succeeded))
        XCTAssertEqual(store.state.syncStatusText, "已同步到每日打卡")
        await store.send(.syncStatusChanged(.failed("网络不好")))
        XCTAssertEqual(store.state.syncStatusText, "同步失败：网络不好")

        // 每日反省一边写一边存，限 15 个字
        await store.send(.reflectionChanged("今天少说一句多听一句，心里慢下来再回应对方"))
        XCTAssertEqual(store.state.day.reflection?.count, PracticeDay.reflectionLimit)
        XCTAssertEqual(practice.all().first?.reflection?.count, PracticeDay.reflectionLimit)
        XCTAssertEqual(syncCount.value, 0)
    }

    func testSyncStatusIsIgnoredWhenTheSwitchIsOff() async {
        let store = TestStore(initialState: PracticeFeature.State()) {
            PracticeFeature()
        } withDependencies: {
            $0.practiceStore = .testValue
            $0.waitStore = .testValue
            $0.listenTime = ListenTimeClient(todayMinutes: { nil })
            $0.date.now = date(11)
            $0.practiceCheckIn = PracticeCheckInClient(
                isAutoSyncEnabled: { false },
                setAutoSyncEnabled: { _ in },
                sync: { _, _, _, _ in }
            )
        }
        store.exhaustivity = .off
        await store.send(.onAppear)
        await store.receive(\.loaded)
        await store.send(.syncStatusChanged(.succeeded))
        XCTAssertNil(store.state.syncStatusText)
    }

    // MARK: hub

    func testHubShowsTodaysScore() async {
        let practice = PracticeStoreClient.testValue
        var day = PracticeDay(dayStart: date(11))
        day.zhanFirstMinutes = 60
        day.moveMinutes = 30
        practice.upsert(day)
        let store = TestStore(initialState: QuickNotesFeature.State()) {
            QuickNotesFeature()
        } withDependencies: {
            $0.practiceStore = practice
            $0.date.now = date(11)
        }
        store.exhaustivity = .off
        await store.send(.onAppear)
        await store.receive(\.practiceScoreLoaded)
        XCTAssertEqual(store.state.practiceScore, 18)
    }

    func testPracticeReminderIsOneOfTheModules() {
        XCTAssertTrue(NoteModule.allCases.contains(.practice))
        XCTAssertEqual(NoteModule.practice.title, "养气功课")
        XCTAssertEqual(NoteModule.practice.defaultReminderMinutes, 21 * 60)
        XCTAssertFalse(NoteModule.practice.reminderBody.contains("还差"))
    }
}
