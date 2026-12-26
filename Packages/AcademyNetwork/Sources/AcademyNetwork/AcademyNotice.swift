import Combine
import Foundation
import NetworkKit

public extension NoticeSource {
    static let checkIn = NoticeSource(rawValue: "checkIn", label: "打卡圈")
    static let shanben = NoticeSource(rawValue: "shanben", label: "善本圈")
}

public enum AcademyNotice {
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

    static func markTarget(source: NoticeSource, ids: [String]?, user: String, token: String) throws -> AcademyAPI {
        if let ids, ids.isEmpty || ids.contains("") { throw NetworkError.apiError("通知编号无效") }
        switch source {
        case .checkIn:
            return .readCheckInNotifications(user: user, ids: ids)
        case .shanben:
            let params: [String: Any] = ids.map { ["ids": $0] } ?? ["all": true]
            return .shanbenNotice(path: "put/shanben/notifications", parameters: params, token: token)
        default:
            throw NetworkError.apiError("未知通知来源")
        }
    }

    public static func destinationURL(_ destination: NoticeDestination) -> URL? {
        var query = URLComponents()
        var items: [URLQueryItem] = []
        let path: String
        let base: URL
        if let deedID = destination.deedID, !deedID.isEmpty {
            base = AcademyWebPage.shanben
            path = "/shanben/circle"
            items.append(.init(name: "deedId", value: deedID))
        } else if let reportID = destination.reportID, !reportID.isEmpty,
                  let date = destination.date, !date.isEmpty {
            base = AcademyWebPage.tenYears
            path = "/checkinCircle"
            items.append(.init(name: "date", value: date))
            items.append(.init(name: "reportId", value: reportID))
        } else { return nil }
        if let commentID = destination.commentID, !commentID.isEmpty {
            items.append(.init(name: "commentId", value: commentID))
        }
        query.queryItems = items
        var url = URLComponents(url: base, resolvingAgainstBaseURL: false)
        let encoded = query.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B") ?? ""
        url?.percentEncodedFragment = path + "?" + encoded
        return url?.url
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

public extension NoticeClient {
    /// 内部包：系统通知 + 打卡圈 / 善本圈互动。
    static let academyLive = NoticeClient(
        page: { account, source, page in
            let (user, token) = try account.credentials()
            if source == .system {
                let items = try await LibraryAPI.notifications(page: page, token: token)
                return NoticePage(items: items, unread: items.filter { !$0.isRead }.count, hasMore: items.count == 200)
            }
            let target: AcademyAPI
            switch source {
            case .checkIn:
                target = .checkInNotifications(user: user, page: page, size: 50)
            case .shanben:
                target = .shanbenNotice(path: "get/shanben/notifications",
                                        parameters: ["page_index": page, "page_size": 50], token: token)
            default:
                throw NetworkError.apiError("未知通知来源")
            }
            let data = try await AcademyJSON.request(target)
            return try AcademyNotice.decode(data, source: source, page: page)
        },
        read: { account, source, ids in
            let (user, token) = try account.credentials()
            if source == .system {
                guard let ids else { throw NetworkError.apiError("缺少系统通知编号") }
                let data = try await NetworkManager<HTZAPI>().requestData(.markNotificationsRead(ids: ids, token: token)).eraseToAnyPublisher().async()
                let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                let ok = json?["code"] as? String == "0" || json?["code"] as? Int == 0
                guard ok else { throw NetworkError.apiError("标记已读失败") }
                return
            }
            let target = try AcademyNotice.markTarget(source: source, ids: ids, user: user, token: token)
            let data = try await AcademyJSON.request(target)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let ok: Bool
            switch source {
            case .checkIn: ok = json?["success"] as? Bool == true
            case .shanben: ok = json?["code"] as? Int == 200
            default: ok = false
            }
            guard ok else { throw NetworkError.apiError("标记已读失败") }
        }
    )
}
