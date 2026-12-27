import XCTest
@testable import QuickNotes
import QuickNotesCore

final class AlarmSchedulerTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        c.firstWeekday = 1
        return c
    }

    /// 2026-11-11 is a Wednesday.
    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private func alarm(
        interval: Int = 60,
        windows: [(Int, Int)] = [(9 * 60, 11 * 60)],
        weekdays: Set<Int> = Set(1...7)
    ) -> Alarm {
        Alarm(
            name: "测试",
            intervalMinutes: interval,
            windows: windows.map { AlarmWindow(startMinutes: $0.0, endMinutes: $0.1) },
            weekdays: weekdays
        )
    }

    func testTimesRunFromWindowStartToEndInclusive() {
        XCTAssertEqual(alarm(interval: 60, windows: [(9 * 60, 11 * 60)]).dailyMinutes, [540, 600, 660])
        XCTAssertEqual(alarm(interval: 30, windows: [(9 * 60, 10 * 60)]).dailyMinutes, [540, 570, 600])
        // The end is not reached exactly: the last ring is the last one that fits.
        XCTAssertEqual(alarm(interval: 120, windows: [(9 * 60, 12 * 60)]).dailyMinutes, [540, 660])
        XCTAssertEqual(alarm(interval: 5, windows: [(600, 600)]).dailyMinutes, [600])
    }

    func testWindowsMergeWithoutDuplicates() {
        let a = alarm(interval: 60, windows: [(9 * 60, 10 * 60), (10 * 60, 11 * 60), (20 * 60, 21 * 60)])
        XCTAssertEqual(a.dailyMinutes, [540, 600, 660, 1200, 1260])
    }

    func testNeverCrossesMidnight() {
        let a = alarm(interval: 60, windows: [(22 * 60, 23 * 60 + 59)])
        XCTAssertEqual(a.dailyMinutes, [1320, 1380])
        XCTAssertTrue(a.dailyMinutes.allSatisfy { $0 < 1440 })
        XCTAssertFalse(AlarmWindow(startMinutes: 23 * 60, endMinutes: 60).isValid)
    }

    func testOnlyFutureTimesAreScheduled() {
        let a = alarm(interval: 60, windows: [(9 * 60, 11 * 60)])
        let fires = AlarmScheduler.fires(for: a, after: date(11, 9, 30), limit: 3, calendar: calendar)
        XCTAssertEqual(fires, [date(11, 10), date(11, 11), date(12, 9)])
        // Exactly on a ring time: that one has already gone.
        XCTAssertEqual(AlarmScheduler.fires(for: a, after: date(11, 10), limit: 1, calendar: calendar), [date(11, 11)])
    }

    func testWeekdaysAreRespected() {
        // Monday (2) and Friday (6) only. 2026-11-11 is Wednesday.
        let a = alarm(windows: [(9 * 60, 9 * 60)], weekdays: [2, 6])
        let fires = AlarmScheduler.fires(for: a, after: date(11, 0), limit: 3, calendar: calendar)
        XCTAssertEqual(fires, [date(13, 9), date(16, 9), date(20, 9)])
    }

    func testOffOrInvalidAlarmsNeverRing() {
        var off = alarm()
        off.isOn = false
        XCTAssertTrue(AlarmScheduler.fires(for: off, after: date(11, 0), calendar: calendar).isEmpty)
        var noDays = alarm()
        noDays.weekdays = []
        XCTAssertTrue(AlarmScheduler.fires(for: noDays, after: date(11, 0), calendar: calendar).isEmpty)
    }

    func testPlanInterleavesAlarmsInTimeOrder() {
        var a = alarm(interval: 60, windows: [(9 * 60, 10 * 60)])
        a.name = "A"
        var b = alarm(interval: 60, windows: [(9 * 60 + 30, 10 * 60 + 30)])
        b.name = "B"
        let plan = AlarmScheduler.plan(alarms: [a, b], now: date(11, 8), budget: 4, calendar: calendar)
        XCTAssertEqual(plan.fires.map(\.alarm.name), ["A", "B", "A", "B"])
        XCTAssertEqual(plan.fires.map(\.date), [date(11, 9), date(11, 9, 30), date(11, 10), date(11, 10, 30)])
        XCTAssertEqual(plan.truncatedAfter, date(11, 10, 30))
    }

    func testPlanStaysWithinTheBudgetAndSaysWhenItCutOff() {
        // 5-minute rings all day: far more than fits.
        let busy = alarm(interval: 5, windows: [(8 * 60, 21 * 60)])
        let plan = AlarmScheduler.plan(alarms: [busy], now: date(11, 0), calendar: calendar)
        XCTAssertEqual(plan.fires.count, AlarmScheduler.pendingBudget)
        XCTAssertNotNil(plan.truncatedAfter)
        XCTAssertEqual(plan.truncatedAfter, plan.fires.last?.date)
        // Time ordered.
        XCTAssertEqual(plan.fires.map(\.date), plan.fires.map(\.date).sorted())
    }

    func testPlanFitsEverythingForALightAlarm() {
        let light = alarm(interval: 60, windows: [(9 * 60, 11 * 60)])
        let plan = AlarmScheduler.plan(alarms: [light], now: date(11, 0), calendar: calendar)
        // 3 a day over the look-ahead window, well inside the budget.
        XCTAssertEqual(plan.fires.count, 3 * AlarmScheduler.lookAheadDays)
        XCTAssertNil(plan.truncatedAfter)
    }

    func testAlarmValidationAndLimits() {
        XCTAssertTrue(alarm().isValid)
        var a = alarm()
        a.name = "   "
        XCTAssertFalse(a.isValid)
        a = alarm(interval: 15)
        XCTAssertTrue(a.isValid)
        XCTAssertFalse(alarm(interval: 0).isValid)
        XCTAssertFalse(alarm(interval: 1441).isValid)
        XCTAssertEqual(alarm(interval: 75).intervalText, "每 75 分钟")
        a = alarm()
        a.windows = (0..<6).map { AlarmWindow(startMinutes: $0 * 60, endMinutes: $0 * 60) }
        XCTAssertFalse(a.isValid, "at most 5 windows")
        a.windows = []
        XCTAssertFalse(a.isValid)
        XCTAssertEqual(AlarmLimits.maxAlarms, 9)
        XCTAssertEqual(AlarmLimits.intervals, [5, 10, 30, 60, 120])
    }

    func testRingNeverLongerThanTheTone() {
        var a = alarm()
        XCTAssertEqual(a.effectiveRingSeconds, 2)
        a.ringSeconds = 30
        XCTAssertEqual(a.effectiveRingSeconds, AlarmLimits.toneSeconds)
    }

    func testVolumeMapsToTheNearestLoudnessFile() {
        XCTAssertEqual(AlarmLoudness(volume: 0.1), .soft)
        XCTAssertEqual(AlarmLoudness(volume: 0.5), .medium)
        XCTAssertEqual(AlarmLoudness(volume: 1.0), .loud)
        XCTAssertEqual(AlarmTone.bowl.fileName(.medium), "alarm_bowl_medium.caf")
    }

    func testDescriptions() {
        let a = alarm(interval: 120, windows: [(9 * 60, 11 * 60), (14 * 60, 14 * 60)], weekdays: [2, 3, 4, 5, 6])
        XCTAssertEqual(a.weekdaysText, "周一、二、三、四、五")
        XCTAssertEqual(a.windowsText, "09:00–11:00、14:00")
        XCTAssertEqual(a.intervalText, "每 2 小时")
        XCTAssertEqual(a.modeText, "每 2 小时")
        XCTAssertEqual(alarm(interval: 5).intervalText, "每 5 分钟")
        XCTAssertEqual(alarm().weekdaysText, "每天")
        XCTAssertEqual(alarm().toneText, "钟声")
    }

    func testOnceModeRingsOnlyAtChosenTimes() {
        var a = alarm(interval: 5, windows: [(9 * 60, 18 * 60), (20 * 60, 21 * 60)])
        a.mode = .once
        // 只响一次：只用每个窗口的开始时刻，忽略间隔和结束。
        XCTAssertEqual(a.dailyMinutes, [9 * 60, 20 * 60])
        XCTAssertEqual(a.windowsText, "09:00、20:00")
        XCTAssertEqual(a.modeText, "只响一次")
        XCTAssertTrue(a.isValid)
        let fires = AlarmScheduler.fires(for: a, after: date(11, 0), limit: 3, calendar: calendar)
        XCTAssertEqual(fires, [date(11, 9), date(11, 20), date(12, 9)])
    }

    func testOptionalToneRoundTripAndSilentNotification() throws {
        var a = alarm()
        a.tone = nil
        a.audio = AlarmAudio(albumId: "alb-1", albumTitle: "专辑", itemId: "ep-1", itemTitle: "第 1 讲")
        let data = try JSONEncoder().encode(a)
        let decoded = try JSONDecoder().decode(Alarm.self, from: data)
        XCTAssertNil(decoded.tone)
        XCTAssertEqual(decoded.toneText, "不响铃")

        // 旧数据没有 tone 键时仍按钟声。
        let legacy = #"{"id":"00000000-0000-0000-0000-000000000001","name":"旧","isOn":true,"vibrates":true,"volume":0.6,"intervalMinutes":60,"windows":[{"id":"00000000-0000-0000-0000-000000000002","startMinutes":540,"endMinutes":600}],"weekdays":[1,2,3,4,5,6,7],"ringSeconds":2}"#
        let old = try JSONDecoder().decode(Alarm.self, from: Data(legacy.utf8))
        XCTAssertEqual(old.tone, .bell)
        XCTAssertEqual(old.mode, .interval)

        let req = AlarmNotifier.makeRequest(for: AlarmScheduler.Fire(alarm: a, date: Date()))
        XCTAssertNil(req.content.sound)
        XCTAssertEqual(req.content.userInfo["tone"] as? String, "")
        XCTAssertEqual(AlarmRinger.audio(from: req.content.userInfo)?.itemTitle, "第 1 讲")
    }

    func testAlarmAudioRoundTripAndNotificationPayload() throws {
        let audio = AlarmAudio(
            albumId: "alb-1",
            albumTitle: "张庆祥讲中庸",
            itemId: "ep-1",
            itemTitle: "第 1 讲"
        )
        var a = alarm()
        a.audio = audio
        let data = try JSONEncoder().encode(a)
        let decoded = try JSONDecoder().decode(Alarm.self, from: data)
        XCTAssertEqual(decoded.audio, audio)

        let req = AlarmNotifier.makeRequest(for: AlarmScheduler.Fire(alarm: a, date: Date()))
        XCTAssertTrue(req.content.body.contains("第 1 讲"))
        let parsed = AlarmRinger.audio(from: req.content.userInfo)
        XCTAssertEqual(parsed, audio)
    }
}

