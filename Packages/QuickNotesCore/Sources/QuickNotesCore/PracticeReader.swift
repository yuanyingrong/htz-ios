import Foundation

/// 今天的养气功课：总分，加上七项各得了多少分。
public struct PracticeToday: Equatable, Sendable {
    public var score: Int
    public var points: [PracticeKind: Double]

    public init(score: Int, points: [PracticeKind: Double]) {
        self.score = score
        self.points = points
    }

    /// 某一项得到的分，没记就是 0。
    public func points(for kind: PracticeKind) -> Double { points[kind] ?? 0 }

    /// 这一项是否已经有分（印章亮不亮）。
    public func isLit(_ kind: PracticeKind) -> Bool { points(for: kind) > 0 }

    /// 0…1，这一项得分占它满分的比例，只用来画进度条。
    public func fraction(for kind: PracticeKind) -> Double {
        kind.maxScore > 0 ? min(max(points(for: kind) / kind.maxScore, 0), 1) : 0
    }

    /// 总分对应的一句话，只往上说，不写「还差」。
    public var phrase: String { ScoreCopy.phrase(for: score) }
}

/// 养气功课页和小组件共用的算法：同一份记录、同一套计分，两边不会算出不同的分。
public enum PracticeReader {
    /// 纯计算：记录从哪来都行（App 里是注入的存储，小组件里是共享文件）。
    public static func today(
        days: [PracticeDay],
        waitEntries: [WaitEntry],
        stage: WaitStage,
        now: Date = Date()
    ) -> PracticeToday {
        let key = NoteCalendar.dayKey(now)
        let record = PracticeLogic.record(
            days.first { $0.id == key },
            on: now,
            waitEntries: waitEntries,
            currentStage: stage,
            now: now
        )
        let breakdown = record.breakdown
        return PracticeToday(score: breakdown.displayTotal, points: breakdown.items)
    }

    public static func sharedStore() -> RecordStore<PracticeDay> {
        RecordStore<PracticeDay>(name: "practice", account: { QuickNotesShared.account })
    }

    /// 小组件用：读共享文件里今天的情况。没有登录返回 `nil`。
    public static func today(
        now: Date = Date(),
        store: RecordStore<PracticeDay> = sharedStore(),
        waitStore: RecordStore<WaitEntry> = WaitCounter.sharedStore(),
        account: String? = QuickNotesShared.account,
        stage: WaitStage? = nil
    ) -> PracticeToday? {
        guard let account, !account.isEmpty else { return nil }
        return today(
            days: store.all(),
            waitEntries: waitStore.all(),
            stage: stage ?? QuickNotesShared.stage(for: account) ?? .wide,
            now: now
        )
    }
}
