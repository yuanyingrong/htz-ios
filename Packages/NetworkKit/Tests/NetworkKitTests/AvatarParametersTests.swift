import XCTest
@testable import NetworkKit

final class AvatarParametersTests: XCTestCase {
    func testOnlyAvatarChanges() throws {
        var record: [String: Any] = ["unionid": "u", "nickname": "n", "openid": "o", "sex": 1,
            "headimgurl": "old", "country": "", "province": "", "city": "", "language": "",
            "group_id": 2, "telephone": "123", "pwd": "p", "sign": "s", "note": "memo"]
        let result = try LibraryAPI.avatarParameters(record, unionid: "u", url: "new")
        record["headimgurl"] = "new"
        XCTAssertEqual(result, record.mapValues { String(describing: $0) })
        XCTAssertThrowsError(try LibraryAPI.avatarParameters(record, unionid: "other", url: "new"))
        record["telephone"] = nil
        XCTAssertThrowsError(try LibraryAPI.avatarParameters(record, unionid: "u", url: "new"))
    }
}
