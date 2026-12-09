import XCTest
import Moya
@testable import NetworkKit

final class WeChatProfileSyncTests: XCTestCase {
    func testAddUserInfoTargetsPersonalServerLikeAndroid() {
        let target = HTZAPI.addUserInfo(parameters: [:])
        XCTAssertEqual(target.baseURL, APIHost.personal)
        XCTAssertEqual(target.path, "userinfo/add")
        XCTAssertEqual(target.method, .post)
    }

    func testUserInfoParametersCarryNicknameAndAvatar() {
        let wx = WeChatLoginResponse(country: "CN", unionid: "u1", city: "SH", privilege: [], sex: 2, province: "SH", nickname: "小明", openid: "o1", headimgurl: "https://thirdwx.qlogo.cn/a/0")
        let params = LibraryAPI.userInfoParameters(wx)
        XCTAssertEqual(params["nickname"] as? String, "小明")
        XCTAssertEqual(params["headimgurl"] as? String, "https://thirdwx.qlogo.cn/a/0")
        XCTAssertEqual(params["unionid"] as? String, "u1")
        XCTAssertEqual(params["sex"] as? String, "2")
    }

    func testWeChatLoginDoesNotOverwriteAnExistingAvatar() {
        XCTAssertTrue(LibraryAPI.shouldWriteWeChatAvatar(serverAvatar: "", wechatAvatar: "https://thirdwx.qlogo.cn/a/1"))
        XCTAssertFalse(LibraryAPI.shouldWriteWeChatAvatar(serverAvatar: "https://thirdwx.qlogo.cn/a/0", wechatAvatar: "https://thirdwx.qlogo.cn/a/1"))
        XCTAssertFalse(LibraryAPI.shouldWriteWeChatAvatar(serverAvatar: "https://cdn.example/me.png", wechatAvatar: "https://thirdwx.qlogo.cn/a/1"))
        XCTAssertFalse(LibraryAPI.shouldWriteWeChatAvatar(serverAvatar: "", wechatAvatar: ""))
    }

    func testCheckInEnsureSkipsWhenTemplateAlreadySet() {
        let existing: [String: Any] = [
            "id": "u1",
            "unionid": "u1",
            "nickname": "三哥",
            "templateId": "9"
        ]
        XCTAssertNil(
            LibraryAPI.checkInEnsureParameters(
                unionid: "u1",
                nickname: "",
                existing: existing,
                cachedNickname: ""
            )
        )
    }

    func testCheckInEnsureUpgradesLegacyDefaultTemplateId() {
        let existing: [String: Any] = [
            "id": "u1",
            "unionid": "u1",
            "nickname": "三哥",
            "templateId": LibraryAPI.checkInLegacyDefaultTemplateId
        ]
        let params = LibraryAPI.checkInEnsureParameters(
            unionid: "u1",
            nickname: "",
            existing: existing,
            cachedNickname: ""
        )
        XCTAssertEqual(params?["templateId"], LibraryAPI.checkInDefaultTemplateId)
        XCTAssertEqual(params?["nickname"], "三哥")
    }

    func testCheckInEnsureKeepsExistingNicknameWhenBackfillingTemplate() {
        let existing: [String: Any] = [
            "id": "mongo-1",
            "unionid": "u1",
            "nickname": "三哥",
            "headimgurl": "https://cdn.example/a.png",
            "open": "1"
        ]
        let params = LibraryAPI.checkInEnsureParameters(
            unionid: "u1",
            nickname: "",
            existing: existing,
            cachedNickname: ""
        )
        XCTAssertEqual(params?["nickname"], "三哥")
        XCTAssertEqual(params?["name"], "三哥")
        XCTAssertEqual(params?["templateId"], LibraryAPI.checkInDefaultTemplateId)
        XCTAssertEqual(params?["id"], "mongo-1")
        XCTAssertEqual(params?["unionid"], "u1")
        XCTAssertEqual(params?["headimgurl"], "https://cdn.example/a.png")
        XCTAssertNotEqual(params?["nickname"], "黄庭禅用户")
    }

    func testCheckInEnsureNewUserPrefersHintThenCacheThenDefault() {
        XCTAssertEqual(
            LibraryAPI.checkInEnsureParameters(
                unionid: "u1",
                nickname: "甲",
                existing: nil,
                cachedNickname: "缓存名"
            )?["nickname"],
            "甲"
        )
        XCTAssertEqual(
            LibraryAPI.checkInEnsureParameters(
                unionid: "u1",
                nickname: "  ",
                existing: nil,
                cachedNickname: "缓存名"
            )?["nickname"],
            "缓存名"
        )
        XCTAssertEqual(
            LibraryAPI.checkInEnsureParameters(
                unionid: "u1",
                nickname: "",
                existing: nil,
                cachedNickname: ""
            )?["nickname"],
            "黄庭禅用户"
        )
    }

    func testPreferredCheckInNickname() {
        XCTAssertEqual(LibraryAPI.preferredCheckInNickname("甲", cached: "乙"), "甲")
        XCTAssertEqual(LibraryAPI.preferredCheckInNickname("", cached: "乙"), "乙")
        XCTAssertEqual(LibraryAPI.preferredCheckInNickname("  ", cached: ""), "黄庭禅用户")
    }
}
