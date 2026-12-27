import Foundation

/// 养气功课里用户手改过的分钟组。同步时这些组即使是 0 也要写回十年持志，
/// 和「从没动过、分钟仍是 0」区分开，避免只点了宽两秒就把 H5 填好的静坐盖成 0。
public enum PracticeMinuteGroup: String, Codable, Equatable, Sendable {
    case zuo, zhan, classic, move
}

/// One day of 养气功课 as the student filled it in. 宽两秒 is not stored here: its count comes from
/// the 宽两秒 records, so it is never typed twice.
public struct PracticeDay: Codable, Equatable, Identifiable, Sendable {
    /// `yyyy-MM-dd`, local time.
    public var id: String
    public var dayStart: Date
    public var sleepAt: Date?
    public var wakeAt: Date?
    public var zuoFirstMinutes: Double
    public var zuoSecondMinutes: Double
    public var zhanFirstMinutes: Double
    public var zhanSecondMinutes: Double
    /// 经典 · 诵读（手输分钟数）。
    public var classicMinutes: Double
    /// 经典 · 诵读的专辑名，同步到十年持志「诵读经典」的 `sutraRead`。`nil` = 未在 App 填过，保留十年持志已有值。
    public var classicReadTitle: String?
    /// 经典 · 学习（自动获取今日收听专辑分钟数）。
    public var classicStudyMinutes: Double
    /// 今日听过的专辑名（有序去重），同步到十年持志「经典学习」的 `sutraStudy`。
    public var classicStudyAlbumNames: [String]
    public var breakfast: MealFullness
    public var lunch: MealFullness
    public var dinner: MealFullness
    public var noSnacks: Bool
    public var noAdditives: Bool
    public var moveMinutes: Double
    /// 每日反省（十年持志的 `note`，H5 同名，最多 15 个字）。`nil` = 在 App 里没写过，
    /// 同步时保留十年持志里已有的；写过再清空是 `""`，同步时也会清掉。
    public var reflection: String?
    /// 用户在 App 里改过的分钟组；旧数据没有这一项时当作空集合。
    public var touchedMinuteGroups: Set<PracticeMinuteGroup>

    public static let reflectionLimit = 15

    public init(dayStart: Date) {
        let start = NoteCalendar.startOfDay(dayStart)
        self.id = NoteCalendar.dayKey(start)
        self.dayStart = start
        self.zuoFirstMinutes = 0
        self.zuoSecondMinutes = 0
        self.zhanFirstMinutes = 0
        self.zhanSecondMinutes = 0
        self.classicMinutes = 0
        self.classicReadTitle = nil
        self.classicStudyMinutes = 0
        self.classicStudyAlbumNames = []
        self.breakfast = .unset
        self.lunch = .unset
        self.dinner = .unset
        self.noSnacks = false
        self.noAdditives = false
        self.moveMinutes = 0
        self.reflection = nil
        self.touchedMinuteGroups = []
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        dayStart = try c.decode(Date.self, forKey: .dayStart)
        sleepAt = try c.decodeIfPresent(Date.self, forKey: .sleepAt)
        wakeAt = try c.decodeIfPresent(Date.self, forKey: .wakeAt)
        zuoFirstMinutes = try c.decodeIfPresent(Double.self, forKey: .zuoFirstMinutes) ?? 0
        zuoSecondMinutes = try c.decodeIfPresent(Double.self, forKey: .zuoSecondMinutes) ?? 0
        zhanFirstMinutes = try c.decodeIfPresent(Double.self, forKey: .zhanFirstMinutes) ?? 0
        zhanSecondMinutes = try c.decodeIfPresent(Double.self, forKey: .zhanSecondMinutes) ?? 0
        classicMinutes = try c.decodeIfPresent(Double.self, forKey: .classicMinutes) ?? 0
        classicReadTitle = try c.decodeIfPresent(String.self, forKey: .classicReadTitle)
        classicStudyMinutes = try c.decodeIfPresent(Double.self, forKey: .classicStudyMinutes) ?? 0
        classicStudyAlbumNames = try c.decodeIfPresent([String].self, forKey: .classicStudyAlbumNames) ?? []
        breakfast = try c.decodeIfPresent(MealFullness.self, forKey: .breakfast) ?? .unset
        lunch = try c.decodeIfPresent(MealFullness.self, forKey: .lunch) ?? .unset
        dinner = try c.decodeIfPresent(MealFullness.self, forKey: .dinner) ?? .unset
        noSnacks = try c.decodeIfPresent(Bool.self, forKey: .noSnacks) ?? false
        noAdditives = try c.decodeIfPresent(Bool.self, forKey: .noAdditives) ?? false
        moveMinutes = try c.decodeIfPresent(Double.self, forKey: .moveMinutes) ?? 0
        reflection = try c.decodeIfPresent(String.self, forKey: .reflection)
        touchedMinuteGroups = try c.decodeIfPresent(Set<PracticeMinuteGroup>.self, forKey: .touchedMinuteGroups) ?? []
    }

