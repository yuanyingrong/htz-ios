import ComposableArchitecture
import Foundation
import NetworkKit
import QuickNotesCore

/// 四施，加上「改过」。标签可选，不选也能记。
public enum DeedKind: String, Codable, CaseIterable, Equatable, Sendable {
    case wealth      // 财施
    case dharma      // 法施
    case fearless    // 无畏施
    case convenience // 方便施
    case amends      // 改过

    /// 服务端默认分类的 id（后台种子数据里固定的几个）。老记录只有 `kind`，同步时靠它对上分类。
    public var categoryID: String {
        switch self {
        case .wealth: return "cat_wealth"
        case .dharma: return "cat_dharma"
        case .fearless: return "cat_fearless"
        case .convenience: return "cat_convenient"
        case .amends: return "cat_amends"
        }
    }

    public init?(categoryID: String) {
        guard let kind = Self.allCases.first(where: { $0.categoryID == categoryID }) else { return nil }
        self = kind
    }

    public var title: String {
        switch self {
        case .wealth: return "财施"
        case .dharma: return "法施"
        case .fearless: return "无畏施"
        case .convenience: return "方便施"
        case .amends: return "改过"
        }
    }
}

public enum DeedVisibility: String, Codable, Equatable, Sendable {
    /// 只有自己看得到。
    case `private`
    /// 出现在善本圈。新记的善本默认是这个，每条都可以改成私密。
    case shared
}

/// 这条善本和服务端对上了没有。善本先存在本机（离线也能记、小组件马上有数），再在后台和服务端对齐。
public enum DeedSyncState: String, Codable, Equatable, Sendable {
    /// 只在本机：旧版记的，学员还没同意放到服务端。不会被上传。
    case localOnly
    /// 新记的，等着发到服务端。
    case pendingCreate
    /// 改过，等着发到服务端。
    case pendingUpdate
    /// 已经删了，等着告诉服务端。界面和统计里都不再出现。
    case pendingDelete
    /// 和服务端一致。
    case synced
    /// 服务端明确说这条不行（内容、日期、分类不合要求）。改了内容再保存就会重新发。
    case rejected
}

public enum DeedSource: String, Codable, Equatable, Sendable {
    /// 在 App 里记的。
    case app
    /// 本机旧记录导入的。
    case `import`
}

public struct DeedEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var content: String
    /// 老数据里的四施标签。新记的善本用 `categoryIDs`；这里在保存时跟着分类走（周小结按它统计）。
    public var kind: DeedKind?
    public var occurredAt: Date
    public var createdAt: Date
    public var updatedAt: Date
    public var visibility: DeedVisibility
    /// 服务端的分类、标签、图片（文件 ID）。
    public var categoryIDs: [String]
    public var tagIDs: [String]
    public var photos: [String]
    /// 服务端给的 id；还没发出去的是 nil。
    public var serverID: String?
    public var sync: DeedSyncState
    public var source: DeedSource

    public init(
        id: UUID,
        content: String,
        kind: DeedKind? = nil,
        occurredAt: Date,
        createdAt: Date,
        updatedAt: Date,
        visibility: DeedVisibility = .private,
        categoryIDs: [String] = [],
        tagIDs: [String] = [],
        photos: [String] = [],
        serverID: String? = nil,
        sync: DeedSyncState = .localOnly,
        source: DeedSource = .app
    ) {
        self.id = id
        self.content = content
        self.kind = kind
        self.occurredAt = occurredAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.visibility = visibility
        self.categoryIDs = categoryIDs
        self.tagIDs = tagIDs
        self.photos = photos
        self.serverID = serverID
        self.sync = sync
        self.source = source
    }

    /// 旧版本写下的文件没有新字段：缺了就按「只在本机、私密」读，绝不会因此被悄悄上传或公开。
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        content = try container.decode(String.self, forKey: .content)
        kind = try? container.decodeIfPresent(DeedKind.self, forKey: .kind)
        occurredAt = try container.decode(Date.self, forKey: .occurredAt)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        visibility = (try? container.decodeIfPresent(DeedVisibility.self, forKey: .visibility)) ?? .private
        categoryIDs = (try? container.decodeIfPresent([String].self, forKey: .categoryIDs)) ?? []
        tagIDs = (try? container.decodeIfPresent([String].self, forKey: .tagIDs)) ?? []
        photos = (try? container.decodeIfPresent([String].self, forKey: .photos)) ?? []
        serverID = try? container.decodeIfPresent(String.self, forKey: .serverID)
        sync = (try? container.decodeIfPresent(DeedSyncState.self, forKey: .sync)) ?? .localOnly
        source = (try? container.decodeIfPresent(DeedSource.self, forKey: .source)) ?? .app
    }

    /// 要发给服务端的分类：新字段优先，老记录退回到四施标签对应的那一个。
    public var effectiveCategoryIDs: [String] {
        if !categoryIDs.isEmpty { return categoryIDs }
        return kind.map { [$0.categoryID] } ?? []
    }

    /// 界面上还看得到吗（已删除、等着通知服务端的不算）。
    public var isVisible: Bool { sync != .pendingDelete }
}

