import ComposableArchitecture
import Foundation
import NetworkKit

// 善本和服务端对齐。
//
// 善本先存在本机（离线也能记，小组件马上有数），再在后台发到服务端；也会把服务端上的拉回来
// （换手机、重装之后数据还在）。每条记录自己带着「对齐到哪一步了」（`DeedSyncState`），所以
// 断网、被杀进程、中途失败都不会丢字，下次接着发。

/// 善本的「日」一律按东八区，和服务端、H5 一致，不受手机时区影响。
enum ShanbenDay {
    static let zone = TimeZone(secondsFromGMT: 8 * 3600)!

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    /// yyyy-MM-dd（东八区）。
    static func string(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// 那一天东八区的正午。
    static func noon(_ day: String) -> Date? {
        let pieces = day.split(separator: "-").compactMap { Int($0) }
        guard pieces.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: pieces[0], month: pieces[1], day: pieces[2], hour: 12))
    }
}

public struct DeedSyncReport: Equatable, Sendable {
    /// 这一趟发出去了几条（新增、修改、删除）。
    public var pushed = 0
    /// 从服务端新拉回来或更新了几条。
    public var pulled = 0
    /// 因为服务端已经没有了而在本机删掉几条。
    public var removed = 0
    /// 被服务端明确拒绝的有几条。
    public var rejected = 0
    /// 还没发出去的有几条（含这一趟失败的）。
    public var pending = 0
    /// 没跑完的原因（没网、登录过期、服务端出错）；nil 表示正常跑完。
    public var stoppedBy: ShanbenError?
    /// 没登录，什么都没做。
    public var skipped = false

    public init() {}
}

/// 对齐的全部逻辑。网络和存储都是传进来的，所以可以在测试里用假的，一步步验证。
public final class DeedSyncEngine: @unchecked Sendable {
    private let store: DeedStoreClient
    private let shanben: ShanbenClient
    private let now: @Sendable () -> Date
    private let canSync: @Sendable () -> Bool

    /// 一次拉取最多翻多少页（每页 100 条），防止出问题时无休止地拉。
    static let pageSize = 100
    static let importBatch = 100
    private let maxPages: Int

    public init(
        store: DeedStoreClient,
        shanben: ShanbenClient,
        now: @escaping @Sendable () -> Date = { Date() },
        canSync: @escaping @Sendable () -> Bool = { true },
        maxPages: Int = 50
    ) {
        self.maxPages = maxPages
        self.store = store
        self.shanben = shanben
        self.now = now
        self.canSync = canSync
    }

    // MARK: Run

    public func run() async -> DeedSyncReport {
        var report = DeedSyncReport()
        guard canSync() else {
            report.skipped = true
            return report
        }

        report.stoppedBy = await push(&report)
        // 网络都不通就别拉了；其它情况（比如有一条被拒绝）不影响把服务端的拉回来。
        if report.stoppedBy == nil || report.stoppedBy?.isRetryable == false {
            if let stopped = await pull(&report) { report.stoppedBy = report.stoppedBy ?? stopped }
        }
        report.pending = store.allIncludingDeleted().filter {
            $0.sync == .pendingCreate || $0.sync == .pendingUpdate || $0.sync == .pendingDelete
        }.count
        return report
    }

    // MARK: Push

    private func draft(for entry: DeedEntry, source: DeedSource? = nil) -> ShanbenDeedDraft {
        ShanbenDeedDraft(
            clientId: entry.id.uuidString,
            content: entry.content,
            categoryIds: entry.effectiveCategoryIDs,
            tagIds: entry.tagIDs,
            occurredDate: ShanbenDay.string(entry.occurredAt),
            visibility: entry.visibility.rawValue,
            photos: entry.photos,
            source: (source ?? entry.source).rawValue
        )
    }