    public mutating func touch(_ group: PracticeMinuteGroup) {
        touchedMinuteGroups.insert(group)
    }

    public func hasTouched(_ group: PracticeMinuteGroup) -> Bool {
        touchedMinuteGroups.contains(group)
    }

    /// 记一次静坐：第一次还空着就记在第一次，否则累加到第二次。
    public mutating func addSitting(minutes: Int) {
        if zuoFirstMinutes <= 0 {
            zuoFirstMinutes = Double(minutes)
        } else {
            zuoSecondMinutes += Double(minutes)
        }
        touch(.zuo)
    }

    public func record(kuanCount: Int, kuanGoal: Int) -> DayRecord {
        DayRecord(
            dayStart: dayStart,
            sleepAt: sleepAt,
            wakeAt: wakeAt,
            zuoFirstMinutes: zuoFirstMinutes,
            zuoSecondMinutes: zuoSecondMinutes,
            zhanFirstMinutes: zhanFirstMinutes,
            zhanSecondMinutes: zhanSecondMinutes,
            kuanCount: kuanCount,
            kuanGoal: kuanGoal,
            classicMinutes: classicMinutes,
            classicStudyMinutes: classicStudyMinutes,
            breakfast: breakfast,
            lunch: lunch,
            dinner: dinner,
            noSnacks: noSnacks,
            noAdditives: noAdditives,
            moveMinutes: moveMinutes
        )
    }
}

public enum PracticeLogic {
    /// The 宽两秒 count and goal that belong to a day.
    ///
    /// Today uses the stage the student is on now (the same goal the 宽两秒 page shows). An earlier
    /// day uses the stage of its last tap, so changing stage later does not rewrite old scores.
    public static func wait(
        for day: Date,
        entries: [WaitEntry],
        currentStage: WaitStage,
        now: Date = Date()
    ) -> (count: Int, goal: Int) {
        let that = entries.filter { NoteCalendar.isSameDay($0.occurredAt, day) }
        let goal: Int
        if NoteCalendar.isSameDay(day, now) {
            goal = currentStage.dailyGoal
        } else if let last = that.max(by: { $0.occurredAt < $1.occurredAt }) {
            goal = last.stage.dailyGoal
        } else {
            goal = currentStage.dailyGoal
        }
        return (that.count, goal)
    }

    public static func record(
        _ practice: PracticeDay?,
        on day: Date,
        waitEntries: [WaitEntry],
        currentStage: WaitStage,
        now: Date = Date()
    ) -> DayRecord {
        let wait = Self.wait(for: day, entries: waitEntries, currentStage: currentStage, now: now)
        return (practice ?? PracticeDay(dayStart: day)).record(kuanCount: wait.count, kuanGoal: wait.goal)
    }

    /// Month figures as the original app counts them: total of the days' scores, the days that have
    /// gone by (a finished month counts all its days, this month up to today), average over those days
    /// (a day not recorded counts as 0).
    public static func monthStats(
        scores: [Int],
        elapsedDays: Int
    ) -> (total: Int, days: Int, average: Double) {
        let total = scores.reduce(0, +)
        return (total, elapsedDays, elapsedDays == 0 ? 0 : Double(total) / Double(elapsedDays))
    }

    public static func elapsedDays(inMonthOf month: Date, now: Date = Date(), calendar: Calendar = NoteCalendar.calendar) -> Int {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return 0 }
        let today = calendar.startOfDay(for: now)
        if today < interval.start { return 0 }
        if today >= interval.end { return calendar.dateComponents([.day], from: interval.start, to: interval.end).day ?? 0 }
        return calendar.component(.day, from: today)
    }
}