import AVFoundation

final class AlarmToneFilesTests: XCTestCase {
    func testEveryToneCountAndLoudnessHasMatchingDuration() throws {
        let files = AlarmTones.bundledFiles()
        XCTAssertEqual(files.count, AlarmTone.allCases.count * AlarmLimits.counts.count * AlarmLoudness.allCases.count)
        for tone in AlarmTone.allCases {
            for count in AlarmLimits.counts {
                for loudness in AlarmLoudness.allCases {
                    let name = tone.fileName(loudness, count: count)
                    let url = try XCTUnwrap(files.first { $0.lastPathComponent == name }, name)
                    let player = try AVAudioPlayer(contentsOf: url)
                    XCTAssertEqual(player.duration, tone.duration(count: count), accuracy: 0.05, name)
                }
                let preview = try XCTUnwrap(AlarmTones.url(for: tone, count: count))
                XCTAssertEqual(preview.lastPathComponent, tone.fileName(.loud, count: count))
            }
        }
    }

    func testRingSecondsNeverExceedTheToneFiles() throws {
        let url = try XCTUnwrap(AlarmTones.url(for: .bell))
        let player = try AVAudioPlayer(contentsOf: url)
        XCTAssertLessThanOrEqual(Alarm(name: "x").effectiveRingSeconds, player.duration)
    }
}
