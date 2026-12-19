import XCTest
import ComposableArchitecture
@testable import NetworkKit
@testable import Home

@MainActor
final class DeviceManagementFeatureTests: XCTestCase {
    private let current = #"{"id":"here","is_current":true,"device_name":"iPhone 17","platform":"ios","app_version":"2.1.0"}"#
    private let android = #"{"id":"phone","is_current":false,"platform":"android","last_active_at":1700003600,"app_version":"v1.1"}"#
    private let tablet = #"{"id":"tablet","is_current":false,"device_name":" 家中平板 ","platform":"harmonyos","app_version":"0"}"#

    private func devices(_ rows: [String]) throws -> DeviceSessionList {
        let json = #"{"code":200,"data":{"list":[\#(rows.joined(separator: ","))]}}"#
        return try DeviceSessionList(data: Data(json.utf8), token: "fixture")
    }

    func testShowsOnlyCurrentAndHandlesLegacyLabels() throws {
        let legacy = #"{"id":"legacy","is_current":false,"platform":"legacy","last_active_at":0}"#
        let list = try devices([android, tablet, current, legacy])
        XCTAssertEqual(list.current?.displayName, "iPhone 17")
        XCTAssertEqual(list.current?.subtitle, "iOS · v2.1.0")
        XCTAssertEqual(list.others.map(\.displayName), ["Android", "家中平板", "其他设备"])
        XCTAssertEqual(list.others.map(\.subtitle), ["v1.1", "鸿蒙", ""])
        XCTAssertNotNil(list.others[0].lastActiveText)
        XCTAssertNil(list.others[2].lastActiveText)
    }

    func testSingleLogoutReloadsServerListAndProtectsCurrent() async throws {
        let before = try devices([android, current, tablet])
        let after = try devices([current, tablet])
        var state = DeviceManagementFeature.State()
        state.list = before
        let store = TestStore(initialState: state) { DeviceManagementFeature() } withDependencies: {
            $0.library.disconnectDevice = { target, snapshot in
                XCTAssertEqual(snapshot, before)
                XCTAssertEqual(target, .one("phone"))
                return 1
            }
            $0.library.deviceSessions = { after }
        }
        await store.send(.disconnectConfirmed(.one("here")))
        await store.send(.disconnectConfirmed(.one("absent")))
        await store.send(.disconnectConfirmed(.one("phone"))) { $0.disconnecting = .one("phone") }
        await store.receive(.disconnected(1)) {
            $0.list = nil
            $0.disconnecting = nil
            $0.toast = "设备已下线"
        }
        await store.receive(.refresh) { $0.isLoading = true }
        await store.receive(.loaded(after)) {
            $0.list = after
            $0.isLoading = false
        }
    }

    func testBatchLogoutUsesReturnedCountAndCannotRepeatOnCurrentOnly() async throws {
        let before = try devices([current, android, tablet])
        let after = try devices([current])
        var state = DeviceManagementFeature.State()
        state.list = before
        let store = TestStore(initialState: state) { DeviceManagementFeature() } withDependencies: {
            $0.library.disconnectDevice = { target, _ in
                XCTAssertEqual(target, .others)
                return 1
            }
            $0.library.deviceSessions = { after }
        }
        await store.send(.disconnectConfirmed(.others)) { $0.disconnecting = .others }
        await store.receive(.disconnected(1)) {
            $0.list = nil
            $0.disconnecting = nil
            $0.toast = "已下线 1 台设备"
        }
        await store.receive(.refresh) { $0.isLoading = true }
        await store.receive(.loaded(after)) {
            $0.list = after
            $0.isLoading = false
        }
        await store.send(.disconnectConfirmed(.others))
        await store.send(.disappeared) { $0 = .init() }
    }

    func testBusyBlocksRepeatedMutationsAndRefresh() async throws {
        var state = DeviceManagementFeature.State()
        state.list = try devices([current, android])
        state.disconnecting = .others
        let store = TestStore(initialState: state) { DeviceManagementFeature() }
        await store.send(.disconnectConfirmed(.others))
        await store.send(.disconnectConfirmed(.one("phone")))
        await store.send(.refresh)
        await store.send(.disappeared) { $0 = .init() }
    }

    func testOnlyExplicitLogoutRevokesTheCurrentSession() async {
        let calls = LockIsolated(0)
        let store = TestStore(initialState: SettingsFeature.State()) { SettingsFeature() } withDependencies: {
            $0.library.logoutCurrentDevice = { calls.withValue { $0 += 1 } }
        }
        await store.send(.logoutConfirmed)
        await store.receive(.delegate(.logout))
        XCTAssertEqual(calls.value, 1)
        await store.send(.deleteAccountSucceeded)
        await store.receive(.delegate(.logout))
        XCTAssertEqual(calls.value, 1)
    }

    func testFailedDisconnectReloadsWithoutRetryingMutation() async throws {
        let before = try devices([current, android])
        let after = try devices([current])
        var state = DeviceManagementFeature.State()
        state.list = before
        let calls = LockIsolated(0)
        let store = TestStore(initialState: state) { DeviceManagementFeature() } withDependencies: {
            $0.library.disconnectDevice = { _, _ in
                calls.withValue { $0 += 1 }
                throw NetworkError.accessDenied
            }
            $0.library.deviceSessions = { after }
        }
        await store.send(.disconnectConfirmed(.one("phone"))) { $0.disconnecting = .one("phone") }
        let message = "设备登录状态已变化，正在刷新列表"
        await store.receive(.disconnectFailed(message)) {
            $0.list = nil
            $0.disconnecting = nil
            $0.toast = message
        }
        await store.receive(.refresh) { $0.isLoading = true }
        await store.receive(.loaded(after)) {
            $0.isLoading = false
            $0.list = after
        }
        XCTAssertEqual(calls.value, 1)
    }

    func testRefreshDropsStaleListAndRetryHandlesEmptyResponse() async throws {
        let empty = try devices([])
        var state = DeviceManagementFeature.State()
        state.list = try devices([current, android])
        let store = TestStore(initialState: state) { DeviceManagementFeature() } withDependencies: {
            $0.library.deviceSessions = { throw NetworkError.unauthorized }
        }
        await store.send(.refresh) { $0.isLoading = true }
        await store.receive(.loadFailed("登录状态已变更，请重新登录")) {
            $0.list = nil
            $0.isLoading = false
            $0.loadError = "登录状态已变更，请重新登录"
        }
        await store.send(.disconnectConfirmed(.others))
        store.dependencies.library.deviceSessions = { empty }
        await store.send(.refresh) {
            $0.isLoading = true
            $0.loadError = nil
        }
        await store.receive(.loaded(empty)) {
            $0.list = empty
            $0.isLoading = false
        }
    }
}