    /// 发出去之后写回：这一条在发的时候学员又改了的话，不能把新改的盖掉。
    private func settle(_ sent: DeedEntry, serverID: String) {
        guard var current = store.allIncludingDeleted().first(where: { $0.id == sent.id }) else { return }
        current.serverID = serverID
        if current.updatedAt == sent.updatedAt && current.sync == sent.sync {
            current.sync = .synced
        } else if current.sync == .pendingCreate {
            current.sync = .pendingUpdate // 已经在服务端有了，后来的改动再发一次修改
        }
        store.put(current)
    }

    private func markRejected(_ entry: DeedEntry) {
        guard var current = store.allIncludingDeleted().first(where: { $0.id == entry.id }) else { return }
        current.sync = .rejected
        store.put(current)
    }

    /// 返回 nil 表示这一趟都发完了（被拒绝的不算中断）；返回错误表示该停了（没网、登录过期、服务端出错）。
    private func push(_ report: inout DeedSyncReport) async -> ShanbenError? {
        let queue = store.allIncludingDeleted()
            .filter { $0.sync == .pendingCreate || $0.sync == .pendingUpdate || $0.sync == .pendingDelete }
            .sorted { $0.updatedAt < $1.updatedAt }

        var importing: [DeedEntry] = []
        for entry in queue {
            do {
                switch entry.sync {
                case .pendingDelete:
                    guard let serverID = entry.serverID else {
                        store.purge(entry.id) // 从没发出去过，直接删
                        continue
                    }
                    do {
                        try await shanben.deleteDeed(serverID)
                    } catch ShanbenError.rejected(let code) where code == 30404 {
                        // 服务端早就没有了，目的达到
                    }
                    store.purge(entry.id)
                    report.pushed += 1

                case .pendingUpdate where entry.serverID != nil:
                    _ = try await shanben.updateDeed(entry.serverID ?? "", draft(for: entry))
                    settle(entry, serverID: entry.serverID ?? "")
                    report.pushed += 1

                case .pendingCreate, .pendingUpdate:
                    if entry.source == .import {
                        importing.append(entry) // 导入的走批量接口
                    } else {
                        let remote = try await shanben.createDeed(draft(for: entry))
                        settle(entry, serverID: remote.id)
                        report.pushed += 1
                    }

                default:
                    continue
                }
            } catch let error as ShanbenError {
                if error.isRetryable { return error }
                markRejected(entry)
                report.rejected += 1
            } catch {
                return .offline
            }
        }
        return await pushImports(importing, &report)
    }

