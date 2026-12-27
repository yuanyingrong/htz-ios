import ComposableArchitecture
import XCTest
@testable import QuickNotes

@MainActor
final class AlarmFeatureTests: XCTestCase {
    private func store(seeding alarms: [Alarm] = []) -> (TestStore<AlarmListFeature.State, AlarmListFeature.Action>, AlarmStoreClient) {
        let seeded = AlarmStoreClient.testValue
        alarms.forEach(seeded.add)
        let store = TestStore(initialState: AlarmListFeature.State()) {
            AlarmListFeature()
        } withDependencies: {
            $0.alarmStore = seeded
            $0.alarmClient = AlarmClient(reschedule: { AlarmScheduleReport(scheduled: 3) })
        }
        store.exhaustivity = .off
        return (store, seeded)
    }

    private func alarm(_ n: Int, on: Bool = true) -> Alarm {
        Alarm(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000\(String(format: "%02d", n))")!, name: "闹铃 \(n)", isOn: on)
    }

    func testListLoadsAndReportsTheSchedule() async {
        let (store, _) = store(seeding: [alarm(1), alarm(2, on: false)])
        await store.send(.onAppear)
        await store.receive(\.loaded)
        await store.receive(\.reportLoaded)
        XCTAssertEqual(store.state.alarms.count, 2)
        XCTAssertEqual(store.state.report.scheduled, 3)
    }

    func testAtMostNineAlarms() async {
        let nine = (1...9).map { alarm($0) }
        let (store, _) = store(seeding: nine)
        await store.send(.onAppear)
        await store.receive(\.loaded)
        XCTAssertFalse(store.state.canAdd)
        await store.send(.addTapped)
        XCTAssertNil(store.state.editor)
        XCTAssertEqual(store.state.toast, "最多 9 个闹铃")
    }

    func testNewAlarmGetsAnUnusedName() async {
        let (store, _) = store(seeding: [alarm(2)])
        await store.send(.onAppear)
        await store.receive(\.loaded)
        await store.send(.addTapped)
        // 「闹铃 2」 is taken (and so is the count + 1), so the next free name is 「闹铃 3」.
        XCTAssertEqual(store.state.editor?.alarm.name, "闹铃 3")
        XCTAssertEqual(store.state.editor?.isNew, true)
    }

    func testNewAlarmDefaultsToIntervalMode() async {
        let (store, _) = store()
        await store.send(.onAppear)
        await store.receive(\.loaded)
        await store.send(.addTapped)
        let alarm = store.state.editor?.alarm
        XCTAssertEqual(alarm?.mode, .interval)
        XCTAssertEqual(alarm?.intervalMinutes, 60)
        XCTAssertEqual(alarm?.windows.count, 1)
        XCTAssertEqual(alarm?.windows.first?.startMinutes, 9 * 60)
        XCTAssertEqual(alarm?.windows.first?.endMinutes, 18 * 60)
        XCTAssertEqual(store.state.editor?.canSave, true)
    }

    func testPresetsOpenAValidPrefilledEditor() async {
        let (store, _) = store()
        await store.send(.onAppear)
        await store.receive(\.loaded)
        for preset in AlarmPreset.allCases {
            XCTAssertTrue(preset.makeAlarm().isValid, preset.title)
            await store.send(.presetTapped(preset))
            XCTAssertEqual(store.state.editor?.alarm.name, preset.title)
            XCTAssertEqual(store.state.editor?.isNew, true)
        }
    }

    func testPresetRespectsTheAlarmLimit() async {
        let (store, _) = store(seeding: (1...9).map { alarm($0) })
        await store.send(.onAppear)
        await store.receive(\.loaded)
        await store.send(.presetTapped(.hourly))
        XCTAssertNil(store.state.editor)
        XCTAssertEqual(store.state.toast, "最多 9 个闹铃")
    }

    func testSavingANewAlarmAddsItAndReschedules() async {
        let (store, seeded) = store()
        await store.send(.onAppear)
        await store.receive(\.loaded)
        await store.send(.addTapped)
        await store.send(.editor(.presented(.binding(.set(\.alarm.name, "打坐结束")))))
        await store.send(.editor(.presented(.saveTapped)))
        await store.receive(\.editor)
        await store.receive(\.loaded)
        XCTAssertEqual(seeded.all().map(\.name), ["打坐结束"])
        XCTAssertNil(store.state.editor)
    }

    func testEachAlarmIsSwitchedOffIndependently() async {
        let (store, seeded) = store(seeding: [alarm(1), alarm(2)])
        await store.send(.onAppear)
        await store.receive(\.loaded)
        await store.send(.toggled(alarm(1).id, false))
        await store.receive(\.loaded)
        XCTAssertEqual(seeded.all().first { $0.id == alarm(1).id }?.isOn, false)
        XCTAssertEqual(seeded.all().first { $0.id == alarm(2).id }?.isOn, true)
    }

    func testDeleteRemovesOnlyThatAlarm() async {
        let (store, seeded) = store(seeding: [alarm(1), alarm(2)])
        await store.send(.onAppear)
        await store.receive(\.loaded)
        await store.send(.delete(alarm(1).id))
        await store.receive(\.loaded)
        XCTAssertEqual(seeded.all().map(\.id), [alarm(2).id])
    }

    // MARK: editor

    private func editor(_ alarm: Alarm = Alarm(name: "测试")) -> TestStore<AlarmEditFeature.State, AlarmEditFeature.Action> {
        let store = TestStore(initialState: AlarmEditFeature.State(alarm: alarm, isNew: true)) { AlarmEditFeature() }
        store.exhaustivity = .off
        return store
    }

    func testAtMostFiveWindows() async {
        let store = editor()
        for _ in 0..<10 { await store.send(.addWindowTapped) }
        XCTAssertEqual(store.state.alarm.windows.count, AlarmLimits.maxWindows)
        XCTAssertFalse(store.state.canAddWindow)
        XCTAssertEqual(store.state.toast, "最多 5 个时间段")
    }

    func testWindowEndNeverBeforeStartAndNeverPastMidnight() async {
        let store = editor()
        let id = store.state.alarm.windows[0].id
        await store.send(.windowStartChanged(id, 20 * 60))
        XCTAssertEqual(store.state.alarm.windows[0].startMinutes, 20 * 60)
        XCTAssertGreaterThanOrEqual(store.state.alarm.windows[0].endMinutes, 20 * 60)
        await store.send(.windowEndChanged(id, 8 * 60))
        XCTAssertEqual(store.state.alarm.windows[0].endMinutes, 20 * 60, "an end before the start is pulled back to the start")
        XCTAssertTrue(store.state.alarm.windows.allSatisfy(\.isValid))
    }

    func testKeepsAtLeastOneWindowAndOneWeekday() async {
        let store = editor()
        let id = store.state.alarm.windows[0].id
        await store.send(.removeWindow(id))
        XCTAssertEqual(store.state.alarm.windows.count, 1)
        for day in 1...7 { await store.send(.weekdayToggled(day)) }
        XCTAssertEqual(store.state.alarm.weekdays.count, 1)
        XCTAssertTrue(store.state.alarm.isValid)
    }

    func testEmptyNameCannotBeSaved() async {
        var empty = Alarm(name: "  ")
        empty.name = "  "
        let store = editor(empty)
        XCTAssertFalse(store.state.canSave)
        await store.send(.saveTapped)
        XCTAssertEqual(store.state.toast, "请填名称，并检查时间段")
    }

    func testPresetAndCustomIntervals() async {
        let store = editor()
        for minutes in AlarmLimits.intervals + [1, 17, 75, 1440] {
            await store.send(.intervalSelected(minutes))
            XCTAssertEqual(store.state.alarm.intervalMinutes, minutes)
            XCTAssertTrue(store.state.alarm.isValid)
        }
    }

    func testModeSwitchCollapsesWindowsAndClearsTone() async {
        let store = editor()
        let id = store.state.alarm.windows[0].id
        await store.send(.windowStartChanged(id, 9 * 60))
        await store.send(.windowEndChanged(id, 12 * 60))
        await store.send(.modeSelected(.once))
        XCTAssertEqual(store.state.alarm.mode, .once)
        XCTAssertEqual(store.state.alarm.windows[0].startMinutes, 9 * 60)
        XCTAssertEqual(store.state.alarm.windows[0].endMinutes, 9 * 60)
        await store.send(.toneSelected(nil))
        XCTAssertNil(store.state.alarm.tone)
        XCTAssertTrue(store.state.canSave)
        await store.send(.modeSelected(.interval))
        XCTAssertEqual(store.state.alarm.mode, .interval)
        XCTAssertEqual(store.state.alarm.windows[0].startMinutes, 9 * 60)
        XCTAssertEqual(store.state.alarm.windows[0].endMinutes, 10 * 60)
    }

    func testSavedAlarmsRoundTripThroughTheStore() {
        let store = AlarmStoreClient.testValue
        var a = Alarm(name: "放松", tone: .bowl, vibrates: false, volume: 0.3, intervalMinutes: 30,
                      windows: [AlarmWindow(startMinutes: 480, endMinutes: 540), AlarmWindow(startMinutes: 1200, endMinutes: 1260)],
                      weekdays: [2, 4, 6])
        a.isOn = false
        store.add(a)
        XCTAssertEqual(store.all(), [a])
    }
}
