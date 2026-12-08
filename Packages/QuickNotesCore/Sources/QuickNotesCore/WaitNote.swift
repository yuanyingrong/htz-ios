import Foundation

/// 宽两秒页上写的「心得体会」，一天一条。同步到十年持志的 `share`（H5 同名「心得体会」）。
public struct WaitNote: Codable, Equatable, Identifiable, Sendable {
    /// `yyyy-MM-dd`, local time.
    public var id: String
    public var text: String
    public var updatedAt: Date

    public init(id: String, text: String, updatedAt: Date) {
        self.id = id
        self.text = text
        self.updatedAt = updatedAt
    }
}

public enum WaitNotes {
    public static let storeName = "waitnote"

    public static func sharedStore() -> RecordStore<WaitNote> {
        RecordStore<WaitNote>(name: storeName, account: { QuickNotesShared.account })
    }

    /// 某一天写的心得；没写过是 `nil`（和「写过又清空」的 `""` 不同，同步时前者保留十年持志里已有的）。
    public static func text(on day: Date, in store: RecordStore<WaitNote> = sharedStore()) -> String? {
        let key = NoteCalendar.dayKey(day)
        return store.all().first { $0.id == key }?.text
    }

    public static func save(_ text: String, on day: Date, in store: RecordStore<WaitNote> = sharedStore(), now: Date = Date()) {
        let key = NoteCalendar.dayKey(day)
        let note = WaitNote(id: key, text: text, updatedAt: now)
        if store.all().contains(where: { $0.id == key }) {
            store.replace(note)
        } else {
            store.add(note)
        }
    }
}