    private func pushImports(_ entries: [DeedEntry], _ report: inout DeedSyncReport) async -> ShanbenError? {
        for batch in stride(from: 0, to: entries.count, by: Self.importBatch).map({ Array(entries[$0..<min($0 + Self.importBatch, entries.count)]) }) {
            do {
                let results = try await shanben.importDeeds(batch.map { draft(for: $0) })
                let byClient = Dictionary(results.map { ($0.clientId.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
                for entry in batch {
                    if let result = byClient[entry.id.uuidString.lowercased()], result.succeeded, let id = result.id {
                        settle(entry, serverID: id)
                        report.pushed += 1
                    } else {
                        markRejected(entry)
                        report.rejected += 1
                    }
                }
            } catch let error as ShanbenError {
                if error.isRetryable { return error }
                batch.forEach(markRejected)
                report.rejected += batch.count
            } catch {
                return .offline
            }
        }
        return nil
    }

    // MARK: Pull

    /// 把服务端上的拉回来合并进本机。返回错误表示没拉完（这时不会删本机的任何东西）。
    private func pull(_ report: inout DeedSyncReport) async -> ShanbenError? {
        var remote: [ShanbenRemoteDeed] = []
        var complete = false
        for page in 0..<maxPages {
            do {
                let list = try await shanben.myDeeds(page, Self.pageSize)
                remote += list
                if list.count < Self.pageSize {
                    complete = true
                    break
                }
            } catch let error as ShanbenError {
                return error
            } catch {
                return .offline
            }
        }
        merge(remote, complete: complete, &report)
        return nil
    }

    private func merge(_ remote: [ShanbenRemoteDeed], complete: Bool, _ report: inout DeedSyncReport) {
        let local = store.allIncludingDeleted()
        var byServer: [String: DeedEntry] = [:]
        var byID: [String: DeedEntry] = [:]
        for entry in local {
            if let serverID = entry.serverID { byServer[serverID] = entry }
            byID[entry.id.uuidString.lowercased()] = entry
        }

        var seen = Set<String>()
        for r in remote {
            seen.insert(r.id)
            guard let existing = byServer[r.id] ?? byID[r.clientId.lowercased()] else {
                store.put(Self.entry(from: r, existing: nil))
                report.pulled += 1
                continue
            }
            switch existing.sync {
            case .synced:
                // 本机这条和服务端已经对上、没有未发出的改动，所以只要服务端的内容和本机不一样，
                // 就一定是在别处改过了：以服务端为准。不比时间戳——手机和服务器的时钟不一样，
                // 服务端的时间还只精确到秒，同一秒里改两次就会漏掉。
                let incoming = Self.entry(from: r, existing: existing)
                if !Self.sameContent(incoming, existing) {
                    store.put(incoming)
                    report.pulled += 1
                }
            case .pendingCreate where existing.serverID == nil && r.clientId.lowercased() == existing.id.uuidString.lowercased():
                // 上次发出去了但没收到回执：服务端已经有了，认下来，不重复发
                var adopted = existing
                adopted.serverID = r.id
                adopted.sync = .pendingUpdate
                store.put(adopted)
            default:
                break // 本机还有没发出去的改动：以本机为准，下一趟发
            }
        }

        // 只有确认拉全了，才把「服务端已经没有」的本机记录删掉（在别处删了、或被后台删了）
        guard complete else { return }
        for entry in local where entry.sync == .synced {
            if let serverID = entry.serverID, !seen.contains(serverID) {
                store.purge(entry.id)
                report.removed += 1
            }
        }
    }

    /// 学员看得到、关心的内容是不是一样（不比同步状态和各种时间戳）。
    static func sameContent(_ a: DeedEntry, _ b: DeedEntry) -> Bool {
        a.content == b.content
            && a.visibility == b.visibility
            && a.effectiveCategoryIDs == b.effectiveCategoryIDs
            && a.tagIDs == b.tagIDs
            && a.photos == b.photos
            && a.serverID == b.serverID
            && ShanbenDay.string(a.occurredAt) == ShanbenDay.string(b.occurredAt)
    }

    /// 服务端的一条变成本机的一条。时间只有日期的话，同一天里保留本机原来的具体时间。
    static func entry(from r: ShanbenRemoteDeed, existing: DeedEntry?) -> DeedEntry {
        var occurred = existing?.occurredAt ?? Date(timeIntervalSince1970: TimeInterval(r.occurredAt))
        if let existing, ShanbenDay.string(existing.occurredAt) == r.occurredDate {
            occurred = existing.occurredAt
        } else if let noon = ShanbenDay.noon(r.occurredDate) {
            occurred = noon
        }
        let categories = r.categoryIds
        return DeedEntry(
            id: existing?.id ?? UUID(uuidString: r.clientId) ?? UUID(),
            content: r.content,
            kind: categories.compactMap(DeedKind.init(categoryID:)).first,
            occurredAt: occurred,
            createdAt: Date(timeIntervalSince1970: TimeInterval(r.createdAt)),
            updatedAt: Date(timeIntervalSince1970: TimeInterval(r.updatedAt)),
            visibility: DeedVisibility(rawValue: r.visibility) ?? .shared,
            categoryIDs: categories,
            tagIDs: r.tagIds,
            photos: r.photos,
            serverID: r.id,
            sync: .synced,
            source: DeedSource(rawValue: r.source) ?? .app
        )
    }

    // MARK: 旧记录导入

    /// 学员同意之后，把「只在本机」的旧记录排进发送队列（走导入，默认私密保持不变）。返回有几条。
    @discardableResult
    public func queueLocalForImport() -> Int {
        let local = store.allIncludingDeleted().filter { $0.sync == .localOnly }
        for var entry in local {
            entry.sync = .pendingCreate
            entry.source = .import
            store.put(entry)
        }
        return local.count
    }

    public func localOnlyCount() -> Int {
        store.allIncludingDeleted().filter { $0.sync == .localOnly }.count
    }
}

// MARK: - 真实环境里的单飞和触发

/// 同一时间只跑一趟；跑的时候又有人叫了，跑完再补一趟，不会漏也不会叠。
public actor DeedSyncCenter {
    public static let shared = DeedSyncCenter()

    private var running = false
    private var again = false

    private init() {}

    private nonisolated func engine() -> DeedSyncEngine {
        DeedSyncEngine(
            store: DeedStoreClient.liveValue,
            shanben: ShanbenClient.liveValue,
            canSync: { AuthManager.shared.token != nil }
        )
    }

    /// 不等结果，后台去发。
    public nonisolated func kick() {
        Task { _ = await run() }
    }

    @discardableResult
    public func run() async -> DeedSyncReport {
        if running {
            again = true
            return DeedSyncReport()
        }
        running = true
        defer { running = false }
        var last = DeedSyncReport()
        repeat {
            again = false
            last = await engine().run()
            // 没网或出错就别马上再来一遍了，等下一次触发
            if last.stoppedBy != nil { break }
        } while again
        return last
    }
}

/// 给 reducer 用的入口，测试里可以替换。
public struct DeedSyncClient: Sendable {
    public var run: @Sendable () async -> DeedSyncReport
    /// 要不要问学员「把本机旧记录放到云端」：有几条可以导入。没登录、或学员选过「先不用」就是 0。
    public var importOffer: @Sendable () -> Int
    /// 学员同意了：把旧记录排进发送队列，返回有几条。
    public var queueLocalForImport: @Sendable () -> Int
    /// 学员选了「先不用」：以后不再问（旧记录还在本机，不受影响）。
    public var dismissImportOffer: @Sendable () -> Void

    public init(
        run: @escaping @Sendable () async -> DeedSyncReport,
        importOffer: @escaping @Sendable () -> Int,
        queueLocalForImport: @escaping @Sendable () -> Int,
        dismissImportOffer: @escaping @Sendable () -> Void
    ) {
        self.run = run
        self.importOffer = importOffer
        self.queueLocalForImport = queueLocalForImport
        self.dismissImportOffer = dismissImportOffer
    }
}

extension DeedSyncClient: DependencyKey {
    /// 「先不用」按账号记，换账号登录不受影响。
    private static func dismissedKey() -> String { "shanben.importDismissed.\(AuthManager.shared.unionid ?? "-")" }

    public static let liveValue: DeedSyncClient = {
        let engine = DeedSyncEngine(
            store: DeedStoreClient.liveValue,
            shanben: ShanbenClient.liveValue,
            canSync: { AuthManager.shared.token != nil }
        )
        return DeedSyncClient(
            run: { await DeedSyncCenter.shared.run() },
            importOffer: {
                guard AuthManager.shared.token != nil, !UserDefaults.standard.bool(forKey: dismissedKey()) else { return 0 }
                return engine.localOnlyCount()
            },
            queueLocalForImport: {
                let count = engine.queueLocalForImport()
                DeedSyncCenter.shared.kick()
                return count
            },
            dismissImportOffer: { UserDefaults.standard.set(true, forKey: dismissedKey()) }
        )
    }()

    public static let testValue = DeedSyncClient(
        run: { DeedSyncReport() },
        importOffer: { 0 },
        queueLocalForImport: { 0 },
        dismissImportOffer: {}
    )
}

public extension DependencyValues {
    var deedSync: DeedSyncClient {
        get { self[DeedSyncClient.self] }
        set { self[DeedSyncClient.self] = newValue }
    }
}
