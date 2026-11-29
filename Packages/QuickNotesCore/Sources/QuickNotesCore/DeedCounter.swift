import Foundation

/// 小组件用的善本计数：只读，只数条数。
///
/// 善本的完整模型（内容、标签、可见性）在 App 里，小组件不需要，也不该碰。这里只读文件里每条记录的
/// `id`、`occurredAt` 和同步状态 `sync`（只为不把已删除的算进去），其余字段解码时直接忽略。**只读**很重要：用这个精简模型写回去会把别的字段丢掉，
/// 所以存储对象是私有的，对外只有 `stats`。
///
/// 文件名 `deeds` 和字段名要和 App 里的 `DeedEntry` 保持一致；QuickNotesTests 里有一条测试用真实的
/// `DeedEntry` 写文件再用这里读，哪边改了名那条测试会立刻报红。
public enum DeedCounter {
    public static let storeName = "deeds"

    struct Stamp: Codable, Identifiable, Sendable {
        var id: UUID
        var occurredAt: Date
        /// 同步状态。「已删除、等着通知服务端」的记录还留在文件里，但已经不算数了。
        var sync: String?

        var isDeleted: Bool { sync == "pendingDelete" }
    }

    private static func sharedStore() -> RecordStore<Stamp> {
        RecordStore<Stamp>(name: storeName, account: { QuickNotesShared.account })
    }

    /// 今日条数和累计条数。没有登录返回 `nil`。
    public static func stats(now: Date = Date(), account: String? = QuickNotesShared.account) -> NoteStats? {
        guard let account, !account.isEmpty else { return nil }
        return stats(sharedStore().all(), now: now)
    }

    static func stats(_ allStamps: [Stamp], now: Date) -> NoteStats {
        let stamps = allStamps.filter { !$0.isDeleted }
        return NoteStats(
            today: stamps.filter { NoteCalendar.isSameDay($0.occurredAt, now) }.count,
            total: stamps.count
        )
    }

    /// 从指定目录读（测试用，包括 App 那边用真实的善本文件核对格式是否还对得上）。
    public static func stats(directory: URL?, account: String, now: Date) -> NoteStats {
        let store = RecordStore<Stamp>(name: storeName, directory: directory, account: { account })
        return stats(store.all(), now: now)
    }
}
