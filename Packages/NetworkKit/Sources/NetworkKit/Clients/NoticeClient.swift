import ComposableArchitecture
import CryptoKit
import Foundation

public enum NoticeSource: String, CaseIterable, Sendable {
    case system, checkIn, shanben

    public var label: String {
        switch self {
        case .system: return "系统通知"
        case .checkIn: return "打卡圈"
        case .shanben: return "善本圈"
        }
    }
}

/// 通知不接受任意外部 URL。路由及站点由 App 决定，服务端只提供定位所需的 ID。
public struct NoticeDestination: Codable, Equatable, Sendable {
    public let deedID: String?
    public let reportID: String?
    public let date: String?
    public let commentID: String?

    public var url: URL? {
        var query = URLComponents()
        var items: [URLQueryItem] = []
        let path: String
        let base: URL
        if let deedID, !deedID.isEmpty {
            base = WebPage.shanben
            path = "/shanben/circle"
            items.append(.init(name: "deedId", value: deedID))
        } else if let reportID, !reportID.isEmpty, let date, !date.isEmpty {
            base = WebPage.tenYears
            path = "/checkinCircle"
            items.append(.init(name: "date", value: date))
            items.append(.init(name: "reportId", value: reportID))
        } else { return nil }
        if let commentID, !commentID.isEmpty { items.append(.init(name: "commentId", value: commentID)) }
        query.queryItems = items
        var url = URLComponents(url: base, resolvingAgainstBaseURL: false)
        let encoded = query.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B") ?? ""
        url?.percentEncodedFragment = path + "?" + encoded
        return url?.url
    }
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

    fileprivate func credentials() throws -> (user: String, token: String) {
        guard let token = AuthManager.shared.token, let user = AuthManager.shared.unionid,
              self == Self(user: user, token: token) else { throw NetworkError.unauthorized }
        return (user, token)
    }
}

private struct InteractionList: Decodable {
    let total: Int
    let unreadCount: Int
    let list: [Row]

    struct Row: Decodable {
        let id, type: String
        let actorNickname, reportId, reportDate, commentId, deedId, content: String?
        let createMillis, createdAt: Int64?
        let read: Bool

        func item(_ source: NoticeSource) -> NoticeItem {
            let name = actorNickname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let actor = name.isEmpty ? "一位同学" : name
            let object = source == .checkIn ? "打卡" : "善本"
            let action: String
            switch type {
            case "like": action = "赞了你的" + object
            case "comment": action = "评论了你的" + object
            case "reply": action = "回复了你的评论"
            case "follow_comment": action = "也评论了这条" + object
            default: action = "有新互动"
            }
            let text = content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var item = NoticeItem(id: id, title: source.label + " · " + actor + action,
                                  message: text.isEmpty ? "查看这条" + object : text,
                                  createdAt: String(createMillis ?? createdAt ?? 0), isRead: read)
            item.source = source
            item.destination = NoticeDestination(deedID: source == .shanben ? deedId : nil,
                reportID: source == .checkIn ? reportId : nil, date: reportDate, commentID: commentId)
            return item
        }
    }
}

public struct NoticeClient: Sendable {
    public var page: @Sendable (NoticeAccount, NoticeSource, Int) async throws -> NoticePage
    /// 互动的 nil 表示全部，空数组永远不发给会把它当成「全部」的打卡接口。
    public var read: @Sendable (NoticeAccount, NoticeSource, [String]?) async throws -> Void

    static func decode(_ data: Data, source: NoticeSource, page: Int) throws -> NoticePage {
        struct Envelope: Decodable { let code: Int; let data: InteractionList }
        let result: InteractionList
        if source == .shanben {
            let envelope = try JSONDecoder().decode(Envelope.self, from: data)
            guard envelope.code == 200 else { throw NetworkError.apiError("善本通知加载失败") }
            result = envelope.data
        } else {
            result = try JSONDecoder().decode(InteractionList.self, from: data)
        }
        return NoticePage(items: result.list.filter { !$0.id.isEmpty }.map { $0.item(source) },
                          unread: result.unreadCount, hasMore: (page + 1) * 50 < result.total)
    }

    static func markTarget(source: NoticeSource, ids: [String]?, user: String, token: String) throws -> HTZAPI {
        if let ids, ids.isEmpty || ids.contains("") { throw NetworkError.apiError("通知编号无效") }
        switch source {
        case .system:
            guard let ids else { throw NetworkError.apiError("缺少系统通知编号") }
            return .markNotificationsRead(ids: ids, token: token)
        case .checkIn:
            return .readCheckInNotifications(user: user, ids: ids)
        case .shanben:
            let params: [String: Any] = ids.map { ["ids": $0] } ?? ["all": true]
            return .shanbenNotice(path: "put/shanben/notifications", parameters: params, token: token)
        }
    }
}

extension NoticeClient: DependencyKey {
    public static let liveValue = Self(
        page: { account, source, page in
            let (user, token) = try account.credentials()
            let target: HTZAPI
            switch source {
            case .system:
                let items = try await LibraryAPI.notifications(page: page, token: token)
                return NoticePage(items: items, unread: items.filter { !$0.isRead }.count, hasMore: items.count == 200)
            case .checkIn:
                target = .checkInNotifications(user: user, page: page, size: 50)
            case .shanben:
                target = .shanbenNotice(path: "get/shanben/notifications",
                                        parameters: ["page_index": page, "page_size": 50], token: token)
            }
            let data = try await NetworkManager<HTZAPI>().requestData(target).async()
            return try decode(data, source: source, page: page)
        },
        read: { account, source, ids in
            let (user, token) = try account.credentials()
            let target = try markTarget(source: source, ids: ids, user: user, token: token)
            let data = try await NetworkManager<HTZAPI>().requestData(target).async()
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let ok: Bool
            switch source {
            case .checkIn: ok = json?["success"] as? Bool == true
            case .shanben: ok = json?["code"] as? Int == 200
            case .system: ok = json?["code"] as? String == "0" || json?["code"] as? Int == 0
            }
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
