import Foundation

// 养气功课的计分。规则取自独立 App「养气功课」，一日七项、满分 100：
// 作息 24 · 打坐 20 · 站桩 12 · 宽两秒 16 · 读经典 12 · 饮食 10 · 运动 6。
// 宽两秒的 16 分不再单独手填，而是取宽两秒里今天的次数，按当前阶段的每日目标算满分。

public enum PracticeKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case sleep
    case zuo
    case zhan
    case emotion
    case classic
    case diet
    case move

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .sleep: return "作息"
        case .zuo: return "打坐"
        case .zhan: return "站桩"
        case .emotion: return "宽两秒"
        case .classic: return "经典"
        case .diet: return "饮食"
        case .move: return "运动"
        }
    }

    public var maxScore: Double {
        switch self {
        case .sleep: return 24
        case .zuo: return 20
        case .zhan: return 12
        case .emotion: return 16
        case .classic: return 12
        case .diet: return 10
        case .move: return 6
        }
    }

    /// 每项一个印章字。
    public var sealCharacter: String {
        switch self {
        case .sleep: return "睡"
        case .zuo: return "坐"
        case .zhan: return "桩"
        case .emotion: return "宽"
        case .classic: return "经"
        case .diet: return "食"
        case .move: return "动"
        }
    }
}

public enum MealFullness: String, Codable, CaseIterable, Identifiable, Sendable {
    case unset
    case seven
    case eight
    case ninePlus

    public var id: String { rawValue }

    public var points: Double {
        switch self {
        case .unset: return 0
        case .seven: return 2
        case .eight: return 1
        case .ninePlus: return 0
        }
    }

    public var label: String {
        switch self {
        case .unset: return "未记"
        case .seven: return "七分饱"
        case .eight: return "八分饱"
        case .ninePlus: return "九分饱"
        }
    }
}

/// What the score is worked out from: one day's entries plus the 宽两秒 count and goal for that day.
public struct DayRecord: Codable, Hashable, Sendable {
    public var dayStart: Date
    public var sleepAt: Date?
    public var wakeAt: Date?
    public var zuoFirstMinutes: Double
    public var zuoSecondMinutes: Double
    public var zhanFirstMinutes: Double
    public var zhanSecondMinutes: Double
    /// 宽两秒今天做了几次（来自宽两秒，不手填）。
    public var kuanCount: Int
    /// 宽两秒满分要做几次：当前阶段的每日目标。
    public var kuanGoal: Int
    /// 经典 · 读（手输分钟数）。
    public var classicMinutes: Double
    /// 经典 · 学习（自动获取今日收听专辑分钟数）。
    public var classicStudyMinutes: Double
    public var breakfast: MealFullness
    public var lunch: MealFullness
    public var dinner: MealFullness
    public var noSnacks: Bool
    public var noAdditives: Bool
    public var moveMinutes: Double

    public init(
        dayStart: Date,
        sleepAt: Date? = nil,
        wakeAt: Date? = nil,
        zuoFirstMinutes: Double = 0,
        zuoSecondMinutes: Double = 0,
        zhanFirstMinutes: Double = 0,
        zhanSecondMinutes: Double = 0,
        kuanCount: Int = 0,
        kuanGoal: Int = 40,
        classicMinutes: Double = 0,
        classicStudyMinutes: Double = 0,
        breakfast: MealFullness = .unset,
        lunch: MealFullness = .unset,
        dinner: MealFullness = .unset,
        noSnacks: Bool = false,
        noAdditives: Bool = false,
        moveMinutes: Double = 0
    ) {
        self.dayStart = dayStart
        self.sleepAt = sleepAt
        self.wakeAt = wakeAt
        self.zuoFirstMinutes = zuoFirstMinutes
        self.zuoSecondMinutes = zuoSecondMinutes
        self.zhanFirstMinutes = zhanFirstMinutes
        self.zhanSecondMinutes = zhanSecondMinutes
        self.kuanCount = kuanCount
        self.kuanGoal = kuanGoal
        self.classicMinutes = classicMinutes
        self.classicStudyMinutes = classicStudyMinutes
        self.breakfast = breakfast
        self.lunch = lunch
        self.dinner = dinner
        self.noSnacks = noSnacks
        self.noAdditives = noAdditives
        self.moveMinutes = moveMinutes
    }

