import ComposableArchitecture
import Foundation
import NetworkKit
import QuickNotesCore

/// 把当日「养气功课」数据映射并提交到「十年持志」（8081 `/saveReportInfo`）。
/// 映射和网络都在 `QuickNotesCore.CheckInSync`（小组件扩展也用它），这里只留页面和测试用的入口。
public enum PracticeCheckInSync {
    public static var fallbackTitles: [String] { CheckInPayload.fallbackTitles }

    /// 生成 `POST /saveReportInfo` 表单字段。保留 `context.existing` 里当天已在十年持志填好的内容。
    public static func buildPayload(
        userId: String,
        day: PracticeDay,
        waitCount: Int,
        stage: WaitStage,
        deeds: DeedDayCounts? = nil,
        share: String? = nil,
        context: CheckInContext,
        now: Date = Date()
    ) -> [String: String] {
        CheckInPayload.build(
            userId: userId, day: day, waitCount: waitCount, stage: stage,
            deeds: deeds, share: share, context: context, now: now
        )
    }

    /// 早/午/晚 → 「789」；给页面预览和同步状态用。三餐都未记时显示「未记」。
    public static func debugDietDigits(_ day: PracticeDay) -> String {
        CheckInPayload.dietDigits(day) ?? "未记"
    }
}

/// 养气功课自动同步到「十年持志」的依赖客户端。
public struct PracticeCheckInClient: Sendable {
    public var isAutoSyncEnabled: @Sendable () -> Bool
    public var setAutoSyncEnabled: @Sendable (Bool) -> Void
    public var sync: @Sendable (_ day: PracticeDay, _ waitCount: Int, _ stage: WaitStage, _ now: Date) async throws -> Void

    public init(
        isAutoSyncEnabled: @escaping @Sendable () -> Bool,
        setAutoSyncEnabled: @escaping @Sendable (Bool) -> Void,
        sync: @escaping @Sendable (_ day: PracticeDay, _ waitCount: Int, _ stage: WaitStage, _ now: Date) async throws -> Void
    ) {
        self.isAutoSyncEnabled = isAutoSyncEnabled
        self.setAutoSyncEnabled = setAutoSyncEnabled
        self.sync = sync
    }
}

extension PracticeCheckInClient: DependencyKey {
    public static let liveValue = PracticeCheckInClient(
        isAutoSyncEnabled: {
            CheckInSync.isEnabled(account: AuthManager.shared.unionid)
        },
        setAutoSyncEnabled: { enabled in
            CheckInSync.setEnabled(enabled, account: AuthManager.shared.unionid)
        },
        sync: { day, waitCount, stage, now in
            guard let userId = AuthManager.shared.unionid, !userId.isEmpty else {
                throw CheckInSyncError.signedOut
            }
            // 页面内存态优先（刚点的早/午/晚）；磁盘仅在内存三餐都空时补洞。
            @Dependency(\.practiceStore) var practiceStore
            var fresh = day
            if [day.breakfast, day.lunch, day.dinner].allSatisfy({ $0 == .unset }),
               let stored = practiceStore.all().first(where: { $0.id == day.id }) {
                fresh = stored
            }
            QuickNotesShared.setCheckInBaseURL(APIHost.checkIn)
            let host = APIHost.checkIn
            let remote = CheckInRemote(baseURL: host)
            #if DEBUG
            print("[PracticeCheckInSync] checkIn host = \(host.absoluteString) account=\(userId)")
            #endif
            let deeds = await DeedCountsSource.counts(on: fresh.dayStart, account: userId)
            do {
                try await CheckInSync.sync(
                    day: fresh,
                    waitCount: waitCount,
                    stage: stage,
                    deeds: deeds,
                    share: WaitNotes.text(on: fresh.dayStart),
                    now: now,
                    account: userId,
                    remote: remote
                )
            } catch {
                #if DEBUG
                let detail = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                throw NSError(
                    domain: "PracticeCheckInSync",
                    code: (error as NSError).code,
                    userInfo: [NSLocalizedDescriptionKey: "\(detail) · \(host.host ?? host.absoluteString)"]
                )
                #else
                throw error
                #endif
            }
            // 这一趟已经把今天发出去了，别让稍后的「记录有变化」再重复发一遍。
            await CheckInSyncCenter.shared.settle(day: fresh.dayStart)
        }
    )

    public static let testValue = PracticeCheckInClient(
        isAutoSyncEnabled: { false },
        setAutoSyncEnabled: { _ in },
        sync: { _, _, _, _ in }
    )
}

extension DependencyValues {
    public var practiceCheckIn: PracticeCheckInClient {
        get { self[PracticeCheckInClient.self] }
        set { self[PracticeCheckInClient.self] = newValue }
    }
}

/// 合并同步的进度，养气功课页拿它更新那一行小字。
public enum CheckInSyncUIStatus: Equatable, Sendable {
    case syncing
    case succeeded
    case failed(String)
}

