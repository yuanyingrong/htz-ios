import Combine
import ComposableArchitecture
import CryptoKit
import Foundation

/// 通知来源。共用包只带系统通知；其它来源由 App 启动时登记。
public struct NoticeSource: Hashable, Sendable {
    public var rawValue: String
    public var label: String

    public init(rawValue: String, label: String) {
        self.rawValue = rawValue
        self.label = label
    }

    public static let system = NoticeSource(rawValue: "system", label: "系统通知")
}

public enum NoticeCatalog {
    nonisolated(unsafe) public static var sources: [NoticeSource] = [.system]
    nonisolated(unsafe) public static var interactionSources: [NoticeSource] = []
}

public enum NoticeRouting {
    nonisolated(unsafe) public static var url: @Sendable (NoticeDestination) -> URL? = { _ in nil }
}

/// 通知不接受任意外部 URL。路由及站点由 App 决定，服务端只提供定位所需的 ID。
public struct NoticeDestination: Codable, Equatable, Sendable {
    public let deedID: String?
    public let reportID: String?
    public let date: String?
    public let commentID: String?

    public init(deedID: String?, reportID: String?, date: String?, commentID: String?) {
        self.deedID = deedID
        self.reportID = reportID
        self.date = date
        self.commentID = commentID
    }

    public var url: URL? { NoticeRouting.url(self) }
}

public struct NoticePage: Equatable, Sendable {
    public var items: [NoticeItem]
    public var unread: Int
    public var hasMore: Bool

    public init(items: [NoticeItem], unread: Int, hasMore: Bool = false) {
        self.items = items
        self.unread = unread
        self.hasMore = hasMore
    }
}

public struct NoticeAccount: Equatable, Sendable {
    public let key: String
    private let session: Data

    init(user: String, token: String) {
        key = SHA256.hash(data: Data(user.utf8)).map { String(format: "%02x", $0) }.joined()
        session = Data(SHA256.hash(data: Data(token.utf8)))
    }

    public static var current: Self? {
        guard let token = AuthManager.shared.token, !token.isEmpty,
              let user = AuthManager.shared.unionid, !user.isEmpty else { return nil }
        return Self(user: user, token: token)
    }

    public func credentials() throws -> (user: String, token: String) {
        guard let token = AuthManager.shared.token, let user = AuthManager.shared.unionid,
              self == Self(user: user, token: token) else { throw NetworkError.unauthorized }
        return (user, token)
    }
}

public struct NoticeClient: Sendable {
    public var page: @Sendable (NoticeAccount, NoticeSource, Int) async throws -> NoticePage
    /// 互动的 nil 表示全部，空数组永远不发给会把它当成「全部」的接口。
    public var read: @Sendable (NoticeAccount, NoticeSource, [String]?) async throws -> Void

    public init(
        page: @escaping @Sendable (NoticeAccount, NoticeSource, Int) async throws -> NoticePage,
        read: @escaping @Sendable (NoticeAccount, NoticeSource, [String]?) async throws -> Void
    ) {
        self.page = page
        self.read = read
    }
}

extension NoticeClient: DependencyKey {
    public static let liveValue = Self(
        page: { account, source, page in
            let (_, token) = try account.credentials()
            guard source == .system else { throw NetworkError.apiError("未知通知来源") }
            let items = try await LibraryAPI.notifications(page: page, token: token)
            return NoticePage(items: items, unread: items.filter { !$0.isRead }.count, hasMore: items.count == 200)
        },
        read: { account, source, ids in
            let (_, token) = try account.credentials()
            guard source == .system else { throw NetworkError.apiError("未知通知来源") }
            guard let ids else { throw NetworkError.apiError("缺少系统通知编号") }
            if ids.isEmpty || ids.contains("") { throw NetworkError.apiError("通知编号无效") }
            let data = try await NetworkManager<HTZAPI>().requestData(.markNotificationsRead(ids: ids, token: token)).eraseToAnyPublisher().async()
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let ok = json?["code"] as? String == "0" || json?["code"] as? Int == 0
            guard ok else { throw NetworkError.apiError("标记已读失败") }
        }
    )
}

public extension DependencyValues {
    var noticeClient: NoticeClient {
        get { self[NoticeClient.self] }
        set { self[NoticeClient.self] = newValue }
    }
}

/// 登录成功后的附加动作。上架包保持空实现；内部包装上书院补档。
public enum AcademyHooks {
    nonisolated(unsafe) public static var afterLogin: @Sendable (_ unionid: String, _ nickname: String) async -> Void = { _, _ in }
}