public enum DeedLogic {
    public static func stats(_ entries: [DeedEntry], now: Date = Date()) -> NoteStats {
        NoteStats(
            today: entries.filter { NoteCalendar.isSameDay($0.occurredAt, now) }.count,
            total: entries.count
        )
    }

    public static func entries(on day: Date, in entries: [DeedEntry]) -> [DeedEntry] {
        entries
            .filter { NoteCalendar.isSameDay($0.occurredAt, day) }
            .sorted { $0.occurredAt > $1.occurredAt }
    }

    /// Entries in the Sunday-to-Saturday week containing `date`, newest first.
    public static func entries(inWeekOf date: Date, in entries: [DeedEntry]) -> [DeedEntry] {
        let start = NoteCalendar.startOfWeek(date)
        let end = NoteCalendar.endOfWeek(date)
        return entries
            .filter { $0.occurredAt >= start && $0.occurredAt < end }
            .sorted { $0.occurredAt > $1.occurredAt }
    }

    /// Counts per tag for the weekly summary; untagged entries are not listed.
    public static func kindCounts(_ entries: [DeedEntry]) -> [(kind: DeedKind, count: Int)] {
        DeedKind.allCases.compactMap { kind in
            let count = entries.filter { $0.kind == kind }.count
            return count > 0 ? (kind, count) : nil
        }
    }
}

public struct DeedStoreClient: Sendable {
    /// 界面、统计、周小结用：不含已删除（等着通知服务端）的。
    public var all: @Sendable () -> [DeedEntry]
    public var add: @Sendable (DeedEntry) -> Void
    public var replace: @Sendable (DeedEntry) -> Void
    /// 删除。已经发到过服务端的先做「已删除」标记，等同步把删除告诉服务端；没发过的直接删掉。
    public var remove: @Sendable (UUID) -> Void

    /// 同步引擎专用：全部记录，含「已删除」标记的。
    public var allIncludingDeleted: @Sendable () -> [DeedEntry]
    /// 同步引擎专用：写入（有就改，没有就加）。不会再触发一次同步，只刷新小组件。
    public var put: @Sendable (DeedEntry) -> Void
    /// 同步引擎专用：真正删掉。
    public var purge: @Sendable (UUID) -> Void

    public init(
        all: @escaping @Sendable () -> [DeedEntry],
        add: @escaping @Sendable (DeedEntry) -> Void,
        replace: @escaping @Sendable (DeedEntry) -> Void,
        remove: @escaping @Sendable (UUID) -> Void,
        allIncludingDeleted: (@Sendable () -> [DeedEntry])? = nil,
        put: (@Sendable (DeedEntry) -> Void)? = nil,
        purge: (@Sendable (UUID) -> Void)? = nil
    ) {
        self.all = all
        self.add = add
        self.replace = replace
        self.remove = remove
        self.allIncludingDeleted = allIncludingDeleted ?? all
        self.put = put ?? replace
        self.purge = purge ?? remove
    }

    /// `didChange`：学员自己改了记录之后（要去同步、要刷新小组件）；`didSettle`：同步引擎写回之后（只刷新小组件）。
    static func make(
        _ store: RecordStore<DeedEntry>,
        didChange: @escaping @Sendable () -> Void = {},
        didSettle: @escaping @Sendable () -> Void = {}
    ) -> DeedStoreClient {
        DeedStoreClient(
            all: { store.all().filter(\.isVisible) },
            add: { store.add($0); didChange() },
            replace: { store.replace($0); didChange() },
            remove: { id in
                if var entry = store.all().first(where: { $0.id == id }), entry.serverID != nil, entry.sync != .localOnly {
                    entry.sync = .pendingDelete
                    store.replace(entry)
                } else {
                    store.remove(id: id)
                }
                didChange()
            },
            allIncludingDeleted: { store.all() },
            put: { entry in
                if store.all().contains(where: { $0.id == entry.id }) { store.replace(entry) } else { store.add(entry) }
                didSettle()
            },
            purge: { store.remove(id: $0); didSettle() }
        )
    }
}

extension DeedStoreClient: DependencyKey {
    public static let liveValue = make(
        RecordStore<DeedEntry>(name: DeedCounter.storeName, account: { AuthManager.shared.unionid }),
        didChange: {
            QuickNotesShared.reloadWidgets()
            DeedSyncCenter.shared.kick()
            // 十年持志里的「善本」条数跟着变。
            CheckInSyncCenter.shared.kick()
        },
        didSettle: { QuickNotesShared.reloadWidgets() }
    )

    /// A fresh in-memory store per test.
    public static var testValue: DeedStoreClient {
        make(RecordStore<DeedEntry>(name: "deeds", directory: nil, account: { "test" }))
    }
}

extension DependencyValues {
    public var deedStore: DeedStoreClient {
        get { self[DeedStoreClient.self] }
        set { self[DeedStoreClient.self] = newValue }
    }
}