/// 宽两秒 +1 / 撤销、养气功课一有变化（善本在 H5，离开善本页时也会补一次），就在后台把今天同步到十年持志。
///
/// - 变化先记成「今天待发」（存在 App Group，小组件那边失败了也会留在这里），再等 1 秒合并多次连点后发；
/// - 同一时间只发一趟，发的时候又有变化会补一趟；
/// - 没网或服务器忙发不出去，待发记号留着，下次回到前台再补；
/// - 开关（系统设置里的「同步到十年持志」）关着、没登录时什么都不发；
/// - 进度用 `statusDidChange` 通知，页面不再自己发请求。
public actor CheckInSyncCenter {
    public static let shared = CheckInSyncCenter()
    public static let statusDidChange = Notification.Name("htz.checkInSync.status")

    private var pending: Task<Void, Never>?
    private var running = false
    private var again = false

    private init() {
        // 系统设置里把开关打开：马上把今天发一次。
        NotificationCenter.default.addObserver(forName: CheckInSync.enabledDidChange, object: nil, queue: nil) { _ in
            CheckInSyncCenter.shared.kick()
        }
    }

    /// 记录变了：记下来并稍后发。可以在任何线程调用，不等结果。
    public nonisolated func kick() {
        guard let account = AuthManager.shared.unionid, !account.isEmpty,
              CheckInSync.isEnabled(account: account) else { return }
        CheckInSync.markDirty(Date(), account: account)
        Task { await self.schedule(after: 1.0) }
    }

    /// 回到前台 / 刚登录：把之前没发成功的（包括小组件那边留下的）补上。
    public nonisolated func resume() {
        guard let account = AuthManager.shared.unionid, !account.isEmpty,
              CheckInSync.needsFlush(account: account) else { return }
        Task { await self.schedule(after: 0) }
    }

    /// 页面里已经直接发过今天了：撤掉排着的重复一趟和待发记号。
    public func settle(day: Date) {
        pending?.cancel()
        pending = nil
        if let account = AuthManager.shared.unionid {
            CheckInSync.markSettled(day, account: account)
        }
    }

    public nonisolated static func postStatus(_ status: CheckInSyncUIStatus) {
        var info: [AnyHashable: Any] = [:]
        switch status {
        case .syncing:
            info["kind"] = "syncing"
        case .succeeded:
            info["kind"] = "succeeded"
        case let .failed(message):
            info["kind"] = "failed"
            info["message"] = message
        }
        NotificationCenter.default.post(name: statusDidChange, object: nil, userInfo: info)
    }

    public nonisolated static func status(from note: Notification) -> CheckInSyncUIStatus? {
        switch note.userInfo?["kind"] as? String {
        case "syncing": return .syncing
        case "succeeded": return .succeeded
        case "failed":
            let message = (note.userInfo?["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let message, !message.isEmpty { return .failed(message) }
            return .failed("请稍后重试")
        default: return nil
        }
    }

    private func schedule(after delay: TimeInterval) {
        pending?.cancel()
        pending = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled else { return }
            await self?.run()
        }
    }

    private func run() async {
        if running {
            again = true
            return
        }
        running = true
        defer { running = false }
        Self.postStatus(.syncing)
        repeat {
            again = false
            guard let account = AuthManager.shared.unionid, !account.isEmpty else {
                Self.postStatus(.failed("请先登录"))
                return
            }
            QuickNotesShared.setAccount(account)
            QuickNotesShared.setCheckInBaseURL(APIHost.checkIn)
            refreshListening(account: account)
            do {
                try await CheckInSync.flush(
                    account: account,
                    remote: CheckInRemote(baseURL: APIHost.checkIn),
                    markToday: false
                )
            } catch {
                #if DEBUG
                print("[CheckInSyncCenter] sync failed: \(error)")
                #endif
                let message = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
                Self.postStatus(.failed(message.isEmpty ? "请稍后重试" : message))
                return // 待发记号还在，下次回到前台再补。
            }
        } while again
        Self.postStatus(.succeeded)
    }

    /// 今天收听了多久、听了哪些专辑，在发之前补进今天的养气功课，让「经典学习」跟着走。
    private func refreshListening(account: String) {
        @Dependency(\.listenTime) var listenTime
        let now = Date()
        let store = PracticeReader.sharedStore()
        let key = NoteCalendar.dayKey(now)
        let existing = store.all().first { $0.id == key }
        var day = existing ?? PracticeDay(dayStart: now)
        var changed = false
        if let minutes = listenTime.todayMinutes(), minutes > 0, Double(minutes) != day.classicStudyMinutes {
            day.classicStudyMinutes = Double(minutes)
            changed = true
        }
        let albums = listenTime.todayAlbumNames()
        if !albums.isEmpty, albums != day.classicStudyAlbumNames {
            day.classicStudyAlbumNames = albums
            changed = true
        }
        guard changed else { return }
        if existing != nil { store.replace(day) } else { store.add(day) }
        QuickNotesShared.reloadWidgets()
    }
}
