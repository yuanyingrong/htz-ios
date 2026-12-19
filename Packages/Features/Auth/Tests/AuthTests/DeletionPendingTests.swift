import XCTest
import Combine
import ComposableArchitecture
import NetworkKit
@testable import AuthFeature

/// 注销申请期（7 天）内的登录：先问学员是否撤销注销，撤销前不进入主界面。
private struct DeletionAuthClient: AuthClientProtocol {
    var cancelShouldFail = false

    func login(code: String) -> AnyPublisher<APIResponse<LoginModel>, NetworkError> {
        Empty().eraseToAnyPublisher()
    }

    func loginWithApple(identityToken: String, authorizationCode: String?, fullName: String?) -> AnyPublisher<APIResponse<LoginModel>, NetworkError> {
        Empty().eraseToAnyPublisher()
    }

    func syncUserInfo(loginModel: LoginModel) -> AnyPublisher<APIResponse<String>, NetworkError> {
        Just(APIResponse(code: 200, data: "", msg: nil))
            .setFailureType(to: NetworkError.self)
            .eraseToAnyPublisher()
    }

    func cancelDeleteAccount(token: String) async throws {
        if cancelShouldFail { throw NetworkError.apiError("server") }
    }
}

private let dueAt: Int64 = 1_900_000_000

private func pendingLoginModel() -> LoginModel {
    LoginModel(
        token: "pending_token", name: "张三", id: "u_pending", unionId: "apple:pending",
        mobile: nil, gender: nil, createdAt: nil, avatar: nil, birthdayYear: nil, wxLoginResp: nil,
        deletionDueAt: dueAt
    )
}

@MainActor
final class DeletionPendingTests: XCTestCase {

    override func setUp() async throws {
        AuthManager.shared.logout()
    }

    func testPendingDeletionStopsLoginBeforeSession() async {
        let model = pendingLoginModel()
        let store = TestStore(initialState: AuthFeature.State()) {
            AuthFeature()
        } withDependencies: {
            $0.authClient = DeletionAuthClient()
        }

        // 不进入 syncResponse，不设置 isLoggedIn：学员还没决定
        await store.send(.tokenResponse(.success(model))) {
            $0.pendingDeletion = PendingDeletion(dueAt: dueAt, continuation: .login(model))
        }
    }

    func testKeepPendingReturnsToLoginWithoutSession() async {
        let model = pendingLoginModel()
        var state = AuthFeature.State()
        state.pendingDeletion = PendingDeletion(dueAt: dueAt, continuation: .login(model))
        let store = TestStore(initialState: state) {
            AuthFeature()
        } withDependencies: {
            $0.authClient = DeletionAuthClient()
        }

        await store.send(.keepDeletionPending) {
            $0.pendingDeletion = nil
            $0.isLoading = false
            $0.errorMessage = nil
        }
        XCTAssertNil(AuthManager.shared.token)
    }

    func testCancelDeletionThenLoginContinues() async {
        let model = pendingLoginModel()
        var state = AuthFeature.State()
        state.loginOrigin = .wechat
        state.pendingDeletion = PendingDeletion(dueAt: dueAt, continuation: .login(model))
        let store = TestStore(initialState: state) {
            AuthFeature()
        } withDependencies: {
            $0.authClient = DeletionAuthClient()
        }

        await store.send(.cancelDeletionAndLogin) {
            $0.isLoading = true
            $0.errorMessage = nil
        }
        // 未绑手机：撤销注销后先弹强制绑定页，还不进主界面。
        await store.receive(.deletionCancelled) {
            $0.pendingDeletion = nil
            $0.isLoading = false
            $0.bindMobile = BindMobileAfterLoginFeature.State(
                loginModel: model,
                allowSkip: false
            )
        }
        XCTAssertEqual(store.state.bindMobile?.loginModel.unionId, "apple:pending")
        XCTAssertNil(AuthManager.shared.unionid)
        XCTAssertNil(AuthManager.shared.token)
        XCTAssertFalse(AuthFeature.State().isLoggedIn)
        XCTAssertFalse(store.state.isLoggedIn)
    }

    func testCancelDeletionFailureKeepsPendingCard() async {
        let model = pendingLoginModel()
        var state = AuthFeature.State()
        state.pendingDeletion = PendingDeletion(dueAt: dueAt, continuation: .login(model))
        let store = TestStore(initialState: state) {
            AuthFeature()
        } withDependencies: {
            $0.authClient = DeletionAuthClient(cancelShouldFail: true)
        }

        await store.send(.cancelDeletionAndLogin) {
            $0.isLoading = true
            $0.errorMessage = nil
        }
        await store.receive(.deletionCancelFailed("撤销注销失败，请稍后再试")) {
            $0.isLoading = false
            $0.errorMessage = "撤销注销失败，请稍后再试"
        }
        XCTAssertNotNil(store.state.pendingDeletion, "失败时卡片要保留，学员可以重试或暂不撤销")
        XCTAssertFalse(store.state.isLoggedIn)
    }

    func testPhoneLoginPendingDeletionAsksBeforeLoggingIn() async {
        let pending = PendingPhoneLogin(token: "phone_token", unionid: "union_phone", dueAt: dueAt, nickname: "李四", avatar: "")
        var state = AuthFeature.State()
        state.phoneLogin = PhoneLoginFeature.State()
        let store = TestStore(initialState: state) {
            AuthFeature()
        } withDependencies: {
            $0.authClient = DeletionAuthClient()
        }

        await store.send(.phoneLogin(.presented(.delegate(.pendingDeletion(pending))))) {
            $0.phoneLogin = nil
            $0.isLoading = false
            $0.pendingDeletion = PendingDeletion(dueAt: dueAt, continuation: .phone(pending))
        }
        XCTAssertFalse(store.state.isLoggedIn)
    }

    func testPhoneLoginCancelDeletionLogsIn() async {
        let pending = PendingPhoneLogin(token: "phone_token", unionid: "union_phone", dueAt: dueAt, nickname: "李四", avatar: "")
        var state = AuthFeature.State()
        state.pendingDeletion = PendingDeletion(dueAt: dueAt, continuation: .phone(pending))
        let store = TestStore(initialState: state) {
            AuthFeature()
        } withDependencies: {
            $0.authClient = DeletionAuthClient()
        }

        await store.send(.cancelDeletionAndLogin) {
            $0.isLoading = true
            $0.errorMessage = nil
        }
        await store.receive(.deletionCancelled) {
            $0.pendingDeletion = nil
            $0.isLoading = false
            $0.isLoggedIn = true
        }
    }
}
