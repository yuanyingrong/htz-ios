import XCTest
@testable import QuickNotesCore

final class PracticeScoringTests: XCTestCase {
    private let calendar = Calendar.current

    private func date(_ day: Int, _ hour: Int, _ minute: Int, month: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    // MARK: the original app's own checks

    func testZuoPoints() {
        XCTAssertEqual(ScoreEngine.zuoPoints(firstMinutes: 45, secondMinutes: 0), 7.5, accuracy: 0.01)
        XCTAssertEqual(ScoreEngine.zuoPoints(firstMinutes: 90, secondMinutes: 0), 15, accuracy: 0.01)
        XCTAssertEqual(ScoreEngine.zuoPoints(firstMinutes: 120, secondMinutes: 0), 20, accuracy: 0.01)
        XCTAssertEqual(ScoreEngine.zuoPoints(firstMinutes: 90, secondMinutes: 60), 20, accuracy: 0.01)
        XCTAssertEqual(ScoreEngine.zuoPoints(firstMinutes: 60, secondMinutes: 90), 20, accuracy: 0.01, "the order does not matter")
        XCTAssertEqual(ScoreEngine.zuoPoints(firstMinutes: 90, secondMinutes: 30), 17.5, accuracy: 0.01)
        XCTAssertEqual(ScoreEngine.zuoPoints(firstMinutes: 105, secondMinutes: 0), 17.5, accuracy: 0.01)
    }

    func testZhanClassicMovePoints() {
        XCTAssertEqual(ScoreEngine.zhanPoints(firstMinutes: 30), 6, accuracy: 0.01)
        XCTAssertEqual(ScoreEngine.zhanPoints(firstMinutes: 60), 12, accuracy: 0.01)
        XCTAssertEqual(ScoreEngine.zhanPoints(firstMinutes: 600), 12, accuracy: 0.01, "capped")
        XCTAssertEqual(ScoreEngine.classicPoints(minutes: 30), 6, accuracy: 0.01)
        XCTAssertEqual(ScoreEngine.classicPoints(minutes: 60), 12, accuracy: 0.01)
        XCTAssertEqual(ScoreEngine.movePoints(minutes: 15), 3, accuracy: 0.01)
        XCTAssertEqual(ScoreEngine.movePoints(minutes: 30), 6, accuracy: 0.01)
    }

    func testDietExample() {
        let diet = ScoreEngine.dietPoints(breakfast: .seven, lunch: .eight, dinner: .eight, noSnacks: true, noAdditives: true)
        XCTAssertEqual(diet, 8, accuracy: 0.01)
        XCTAssertEqual(ScoreEngine.dietPoints(breakfast: .ninePlus, lunch: .unset, dinner: .unset, noSnacks: false, noAdditives: false), 0)
        XCTAssertEqual(
            ScoreEngine.dietPoints(breakfast: .seven, lunch: .seven, dinner: .seven, noSnacks: true, noAdditives: true),
            10, accuracy: 0.01
        )
    }

    func testSleepAndWakePoints() {
        XCTAssertEqual(ScoreEngine.sleepPoints(date(7, 21, 30)), 12, accuracy: 0.01)
        XCTAssertEqual(ScoreEngine.sleepPoints(date(7, 22, 0)), 9, accuracy: 0.01, "one point per 10 minutes late")
        XCTAssertEqual(ScoreEngine.sleepPoints(date(7, 23, 30)), 0, accuracy: 0.01)
        XCTAssertEqual(ScoreEngine.sleepPoints(date(8, 0, 30)), 0, accuracy: 0.01, "past midnight is later than 23:30")
        XCTAssertEqual(ScoreEngine.sleepPoints(nil), 0)
        XCTAssertEqual(ScoreEngine.wakePoints(date(7, 5, 30)), 12, accuracy: 0.01)
        XCTAssertEqual(ScoreEngine.wakePoints(date(7, 6, 30)), 6, accuracy: 0.01)
        XCTAssertEqual(ScoreEngine.wakePoints(date(7, 7, 30)), 0, accuracy: 0.01)
    }

    func testRestClockPutsSleepOnTheRightNight() {
        let dayStart = date(7, 0, 0)
        let evening = RestClock.normalizedSleep(dayStart: dayStart, picked: date(7, 21, 40))
        XCTAssertEqual(calendar.component(.day, from: evening), 6, "an evening bedtime belongs to the night before")
        XCTAssertEqual(calendar.component(.hour, from: evening), 21)
        let late = RestClock.normalizedSleep(dayStart: dayStart, picked: date(7, 0, 20))
        XCTAssertEqual(calendar.component(.day, from: late), 7, "after midnight stays on this day")
        XCTAssertEqual(calendar.component(.hour, from: late), 0)
        let wake = RestClock.normalizedWake(dayStart: dayStart, picked: date(3, 6, 15))
        XCTAssertEqual(calendar.component(.day, from: wake), 7)
        XCTAssertEqual(calendar.component(.minute, from: wake), 15)
    }

    func testEarlySleepAndWakeForCheckIn() {
        XCTAssertTrue(RestClock.didEarlySleep(date(6, 21, 59)))
        XCTAssertTrue(RestClock.didEarlySleep(date(6, 22, 0)), "整 22:00 也算做到")
        XCTAssertFalse(RestClock.didEarlySleep(date(6, 22, 1)))
        XCTAssertFalse(RestClock.didEarlySleep(date(6, 23, 10)))
        XCTAssertFalse(RestClock.didEarlySleep(date(7, 0, 30)), "过零点算晚睡")
        XCTAssertFalse(RestClock.didEarlySleep(nil))

        XCTAssertTrue(RestClock.didEarlyWake(date(7, 5, 59)))
        XCTAssertTrue(RestClock.didEarlyWake(date(7, 6, 0)), "整 6:00 也算做到")
        XCTAssertFalse(RestClock.didEarlyWake(date(7, 6, 1)))
        XCTAssertFalse(RestClock.didEarlyWake(date(7, 7, 0)))
        XCTAssertFalse(RestClock.didEarlyWake(nil))
    }

    // MARK: 宽两秒 now follows the stage goal

    func testEmotionPointsFollowTheGoal() {
        XCTAssertEqual(ScoreEngine.emotionPoints(count: 20, goal: 20), 16, accuracy: 0.01)
        XCTAssertEqual(ScoreEngine.emotionPoints(count: 10, goal: 20), 8, accuracy: 0.01)
        XCTAssertEqual(ScoreEngine.emotionPoints(count: 15, goal: 30), 8, accuracy: 0.01)
        XCTAssertEqual(ScoreEngine.emotionPoints(count: 40, goal: 40), 16, accuracy: 0.01)
        XCTAssertEqual(ScoreEngine.emotionPoints(count: 99, goal: 20), 16, accuracy: 0.01, "past the goal stays at the cap")
        XCTAssertEqual(ScoreEngine.emotionPoints(count: 5, goal: 0), 16, accuracy: 0.01, "a missing goal never divides by zero")
    }

    func testFullDayAddsUpToOneHundred() {
        let day = DayRecord(
            dayStart: date(7, 0, 0),
            sleepAt: date(6, 21, 0),
            wakeAt: date(7, 5, 0),
            zuoFirstMinutes: 120,
            zhanFirstMinutes: 60,
            kuanCount: 30,
            kuanGoal: 30,
            classicMinutes: 60,
            breakfast: .seven, lunch: .seven, dinner: .seven,
            noSnacks: true, noAdditives: true,
            moveMinutes: 30
        )
        let breakdown = day.breakdown
        XCTAssertEqual(breakdown.total, 100, accuracy: 0.01)
        XCTAssertEqual(breakdown.displayTotal, 100)
        for kind in PracticeKind.allCases {
            XCTAssertEqual(breakdown.points(for: kind), kind.maxScore, accuracy: 0.01, kind.title)
        }
        XCTAssertEqual(PracticeKind.allCases.map(\.maxScore).reduce(0, +), 100)
    }

    func testAnEmptyDayIsZero() {
        XCTAssertEqual(DayRecord(dayStart: date(7, 0, 0)).breakdown.displayTotal, 0)
    }

    func testPhrasesGoUpAndNeverSayHowMuchIsMissing() {
        let bands = [(0, "人还没醒"), (9, "人还没醒"), (10, "眼睛亮了"), (29, "眼睛亮了"), (30, "气色回来了"),
                     (49, "气色回来了"), (50, "走路有风"), (69, "走路有风"), (70, "神清气爽"), (89, "神清气爽"),
                     (90, "满面春风"), (100, "满面春风")]
        for (score, phrase) in bands { XCTAssertEqual(ScoreCopy.phrase(for: score), phrase, "\(score)") }
        XCTAssertEqual(ScoreCopy.todayLine(for: 0), "人还没醒")
        XCTAssertEqual(ScoreCopy.todayLine(for: 62), "今日 62 · 走路有风")
        for score in stride(from: 0, through: 100, by: 5) {
            XCTAssertFalse(ScoreCopy.todayLine(for: score).contains("还差"))
        }
    }

    // MARK: the day's 宽两秒 count and goal

    private func tap(_ n: Int, _ stage: WaitStage, on day: Date) -> [WaitEntry] {
        (0..<n).map { WaitEntry(id: UUID(), occurredAt: day.addingTimeInterval(Double($0)), stage: stage) }
    }

    func testTodayUsesTheCurrentStagesGoal() {
        let now = date(7, 12, 0)
        let entries = tap(12, .wide, on: now)
        let wait = PracticeLogic.wait(for: now, entries: entries, currentStage: .chengRen, now: now)
        XCTAssertEqual(wait.count, 12)
        XCTAssertEqual(wait.goal, 30, "the 宽两秒 page shows the current stage's goal, so the score uses it too")
    }

    func testAnEarlierDayKeepsTheStageItWasDoneIn() {
        let now = date(10, 12, 0)
        let earlier = date(7, 12, 0)
        let entries = tap(20, .wide, on: earlier)
        let wait = PracticeLogic.wait(for: earlier, entries: entries, currentStage: .daXiao, now: now)
        XCTAssertEqual(wait.count, 20)
        XCTAssertEqual(wait.goal, 20, "switching stage later does not change an old day's score")
        XCTAssertEqual(PracticeLogic.record(nil, on: earlier, waitEntries: entries, currentStage: .daXiao, now: now).breakdown.points(for: .emotion), 16, accuracy: 0.01)
    }

    func testOnlyThatDaysTapsCount() {
        let now = date(7, 12, 0)
        let entries = tap(3, .wide, on: now) + tap(5, .wide, on: date(6, 12, 0))
        XCTAssertEqual(PracticeLogic.wait(for: now, entries: entries, currentStage: .wide, now: now).count, 3)
    }

    func testPracticeDayIdIsTheLocalDate() {
        let day = PracticeDay(dayStart: date(7, 15, 40))
        XCTAssertEqual(day.id, "2026-09-07")
        XCTAssertEqual(day.dayStart, calendar.startOfDay(for: date(7, 0, 0)))
    }

    // MARK: month figures

    func testElapsedDaysAreCountedLikeTheOriginal() {
        let now = date(15, 12, 0, month: 9)
        XCTAssertEqual(PracticeLogic.elapsedDays(inMonthOf: date(1, 0, 0, month: 9), now: now), 15, "this month: up to today")
        XCTAssertEqual(PracticeLogic.elapsedDays(inMonthOf: date(1, 0, 0, month: 8), now: now), 31, "a finished month: all of it")
        XCTAssertEqual(PracticeLogic.elapsedDays(inMonthOf: date(1, 0, 0, month: 10), now: now), 0, "a future month: none")
    }

    func testAverageCountsUnrecordedDaysAsZero() {
        let stats = PracticeLogic.monthStats(scores: [60, 80], elapsedDays: 4)
        XCTAssertEqual(stats.total, 140)
        XCTAssertEqual(stats.days, 4)
        XCTAssertEqual(stats.average, 35, accuracy: 0.01)
        XCTAssertEqual(PracticeLogic.monthStats(scores: [], elapsedDays: 0).average, 0)
    }
}
