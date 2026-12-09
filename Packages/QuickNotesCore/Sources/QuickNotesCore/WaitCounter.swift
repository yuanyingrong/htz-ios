import Foundation

/// The one-tap path used by the widget, the lock-screen widget and the Control Center button.
/// It works on the shared account and the shared files only, so it runs inside the widget
/// extension without any of the app's other code.
public enum WaitCounter {
    public static func sharedStore() -> RecordStore<WaitEntry> {
        RecordStore<WaitEntry>(name: "wait", account: { QuickNotesShared.account })
    }

    /// Adds one 宽两秒 for the signed-in account, stamped with the stage the student chose.
    /// Returns the new counts, or `nil` when nobody is signed in (nothing is recorded).
    @discardableResult
    public static func increment(
        now: Date = Date(),
        store: RecordStore<WaitEntry> = sharedStore(),
        account: String? = QuickNotesShared.account,
        stage: WaitStage? = nil
    ) -> NoteStats? {
        guard let account, !account.isEmpty else { return nil }
        let entry = WaitEntry(
            id: UUID(),
            occurredAt: now,
            stage: stage ?? QuickNotesShared.stage(for: account) ?? .wide
        )
        store.add(entry)
        QuickNotesShared.reloadWidgets()
        let current = entry.stage
        return WaitLogic.stats(store.all(), stage: current, now: now)
    }

    /// Today's count against the goal of the stage the student chose (宽两秒 when none yet),
    /// or `nil` when nobody is signed in.
    public static func progress(
        now: Date = Date(),
        store: RecordStore<WaitEntry> = sharedStore(),
        account: String? = QuickNotesShared.account,
        stage: WaitStage? = nil
    ) -> WaitProgress? {
        guard let account, !account.isEmpty else { return nil }
        let current = stage ?? QuickNotesShared.stage(for: account) ?? .wide
        return WaitLogic.progress(store.all(), stage: current, now: now)
    }

    /// 今日次数 + 展示用总次数（未达标先显示到昨天的累计，达标后再加今天）；没登录返回 `nil`。
    public static func stats(
        now: Date = Date(),
        store: RecordStore<WaitEntry> = sharedStore(),
        account: String? = QuickNotesShared.account,
        stage: WaitStage? = nil
    ) -> NoteStats? {
        guard let account, !account.isEmpty else { return nil }
        let current = stage ?? QuickNotesShared.stage(for: account) ?? .wide
        return WaitLogic.stats(store.all(), stage: current, now: now)
    }
}
