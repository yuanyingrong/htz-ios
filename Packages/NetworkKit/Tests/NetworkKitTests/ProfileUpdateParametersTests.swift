import XCTest
@testable import NetworkKit

final class ProfileUpdateParametersTests: XCTestCase {
    func testKeepsServerFieldsAndOverlaysEdits() {
        let record: [String: Any] = [
            "unionid": "u", "nickname": "旧名", "openid": "o", "sex": "1",
            "headimgurl": "https://cdn.example/a.png", "country": "中国", "province": "浙江",
            "city": "杭州", "language": "zh_CN", "group_id": 2, "telephone": "13800000000",
            "pwd": "secret", "sign": "旧签名", "note": "memo", "create_time": "2026-01-01"
        ]
        var profile = UserProfile(
            nickname: "新名",
            avatar: "https://cdn.example/a.png",
            signature: "新签名",
            mobile: "13800000000",
            unionid: "u",
            sex: 2,
            province: "北京",
            city: "北京"
        )
        let result = LibraryAPI.profileUpdateParameters(record, unionid: "u", profile: profile)
        XCTAssertEqual(result["nickname"], "新名")
        XCTAssertEqual(result["sign"], "新签名")
        XCTAssertEqual(result["sex"], "2")
        XCTAssertEqual(result["province"], "北京")
        XCTAssertEqual(result["city"], "北京")
        XCTAssertEqual(result["openid"], "o")
        XCTAssertEqual(result["country"], "中国")
        XCTAssertEqual(result["language"], "zh_CN")
        XCTAssertEqual(result["group_id"], "2")
        XCTAssertEqual(result["telephone"], "13800000000")
        XCTAssertEqual(result["pwd"], "secret")
        XCTAssertEqual(result["note"], "memo")
        XCTAssertNil(result["create_time"])
        XCTAssertNil(result["mobile"])

        profile.mobile = ""
        XCTAssertEqual(LibraryAPI.profileUpdateParameters(record, unionid: "u", profile: profile)["telephone"], "")
    }

    func testMissingRecordStillFillsRequiredKeys() {
        let profile = UserProfile(nickname: "同学", unionid: "u")
        let result = LibraryAPI.profileUpdateParameters([:], unionid: "u", profile: profile)
        let required = ["unionid", "nickname", "openid", "sex", "headimgurl", "country", "province",
                        "city", "language", "group_id", "telephone", "pwd", "sign", "note"]
        XCTAssertEqual(Set(result.keys), Set(required))
        XCTAssertEqual(result["unionid"], "u")
        XCTAssertEqual(result["nickname"], "同学")
        XCTAssertEqual(result["openid"], "")
        XCTAssertEqual(result["pwd"], "")
    }
}
