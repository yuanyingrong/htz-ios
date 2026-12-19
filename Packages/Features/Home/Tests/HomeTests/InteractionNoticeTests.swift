import XCTest
@testable import Home
@testable import NetworkKit

final class InteractionNoticeTests: XCTestCase {
    func testCheckInReplyAndRouteEscaping() throws {
        let data = Data(#"{"total":51,"unreadCount":9,"list":[{"type":"reply","id":"1","actorNickname":"甲","reportId":"r&x=2","reportDate":"2026-12-18","commentId":"c+#1","content":"同学好","createMillis":1800000000000,"read":false}]}"#.utf8)
        let page = try NoticeClient.decode(data, source: .checkIn, page: 0)
        XCTAssertEqual(page.unread, 9)
        XCTAssertTrue(page.hasMore)
        let row = try XCTUnwrap(page.items.first)
        XCTAssertEqual(row.title, "打卡圈 · 甲回复了你的评论")
        XCTAssertEqual(row.message, "同学好")
        let url = try XCTUnwrap(row.destination?.url)
        XCTAssertTrue(url.absoluteString.hasSuffix("#/checkinCircle?date=2026-12-18&reportId=r%26x%3D2&commentId=c%2B%231"))
        XCTAssertEqual(url.host, WebPage.tenYears.host)
    }

    func testShanbenFollowAndUnreadIsolation() throws {
        let data = Data(#"{"code":200,"data":{"unreadCount":1,"total":1,"list":[{"id":"comment:1","type":"follow_comment","createdAt":1800000001,"deedId":"d1","commentId":"1","read":false}]}}"#.utf8)
        let page = try NoticeClient.decode(data, source: .shanben, page: 0)
        let item = try XCTUnwrap(page.items.first)
        XCTAssertTrue(item.title.contains("也评论了这条善本"))
        XCTAssertEqual(item.destination?.url?.fragment, "/shanben/circle?deedId=d1&commentId=1")
        var other = item
        other.source = .checkIn
        other.createdAt = "1800000000000"
        var inbox = NoticeInbox()
        inbox.apply(NoticeBatch(pages: [.shanben: page, .checkIn: NoticePage(items: [other], unread: 55, hasMore: true)]),
                    requests: NoticeInbox.first)
        XCTAssertEqual(inbox.items.map(\.source), [.shanben, .checkIn])
        XCTAssertEqual(inbox.next[.checkIn], 1)
        inbox.mark(.shanben, ids: [item.id])
        XCTAssertTrue(inbox.items[0].isRead)
        XCTAssertFalse(inbox.items[1].isRead)
        XCTAssertEqual(inbox.unread, 55)
        inbox.apply(NoticeBatch(pages: [.checkIn: NoticePage(items: [other, other], unread: 55)], failed: [.shanben]),
                    requests: [.checkIn: 1, .shanben: 0])
        XCTAssertEqual(inbox.retry[.shanben], 0)
        XCTAssertEqual(inbox.items.count, 2)
        inbox.mark(.checkIn, ids: nil)
        XCTAssertEqual(inbox.unread, 0)
    }

    func testAlertDeduplicationIncludesSameSecond() {
        var cursor = AlertCursor()
        func row(_ id: String, _ time: String, read: Bool = false) -> NoticeItem {
            NoticeItem(id: id, title: "", message: "", createdAt: time, isRead: read)
        }
        XCTAssertEqual(cursor.takeNew([row("a","10"),row("b","9")]).count, 2)
        XCTAssertTrue(cursor.takeNew([row("a","10"),row("b","9")]).isEmpty)
        XCTAssertEqual(cursor.takeNew([row("c","10"),row("d","11",read:true)]).map(\.id), ["c"])
        XCTAssertTrue(cursor.takeNew([row("a","10"),row("c","10")]).isEmpty)
    }

    func testMarkTargetsAndInvalidResponse() throws {
        let account = NoticeAccount(user: "甲", token: "t")
        XCTAssertNotEqual(account, NoticeAccount(user: "乙", token: "t"))
        XCTAssertNotEqual(account, NoticeAccount(user: "甲", token: "t2"))
        XCTAssertThrowsError(try NoticeClient.markTarget(source: .checkIn, ids: [], user: "a", token: "t"))
        let one = try NoticeClient.markTarget(source: .checkIn, ids: ["1"], user: "a", token: "t")
        XCTAssertEqual(one.baseURL, APIHost.checkIn)
        XCTAssertNil(one.headers?["token"])
        guard case let .readCheckInNotifications(user, ids) = one else { return XCTFail() }
        XCTAssertEqual(user, "a")
        XCTAssertEqual(ids, ["1"])
        let all = try NoticeClient.markTarget(source: .shanben, ids: nil, user: "a", token: "t")
        guard case let .shanbenNotice(path, params, _) = all else { return XCTFail() }
        XCTAssertEqual(path, "put/shanben/notifications")
        XCTAssertEqual(params["all"] as? Bool, true)
        XCTAssertNil(params["user_id"])
        XCTAssertEqual(all.headers?["token"], "t")
        XCTAssertThrowsError(try NoticeClient.decode(Data("{}".utf8), source: .checkIn, page: 0))
    }
}