    public var breakdown: ScoreBreakdown { ScoreEngine.breakdown(self) }
}

public struct ScoreBreakdown: Sendable {
    public var items: [PracticeKind: Double]
    public var total: Double

    public func points(for kind: PracticeKind) -> Double { items[kind] ?? 0 }

    /// 显示用的整数总分。
    public var displayTotal: Int { ScoreEngine.displayTotal(total) }
}

public enum ScoreEngine {
    public static func minutesFromMidnight(_ date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// Bedtime after midnight is later than 23:30, not an early evening.
    public static func sleepMinutesForScoring(_ date: Date, calendar: Calendar = .current) -> Int {
        var minutes = minutesFromMidnight(date, calendar: calendar)
        if minutes < 12 * 60 { minutes += 24 * 60 }
        return minutes
    }

    public static func sleepPoints(_ date: Date?, calendar: Calendar = .current) -> Double {
        guard let date else { return 0 }
        return decayPoints(
            minutes: sleepMinutesForScoring(date, calendar: calendar),
            fullAt: 21 * 60 + 30,
            zeroAt: 23 * 60 + 30,
            maxPoints: 12
        )
    }

    public static func wakePoints(_ date: Date?, calendar: Calendar = .current) -> Double {
        guard let date else { return 0 }
        return decayPoints(
            minutes: minutesFromMidnight(date, calendar: calendar),
            fullAt: 5 * 60 + 30,
            zeroAt: 7 * 60 + 30,
            maxPoints: 12
        )
    }

    /// After the full-score time, lose 1 point every 10 minutes until zero.
    private static func decayPoints(minutes: Int, fullAt: Int, zeroAt: Int, maxPoints: Double) -> Double {
        if minutes <= fullAt { return maxPoints }
        if minutes >= zeroAt { return 0 }
        return max(0, maxPoints - Double(minutes - fullAt) / 10)
    }

    public static func zuoPoints(firstMinutes: Double, secondMinutes: Double) -> Double {
        let longer = max(0, firstMinutes, secondMinutes)
        let shorter = max(0, min(firstMinutes, secondMinutes))
        let base = min(15, longer / 90 * 15)
        let fromLongSit: Double
        if longer >= 120 {
            fromLongSit = 5
        } else if longer > 90 {
            fromLongSit = (longer - 90) / 30 * 5
        } else {
            fromLongSit = 0
        }
        let fromShorter = min(5, shorter / 60 * 5)
        let better = min(5, max(fromLongSit, fromShorter))
        return min(20, base + better)
    }

    public static func zhanPoints(firstMinutes: Double, secondMinutes: Double = 0) -> Double {
        let total = max(0, firstMinutes) + max(0, secondMinutes)
        return min(12, total / 60 * 12)
    }

    /// 宽两秒：做到当天的目标次数得满分 16，线性。
    public static func emotionPoints(count: Int, goal: Int) -> Double {
        let goal = max(goal, 1)
        return min(16, Double(max(count, 0)) / Double(goal) * 16)
    }

    public static func classicPoints(minutes: Double) -> Double {
        min(12, max(0, minutes) / 60 * 12)
    }

    public static func dietPoints(
        breakfast: MealFullness,
        lunch: MealFullness,
        dinner: MealFullness,
        noSnacks: Bool,
        noAdditives: Bool
    ) -> Double {
        breakfast.points + lunch.points + dinner.points + (noSnacks ? 2 : 0) + (noAdditives ? 2 : 0)
    }

    public static func movePoints(minutes: Double) -> Double {
        min(6, max(0, minutes) / 30 * 6)
    }

    public static func breakdown(_ day: DayRecord) -> ScoreBreakdown {
        let rest = sleepPoints(day.sleepAt) + wakePoints(day.wakeAt)
        let zuo = zuoPoints(firstMinutes: day.zuoFirstMinutes, secondMinutes: day.zuoSecondMinutes)
        let zhan = zhanPoints(firstMinutes: day.zhanFirstMinutes, secondMinutes: day.zhanSecondMinutes)
        let emotion = emotionPoints(count: day.kuanCount, goal: day.kuanGoal)
        let classic = classicPoints(minutes: day.classicMinutes + day.classicStudyMinutes)
        let diet = dietPoints(
            breakfast: day.breakfast,
            lunch: day.lunch,
            dinner: day.dinner,
            noSnacks: day.noSnacks,
            noAdditives: day.noAdditives
        )
        let move = movePoints(minutes: day.moveMinutes)
        let items: [PracticeKind: Double] = [
            .sleep: rest, .zuo: zuo, .zhan: zhan, .emotion: emotion,
            .classic: classic, .diet: diet, .move: move,
        ]
        return ScoreBreakdown(items: items, total: rest + zuo + zhan + emotion + classic + diet + move)
    }

    public static func displayTotal(_ total: Double) -> Int {
        Int(total.rounded())
    }
}

/// 总分对应的「朝气」一句话。只往上说，不写「还差」。
public enum ScoreCopy {
    public static func phrase(for total: Int) -> String {
        switch total {
        case ..<10: return "人还没醒"
        case ..<30: return "眼睛亮了"
        case ..<50: return "气色回来了"
        case ..<70: return "走路有风"
        case ..<90: return "神清气爽"
        default: return "满面春风"
        }
    }

