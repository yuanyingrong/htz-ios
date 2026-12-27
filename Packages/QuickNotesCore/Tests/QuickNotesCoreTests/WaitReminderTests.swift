import XCTest
@testable import QuickNotesCore

final class WaitReminderTests: XCTestCase {
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        NoteCalendar.date(year: 2026, month: 11, day: day, hour: hour, minute: minute)
    }

    private func entries(day: Int, count: Int, stage: WaitStage = .wide) -> [WaitEntry] {
        (0..<count).map { WaitEntry(id: UUID(), occurredAt: at(day, 10).addingTimeInterval(Double($0)), stage: stage) }
    }

    /// 11 号 20 次、12 号 22 次，都到了目标 20：13 号早上累计 42。
    private var chain: [WaitEntry] { entries(day: 11, count: 20) + entries(day: 12, count: 22) }

    private func kinds(_ items: [WaitReminderItem], day: Int) -> [WaitReminderKind] {
        items.filter { NoteCalendar.isSameDay($0.date, at(day, 12)) }.map(\.kind)
    }

    // MARK: carriedTotal

    func testCarriedTotalIsTheRunningTotalAtTheEndOfYesterday() {
        XCTAssertEqual(WaitLogic.carriedTotal(chain, stage: .wide, now: at(13, 9)), 42)
        // 今天的点按不影响它：它是今天没练到时会丢掉的那部分。
        let withToday = chain + entries(day: 13, count: 5)
        XCTAssertEqual(WaitLogic.carriedTotal(withToday, stage: .wide, now: at(13, 9)), 42)
    }

    func testCarriedTotalIsZeroAfterAMissedDayOrWithNoRecords() {
        XCTAssertEqual(WaitLogic.carriedTotal([], stage: .wide, now: at(13, 9)), 0)
        let missed = entries(day: 11, count: 20) + entries(day: 12, count: 5)
        XCTAssertEqual(WaitLogic.carriedTotal(missed, stage: .wide, now: at(13, 9)), 0)
        // 昨天一条都没有：也算没到目标。
        XCTAssertEqual(WaitLogic.carriedTotal(entries(day: 11, count: 20), stage: .wide, now: at(13, 9)), 0)
    }

    func testCarriedTotalDoesNotChangeCheckInStyleTotal() {
        let all = chain + entries(day: 13, count: 20)
        XCTAssertEqual(WaitLogic.checkInStyleTotal(all, stage: .wide, now: at(13, 20)), 62)
        XCTAssertEqual(WaitLogic.checkInStyleTotal(chain, stage: .wide, now: at(13, 9)), 0)
    }

    // MARK: plan

    private func plan(
        _ entries: [WaitEntry],
        now: Date,
        stage: WaitStage = .wide,
        times: WaitReminderTimes = .standard
    ) -> [WaitReminderItem] {
        WaitReminderPlanner.plan(entries: entries, stage: stage, now: now, times: times)
    }

    private func times(_ items: [WaitReminderItem], day: Int) -> [String] {
        items.filter { NoteCalendar.isSameDay($0.date, at(day, 12)) }.map { NoteCalendar.timeText($0.date) }
    }

    func testDefaultTimesAreNoonEveningAndBedtime() {
        XCTAssertEqual(WaitReminderPlanner.dailyMinutes, 12 * 60)
        XCTAssertEqual(WaitReminderPlanner.eveningMinutes, 17 * 60 + 30)
        XCTAssertEqual(WaitReminderPlanner.bedtimeMinutes, 20 * 60 + 30)
        XCTAssertEqual(WaitReminderTimes.standard.daily, 12 * 60)
        XCTAssertEqual(WaitReminderTimes.standard.evening, 17 * 60 + 30)
        XCTAssertEqual(WaitReminderTimes.standard.bedtime, 20 * 60 + 30)
        // 21 点早睡之前。
        XCTAssertLessThan(WaitReminderPlanner.bedtimeMinutes, 21 * 60)
        XCTAssertLessThanOrEqual(WaitReminderTimes.latestBedtime, 20 * 60 + 59)
    }

    func testCustomTimesAreUsedWhenTheyStayOrderedAndBeforeBed() {
        let custom = WaitReminderTimes(daily: 9 * 60, evening: 15 * 60, bedtime: 19 * 60)
        let items = plan(chain, now: at(13, 8), times: custom)
        XCTAssertEqual(times(items, day: 13), ["09:00", "15:00", "19:00"])
        XCTAssertEqual(items.filter { NoteCalendar.isSameDay($0.date, at(13, 9)) }.map(\.kind), [.daily, .evening, .bedtime])
    }

    func testInvalidTimesFallBackToTheDefaults() {
        XCTAssertEqual(WaitReminderTimes(daily: 18 * 60, evening: 12 * 60, bedtime: 20 * 60).normalized(), .standard)
        XCTAssertEqual(WaitReminderTimes(daily: 12 * 60, evening: 17 * 60 + 30, bedtime: 21 * 60).normalized(), .standard)
        XCTAssertEqual(WaitReminderTimes.standard.settingDaily(16 * 60).daily, 16 * 60)
        XCTAssertEqual(WaitReminderTimes.standard.settingBedtime(21 * 60 + 30).bedtime, WaitReminderTimes.latestBedtime)
        XCTAssertEqual(WaitReminderTimes.standard.settingEvening(11 * 60).evening, 12 * 60 + 1)
    }

    func testCarriedAndNotDoneGetsThreeRemindersTodayWithTheCarriedTotal() {
        let items = plan(chain, now: at(13, 9))
        let today = items.filter { NoteCalendar.isSameDay($0.date, at(13, 9)) }
        XCTAssertEqual(today.map(\.kind), [.daily, .evening, .bedtime])
        XCTAssertEqual(times(items, day: 13), ["12:00", "17:30", "20:30"])
        XCTAssertEqual(today.map(\.carried), [42, 42, 42])
        XCTAssertEqual(today[1].body, "已累计 42 次。今天练到 20 次，累计就接着算。")
        XCTAssertEqual(today[2].body, "今天练到 20 次，42 次的累计才会延续；不到，明天从头算起。")
    }

    func testNoCarriedTotalStillGetsAllThreeButWithoutTheStakes() {
        let items = plan([], now: at(13, 9))
        XCTAssertEqual(items.count, WaitReminderPlanner.maxPending)
        let today = items.filter { NoteCalendar.isSameDay($0.date, at(13, 9)) }
        XCTAssertEqual(today.map(\.kind), [.daily, .evening, .bedtime])
        XCTAssertEqual(Set(today.map(\.carried)), [0])
        XCTAssertEqual(today[0].body, "心情来的时候，宽两秒。")
        XCTAssertEqual(today[1].body, "今天的目标是 20 次，练到就算达标。")
        XCTAssertEqual(today[2].body, "快到睡觉的时候了。今天练到 20 次，才算达标。")
        // 没有累计时，文案里不出现「累计」。
        XCTAssertFalse(today.contains { $0.body.contains("累计") })
    }

    func testDoneTodayHasNoRemindersLeftToday() {
        let items = plan(chain + entries(day: 13, count: 20), now: at(13, 9))
        XCTAssertTrue(times(items, day: 13).isEmpty)
        XCTAssertEqual(times(items, day: 14), ["12:00", "17:30", "20:30"])
    }

    func testDoneTodayCarriesTheNewTotalIntoTomorrow() {
        let items = plan(chain + entries(day: 13, count: 25), now: at(13, 9))
        let tomorrow = items.filter { NoteCalendar.isSameDay($0.date, at(14, 12)) }
        XCTAssertEqual(tomorrow.map(\.kind), [.daily, .evening, .bedtime])
        XCTAssertEqual(Set(tomorrow.map(\.carried)), [67])
    }

    func testNotDoneTodayMeansTomorrowStartsFreshWithNoCarriedTotal() {
        let items = plan(chain, now: at(13, 9))
        let tomorrow = items.filter { NoteCalendar.isSameDay($0.date, at(14, 12)) }
        XCTAssertEqual(tomorrow.map(\.kind), [.fresh, .evening, .bedtime])
        XCTAssertEqual(Set(tomorrow.map(\.carried)), [0])
        XCTAssertEqual(tomorrow.first?.body, "新的一天。心情来的时候，宽两秒。")
        // 再往后就是平常的中午提醒。
        XCTAssertEqual(items.filter { NoteCalendar.isSameDay($0.date, at(15, 12)) }.first?.kind, .daily)
    }

    func testPastSlotsAreSkippedAndNothingIsScheduledInThePast() {
        let items = plan(chain, now: at(13, 18))
        XCTAssertEqual(times(items, day: 13), ["20:30"])
        XCTAssertTrue(items.allSatisfy { $0.date > at(13, 18) })
    }

    func testGoalFollowsTheStageAndNeverExceedsTheNotificationBudget() {
        // 大小先后目标 40：累计按 40 算。
        let big = entries(day: 11, count: 40, stage: .daXiao) + entries(day: 12, count: 40, stage: .daXiao)
        let items = plan(big, now: at(13, 9), stage: .daXiao)
        XCTAssertEqual(items.first?.goal, 40)
        XCTAssertEqual(items.first?.carried, 80)
        XCTAssertLessThanOrEqual(items.count, WaitReminderPlanner.maxPending)
        XCTAssertLessThanOrEqual(plan([], now: at(13, 0, 1)).count, WaitReminderPlanner.maxPending)
    }

    func testIdsAreStablePerDayAndKindSoReschedulingNeverStacks() {
        let a = plan(chain, now: at(13, 9))
        let b = plan(chain, now: at(13, 10))
        XCTAssertEqual(a.map(\.id), b.map(\.id))
        XCTAssertEqual(Set(a.map(\.id)).count, a.count)
        XCTAssertTrue(a.allSatisfy { $0.id.hasPrefix(WaitReminderPlanner.idPrefix + ".2026-11-") })
    }

    // MARK: wording

    func testWordingIsCalm() {
        let banned = ["还差", "未完成", "倒计时", "情绪管理", "管理情绪", "调节", "控制情绪", "消除", "治疗", "压抑", "！"]
        for text in WaitReminderCopy.allText {
            for word in banned {
                XCTAssertFalse(text.contains(word), "「\(text)」含有「\(word)」")
            }
        }
        XCTAssertEqual(WaitReminderCopy.daily, "心情来的时候，宽两秒。")
    }
}
