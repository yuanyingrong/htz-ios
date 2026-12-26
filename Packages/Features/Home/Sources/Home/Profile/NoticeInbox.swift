import Foundation
import NetworkKit

/// 三个服务独立分页、独立标记。单个站点暂时不可用时保留其上一份数据。
public struct NoticeBatch: Equatable, Sendable {
    var pages: [NoticeSource: NoticePage] = [:]
    var failed: Set<NoticeSource> = []

    static func load(_ requests: [NoticeSource: Int], account: NoticeAccount, client: NoticeClient) async -> Self {
        await withTaskGroup(of: (NoticeSource, NoticePage?).self) { group in
            for (source, index) in requests {
                group.addTask { (source, try? await client.page(account, source, index)) }
            }
            var result = Self()
            for await (source, page) in group {
                if let page { result.pages[source] = page }
                else { result.failed.insert(source) }
            }
            return result
        }
    }
}

struct NoticeInbox: Equatable {
    static var first: [NoticeSource: Int] {
        return Dictionary(uniqueKeysWithValues: NoticeCatalog.sources.map { ($0, 0) })
    }
    var items: [NoticeItem] = []
    var counts: [NoticeSource: Int] = [:]
    var next: [NoticeSource: Int] = [:]
    var retry: [NoticeSource: Int] = [:]
    var unread: Int { counts.values.reduce(0, +) }

    mutating func apply(_ batch: NoticeBatch, requests: [NoticeSource: Int]) {
        for source in batch.failed { retry[source] = requests[source] }
        var rows = Dictionary(uniqueKeysWithValues: items.map { ($0.key, $0) })
        for (source, page) in batch.pages {
            let index = requests[source] ?? 0
            if index == 0 { rows = rows.filter { $0.value.source != source } }
            retry[source] = nil
            next[source] = page.hasMore ? index + 1 : nil
            for item in page.items where !item.id.isEmpty { rows[item.key] = item }
            counts[source] = source == .system
                ? rows.values.filter { $0.source == .system && !$0.isRead }.count : page.unread
        }
        items = rows.values.sorted {
            let lhs = NoticeDate.date($0.createdAt) ?? .distantPast
            let rhs = NoticeDate.date($1.createdAt) ?? .distantPast
            return lhs == rhs ? $0.key > $1.key : lhs > rhs
        }
    }

    mutating func mark(_ source: NoticeSource, ids: [String]?) {
        var changed = 0
        for i in items.indices where items[i].source == source && !items[i].isRead {
            guard ids?.contains(items[i].id) ?? true else { continue }
            items[i].isRead = true
            changed += 1
        }
        counts[source] = ids == nil ? 0 : max(0, (counts[source] ?? 0) - changed)
    }
}
