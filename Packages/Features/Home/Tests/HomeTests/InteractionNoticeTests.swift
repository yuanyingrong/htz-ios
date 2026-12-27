import XCTest
@testable import Home
@testable import NetworkKit

final class InteractionNoticeTests: XCTestCase {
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

    func testNoticeAccountEquality() {
        let account = NoticeAccount(user: "甲", token: "t")
        XCTAssertNotEqual(account, NoticeAccount(user: "乙", token: "t"))
        XCTAssertNotEqual(account, NoticeAccount(user: "甲", token: "t2"))
    }
}
