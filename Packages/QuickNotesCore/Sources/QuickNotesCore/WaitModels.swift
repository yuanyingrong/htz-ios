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
    public static func stats(_ entries: [WaitEntry], now: Date = Date()) -> NoteStats {
        NoteStats(
            today: entries.filter { NoteCalendar.isSameDay($0.occurredAt, now) }.count,
            total: entries.count
        )
    }

    /// The newest entry made today, the only one 撤销 may remove.
    public static func latestToday(_ entries: [WaitEntry], now: Date = Date()) -> WaitEntry? {
        entries
            .filter { NoteCalendar.isSameDay($0.occurredAt, now) }
            .max { $0.occurredAt < $1.occurredAt }
    }

    public static func progress(_ entries: [WaitEntry], stage: WaitStage, now: Date = Date()) -> WaitProgress {
        WaitProgress(today: stats(entries, now: now).today, goal: stage.dailyGoal)
    }

    public static func clean(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
