import XCTest
import Moya
@testable import NetworkKit

final class DeviceSessionTests: XCTestCase {
    private let account = "fixture-session"
    private let current = #"{"id":"self","device_id":"hardware","platform":"ios","is_current":true}"#
    private let other = #"{"id":"other","device_id":"not-the-id","device_name":"客厅平板","app_version":"2.1","last_active_at":1700003600,"is_current":false}"#

    private func list(_ rows: [String], total: Int? = nil) throws -> DeviceSessionList {
        let text = #"{"code":200,"data":{"total":\#(total ?? rows.count),"list":[\#(rows.joined(separator: ","))]}}"#
        return try DeviceSessionList(data: Data(text.utf8), token: account)
    }

    func testLoginDevicesAndOptionalLegacyFields() throws {
        let result = try list([other, current])
        XCTAssertEqual(result.current?.id, "self")
        XCTAssertNil(result.current?.deviceName)
        XCTAssertEqual(result.others.first?.deviceName, "客厅平板")
        XCTAssertEqual(result.others.first?.appVersion, "2.1")
        XCTAssertEqual(result.others.first?.lastActiveAt, 1_700_003_600)
        XCTAssertFalse(try list([current]).allows(.others))
        XCTAssertFalse(try list([]).allows(.others))
    }

    func testInvalidResponsesCannotEnableDisconnection() {
        XCTAssertThrowsError(try list([current, current]))
        XCTAssertThrowsError(try list([other]))
        XCTAssertThrowsError(try list([current, other], total: 3))
        XCTAssertThrowsError(try list([current, #"{"id":"other"}"#]))
        XCTAssertThrowsError(try list([current, #"{"id":" ","is_current":false}"#]))
        XCTAssertThrowsError(try list([current, #"{"id":"second","is_current":true}"#]))
        XCTAssertThrowsError(try DeviceSessionList(data: Data(#"{"code":200,"data":{}}"#.utf8), token: account))
    }

    func testPOSTRoutesUseSessionIDAndPinnedCredential() throws {
        let result = try list([current, other])
        let load = HTZAPI.deviceSessions(token: account)
        let single = try result.endpoint(for: .one("other"), token: account)
        let all = try result.endpoint(for: .others, token: account)
        XCTAssertEqual(load.path, "get/user/sessions")
        XCTAssertEqual(single.path, "post/user/session/delete")
        XCTAssertEqual(all.path, "post/user/session/delete-others")
        let logout = HTZAPI.logoutCurrentDevice(token: account)
        XCTAssertEqual(logout.path, "post/logout")
        for route in [load, single, all, logout] {
            XCTAssertEqual(route.method, .post)
            XCTAssertEqual(route.baseURL, APIHost.main)
            XCTAssertEqual(route.headers?["token"], account)
        }
        guard case let .requestParameters(params, _) = single.task,
              case .requestPlain = all.task, case .requestPlain = load.task,
              case .requestPlain = logout.task else {
            return XCTFail("设备请求参数类型错误")
        }
        XCTAssertEqual(params as? [String: String], ["session_id": "other"])
    }

    func testProtectsCurrentUnknownAndReplacedLogin() throws {
        let result = try list([current, other])
        XCTAssertThrowsError(try result.endpoint(for: .one("self"), token: account))
        XCTAssertThrowsError(try result.endpoint(for: .one("not-the-id"), token: account))
        XCTAssertThrowsError(try result.endpoint(for: .one("other"), token: "another"))
        XCTAssertThrowsError(try result.endpoint(for: .others, token: "another"))
        XCTAssertThrowsError(try result.endpoint(for: .others, token: ""))
    }

    func testResultRequiresBusinessSuccessAndRealCount() throws {
        let one = DeviceDisconnect.one("other")
        let all = DeviceDisconnect.others
        XCTAssertEqual(try one.deletedCount(from: Data(#"{"code":200,"data":{"msg":"success"}}"#.utf8)), 1)
        XCTAssertEqual(try all.deletedCount(from: Data(#"{"code":200,"data":{"deleted_count":0}}"#.utf8)), 0)
        XCTAssertEqual(try all.deletedCount(from: Data(#"{"code":200,"data":{"deleted_count":3}}"#.utf8)), 3)
        XCTAssertThrowsError(try all.deletedCount(from: Data(#"{"code":200,"data":{}}"#.utf8)))
        XCTAssertThrowsError(try one.deletedCount(from: Data(#"{"code":90001,"data":{"msg":"success"}}"#.utf8)))
    }
}
