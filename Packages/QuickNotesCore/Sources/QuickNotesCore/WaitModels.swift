import Foundation

/// 学员自选的阶段，之后可以换。
public enum WaitStage: String, Codable, CaseIterable, Equatable, Sendable {
    case wide      // 宽两秒
    case chengRen  // 成人成己
    case daXiao    // 大小先后

    public var title: String {
        switch self {
        case .wide: return "宽两秒"
        case .chengRen: return "成人成己"
        case .daXiao: return "大小先后"
        }
    }

    /// 每天练习的目标次数：宽两秒 20，成人成己 30，大小先后 40。
    public var dailyGoal: Int {
        switch self {
        case .wide: return 20
        case .chengRen: return 30
        case .daXiao: return 40
        }
    }
}

/// Today's count against the stage's daily goal. Going past the goal is fine; the ring just stays full.
public struct WaitProgress: Equatable, Sendable {
    public var today: Int
    public var goal: Int

    public init(today: Int, goal: Int) {
        self.today = today
        self.goal = goal
    }

    /// 0…1 for the ring.
    public var fraction: Double {
        goal > 0 ? min(Double(today) / Double(goal), 1) : 0
    }

    public var isDone: Bool { goal > 0 && today >= goal }
}

/// One tap of 「次数 +1」.
public struct WaitEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var occurredAt: Date
    public var stage: WaitStage
    public init(id: UUID, occurredAt: Date, stage: WaitStage) {
        self.id = id
        self.occurredAt = occurredAt
        self.stage = stage
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        occurredAt = try container.decode(Date.self, forKey: .occurredAt)
        stage = (try? container.decodeIfPresent(WaitStage.self, forKey: .stage)) ?? .wide
    }
}

public enum WaitLogic {
    /// `today` = 当天次数。
    /// `total` = 页面 / 小组件展示用：未到达目标时先显示到昨天的累计；达标后再加上今天
    /// （与学员在打卡页看到「累计还在、达标后更新」的感受对齐）。写入打卡的字段仍用 `checkInStyleTotal`。
    public static func stats(
        _ entries: [WaitEntry],
        stage: WaitStage = .wide,
        now: Date = Date()
    ) -> NoteStats {
        let today = entries.filter { NoteCalendar.isSameDay($0.occurredAt, now) }.count
        let carried = carriedTotal(entries, stage: stage, now: now)
        let total = today >= stage.dailyGoal ? carried + today : carried
        return NoteStats(today: today, total: total)
    }

    /// 与 H5 / `CheckInPayload` 的 `kuanLiangMiaoCount` 一致：当天没到阶段目标 → 0；
    /// 到了 → 前一天的总次数 + 当天次数。中间空日等同于前一天无记录（按 0）。
    public static func checkInStyleTotal(
        _ entries: [WaitEntry],
        stage: WaitStage,
        now: Date = Date()
    ) -> Int {
        runningTotal(entries, stage: stage, through: NoteCalendar.startOfDay(now), now: now)
    }

    /// 昨天结束时已经累计的总次数：今天没练到阶段目标，这一部分就会归零。
    /// 归零提醒用它说「有多少累计在」；它在当天不会因为点按而变，所以可以提前写进通知文案。
    public static func carriedTotal(
        _ entries: [WaitEntry],
        stage: WaitStage,
        now: Date = Date()
    ) -> Int {
        guard let yesterday = NoteCalendar.calendar.date(byAdding: .day, value: -1, to: NoteCalendar.startOfDay(now)) else {
            return 0
        }
        return runningTotal(entries, stage: stage, through: yesterday, now: now)
    }

    /// 从第一条记录那天算到 `end`（含）那天为止的总次数。
    private static func runningTotal(
        _ entries: [WaitEntry],
        stage: WaitStage,
        through end: Date,
        now: Date
    ) -> Int {
        guard let first = entries.map(\.occurredAt).min() else {
            return 0
        }
        var running = 0
        var day = NoteCalendar.startOfDay(first)
        while day <= end {
            let wait = PracticeLogic.wait(for: day, entries: entries, currentStage: stage, now: now)
            if wait.count < wait.goal {
                running = 0
            } else {
                running += wait.count
            }
            guard let next = NoteCalendar.calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return running
    }

    /// The newest entry made today, the only one 撤销 may remove.
    public static func latestToday(_ entries: [WaitEntry], now: Date = Date()) -> WaitEntry? {
        entries
            .filter { NoteCalendar.isSameDay($0.occurredAt, now) }
            .max { $0.occurredAt < $1.occurredAt }
    }

    public static func progress(_ entries: [WaitEntry], stage: WaitStage, now: Date = Date()) -> WaitProgress {
        WaitProgress(
            today: entries.filter { NoteCalendar.isSameDay($0.occurredAt, now) }.count,
            goal: stage.dailyGoal
        )
    }

    public static func clean(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