    public static func todayLine(for total: Int) -> String {
        total == 0 ? phrase(for: 0) : "今日 \(total) · \(phrase(for: total))"
    }
}

/// Attach clock times to a practice day: last night's sleep, this morning's wake.
public enum RestClock {
    /// 十年持志「早睡做到」：最晚到 22:00（含整点）；之后 / 过零点算未做到。
    public static let earlySleepDeadlineMinutes = 22 * 60
    /// 十年持志「早起做到」：最晚到 06:00（含整点）；之后算未做到。
    public static let earlyWakeDeadlineMinutes = 6 * 60

    public static func defaultSleep(for dayStart: Date, calendar: Calendar = .current) -> Date {
        let previous = calendar.date(byAdding: .day, value: -1, to: dayStart) ?? dayStart
        return calendar.date(bySettingHour: 21, minute: 30, second: 0, of: previous) ?? previous
    }

    public static func defaultWake(for dayStart: Date, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: 5, minute: 30, second: 0, of: dayStart) ?? dayStart
    }

    /// 12:00–23:59 is the previous evening; 00:00–11:59 is this morning (past midnight).
    public static func normalizedSleep(dayStart: Date, picked: Date, calendar: Calendar = .current) -> Date {
        let hour = calendar.component(.hour, from: picked)
        let minute = calendar.component(.minute, from: picked)
        let base = hour >= 12 ? (calendar.date(byAdding: .day, value: -1, to: dayStart) ?? dayStart) : dayStart
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base) ?? picked
    }

    public static func normalizedWake(dayStart: Date, picked: Date, calendar: Calendar = .current) -> Date {
        let hour = calendar.component(.hour, from: picked)
        let minute = calendar.component(.minute, from: picked)
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: dayStart) ?? picked
    }

    /// 十年持志早睡是否「做到」。未填时间不算做到。
    public static func didEarlySleep(_ date: Date?, calendar: Calendar = .current) -> Bool {
        guard let date else { return false }
        return ScoreEngine.sleepMinutesForScoring(date, calendar: calendar) <= earlySleepDeadlineMinutes
    }

    /// 十年持志早起是否「做到」。未填时间不算做到。
    public static func didEarlyWake(_ date: Date?, calendar: Calendar = .current) -> Bool {
        guard let date else { return false }
        return ScoreEngine.minutesFromMidnight(date, calendar: calendar) <= earlyWakeDeadlineMinutes
    }
}
