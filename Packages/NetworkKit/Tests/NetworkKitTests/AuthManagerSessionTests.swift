import XCTest
@testable import NetworkKit

final class AuthManagerSessionTests: XCTestCase {
    override func tearDown() {
        AuthManager.shared.logout()
        super.tearDown()
    }

    func testIsLoggedInRequiresUnionid() throws {
        AuthManager.shared.logout()
        AuthManager.shared.token = "tok"
        // 包测试宿主里 Keychain 经常写不进去（见 KeychainHelperTests）；写失败就跳过会话断言。
        guard AuthManager.shared.token == "tok" else {
            throw XCTSkip("Keychain unavailable in test host")
        }
        XCTAssertFalse(AuthManager.shared.isLoggedIn)

        AuthManager.shared.unionid = "apple:001"
        XCTAssertEqual(AuthManager.shared.unionid, "apple:001")
        XCTAssertTrue(AuthManager.shared.isLoggedIn)
    }

    func testSanitizeSessionClearsOrphanToken() throws {
        AuthManager.shared.logout()
        AuthManager.shared.token = "tok"
        guard AuthManager.shared.token == "tok" else {
            throw XCTSkip("Keychain unavailable in test host")
        }
        AuthManager.shared.sanitizeSession()
        XCTAssertNil(AuthManager.shared.token)
        XCTAssertFalse(AuthManager.shared.isLoggedIn)
    }

    func testResolveUnionidPrefersServerThenApple() {
        let withUnion = LoginModel(
            token: "t", name: nil, id: "1", unionId: "u1",
            mobile: nil, gender: nil, createdAt: nil, avatar: nil, birthdayYear: nil,
            wxLoginResp: nil
        )
        XCTAssertEqual(AuthManager.resolveUnionid(from: withUnion), "u1")

        let appleOnly = LoginModel(
            token: "t", name: nil, id: "1", unionId: nil,
            mobile: nil, gender: nil, createdAt: nil, avatar: nil, birthdayYear: nil,
            wxLoginResp: nil, appleUserId: "001"
        )
        XCTAssertEqual(AuthManager.resolveUnionid(from: appleOnly), "apple:001")

        let fromDevice = LoginModel(
            token: "t", name: nil, id: "1", unionId: nil,
            mobile: nil, gender: nil, createdAt: nil, avatar: nil, birthdayYear: nil,
            wxLoginResp: nil
        )
        XCTAssertEqual(AuthManager.resolveUnionid(from: fromDevice, appleUserId: "xyz"), "apple:xyz")
    }

    func testUnionidMirrorsToUserDefaultsWhenKeychainFails() {
        AuthManager.shared.logout()
        AuthManager.shared.unionid = "apple:mirror"
        XCTAssertEqual(UserDefaults.standard.string(forKey: "auth_unionid"), "apple:mirror")
        XCTAssertEqual(AuthManager.shared.unionid, "apple:mirror")
    }

    func testOnTokenRejectedClearsOnlyMatchingToken() throws {
        AuthManager.shared.logout()
        AuthManager.shared.token = "live-token"
        AuthManager.shared.unionid = "u1"
        guard AuthManager.shared.token == "live-token" else {
            throw XCTSkip("Keychain unavailable in test host")
        }

        AuthManager.shared.onTokenRejected("stale-token")
        XCTAssertEqual(AuthManager.shared.token, "live-token")
        XCTAssertTrue(AuthManager.shared.isLoggedIn)

        AuthManager.shared.onTokenRejected("live-token")
        XCTAssertNil(AuthManager.shared.token)
        XCTAssertFalse(AuthManager.shared.isLoggedIn)
    }
}
