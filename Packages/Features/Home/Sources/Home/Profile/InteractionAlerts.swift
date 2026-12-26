import Foundation
import NetworkKit
import UserNotifications

/// 按账号、来源分别记录最近一批的时间和 ID，避免同秒的新评论被漏掉。
struct AlertCursor: Codable, Equatable {
    var time: Int64 = 0
    var ids: Set<String> = []

    mutating func takeNew(_ rows: [NoticeItem]) -> [NoticeItem] {
        let fresh = rows.filter {
            guard !$0.isRead, let t = Int64($0.createdAt) else { return false }
            return t > time || (t == time && !ids.contains($0.id))
        }
        for row in fresh {
            guard let t = Int64(row.createdAt) else { continue }
            if t > time { time = t; ids = [] }
            if t == time { ids.insert(row.id) }
        }
        return fresh
    }
}

@MainActor
public final class InteractionAlerts: ObservableObject {
    public static let shared = InteractionAlerts()
    @Published public private(set) var pending: String?
    private var recipient: String?
    private let center = UNUserNotificationCenter.current()
    private var sending: Set<String> = []

    private static func identifier(_ source: NoticeSource) -> String {
        "htz.interaction." + source.rawValue
    }

    public static func isInteraction(_ identifier: String) -> Bool {
        identifier.hasPrefix("htz.interaction.")
    }

    public func receive(_ info: [AnyHashable: Any]) {
        guard let account = info["account"] as? String, let key = info["key"] as? String else { return }
        recipient = account
        pending = key
    }

    public func consume() -> String? {
        defer { pending = nil; recipient = nil }
        return recipient == NoticeAccount.current?.key ? pending : nil
    }

    public func clear(_ source: NoticeSource) {
        let ids = [Self.identifier(source)]
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    public func reset() {
        pending = nil
        recipient = nil
        for source in NoticeCatalog.interactionSources {
            clear(source)
        }
    }

    func notify(_ batch: NoticeBatch, account: NoticeAccount) async {
        let permission = await center.notificationSettings().authorizationStatus
        for source in NoticeCatalog.interactionSources {
            guard account == NoticeAccount.current, let page = batch.pages[source] else { continue }
            guard page.unread > 0 else { clear(source); continue }
            guard permission == .authorized || permission == .provisional else { continue }
            let identifier = Self.identifier(source)
            let cache = identifier + "." + account.key
            guard sending.insert(cache).inserted else { continue }
            defer { sending.remove(cache) }
            let defaults = UserDefaults.standard
            var cursor = defaults.data(forKey: cache).flatMap { try? JSONDecoder().decode(AlertCursor.self, from: $0) } ?? AlertCursor()
            let fresh = cursor.takeNew(page.items)
            guard let latest = fresh.first else { continue }
            let content = UNMutableNotificationContent()
            content.title = source.label + "有新互动"
            content.body = page.unread > 1 ? "有 \(page.unread) 条未读互动，点此查看最新一条" : "点此查看这条互动"
            content.userInfo = ["account": account.key, "key": latest.key]
            do {
                try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
                guard account == NoticeAccount.current else { clear(source); continue }
                defaults.set(try JSONEncoder().encode(cursor), forKey: cache)
            } catch { continue } // 未发送成功不前移，下次回前台再试
        }
    }
}
