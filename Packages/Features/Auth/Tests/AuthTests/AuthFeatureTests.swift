import XCTest
import Combine
import ComposableArchitecture
import NetworkKit
@testable import AuthFeature

private struct MockAuthClient: AuthClientProtocol {
    let loginResult: Swift.Result<APIResponse<LoginModel>, NetworkError>
    let syncResult: Swift.Result<APIResponse<String>, NetworkError>
    
    func login(code: String) -> AnyPublisher<APIResponse<LoginModel>, NetworkError> {
        return Just(try! loginResult.get())
            .setFailureType(to: NetworkError.self)
            .eraseToAnyPublisher()
    }
    
    func loginWithApple(identityToken: String, authorizationCode: String?, fullName: String?) -> AnyPublisher<APIResponse<LoginModel>, NetworkError> {
        return Just(try! loginResult.get())
            .setFailureType(to: NetworkError.self)
            .eraseToAnyPublisher()
    }

    func syncUserInfo(loginModel: LoginModel) -> AnyPublisher<APIResponse<String>, NetworkError> {
        return Just(try! syncResult.get())
            .setFailureType(to: NetworkError.self)
            .eraseToAnyPublisher()
    }

    func cancelDeleteAccount(token: String) async throws {}
}

@MainActor
final class AuthFeatureTests: XCTestCase {
    
    func testWeChatLoginFlowSuccess() async {
        let mockWeChatClient = WeChatClient(
            isInstalled: { true },
            sendAuthRequest: { true }
        )
        
        let mockLoginModel = LoginModel(
            token: "test_token_999",
            name: "Test User",
            id: "user_123",
            unionId: "union_555",
            mobile: nil,
            gender: nil,
            createdAt: "1600000000",
            avatar: nil,
            birthdayYear: nil,
            wxLoginResp: WeChatLoginResponse(
                country: "CN",
                unionid: "union_555",
                city: "Shanghai",
                privilege: [],
                sex: 1,
                province: "Shanghai",
                nickname: "Test User",
                openid: "open_888",
                headimgurl: nil
            )
        )
        
        let mockAuthClient = MockAuthClient(
            loginResult: .success(APIResponse(code: 200, data: mockLoginModel, msg: "success")),
            syncResult: .success(APIResponse(code: 200, data: "success", msg: "success"))
        )
        
        let store = TestStore(initialState: AuthFeature.State()) {
            AuthFeature()
        } withDependencies: {
            $0.weChatClient = mockWeChatClient
            $0.authClient = mockAuthClient
        }
        
        AuthManager.shared.logout()
        
        // 1. WeChat login button tapped
        await store.send(.wechatLoginTapped) {
            $0.isLoading = true
            $0.errorMessage = nil
        }
        
        // 2. Receive auth code from WeChat callback
        await store.send(.receiveAuthCode("wechat_code_abc"))
        
        // 3. 未绑手机：先落 token / unionid，再弹出绑定页（微信强制，不可跳过）
        await store.receive(.tokenResponse(.success(mockLoginModel))) {
            $0.isLoading = false
            $0.bindMobile = BindMobileAfterLoginFeature.State(
                loginModel: mockLoginModel,
                allowSkip: false
            )
        }
        
        XCTAssertNil(AuthManager.shared.unionid)
        XCTAssertNil(AuthManager.shared.token)
        XCTAssertFalse(AuthFeature.State().isLoggedIn)
        // wechatLoginTapped 还在等通知；测试是直接 send receiveAuthCode，跳过未完成的监听。
        await store.skipInFlightEffects()
    }

    func testAppleLoginPresentsBindMobileAfterDelay() async {
        let loginModel = LoginModel(
            token: "apple_token", name: "张三", id: "u_apple", unionId: "apple:001",
            mobile: nil, gender: nil, createdAt: nil, avatar: nil, birthdayYear: nil, wxLoginResp: nil
        )
        let store = TestStore(initialState: AuthFeature.State()) {
            AuthFeature()
        } withDependencies: {
            $0.appleSignIn = AppleSignInClient(signIn: {
                AppleSignInResult(identityToken: "jwt", authorizationCode: "code", fullName: "张三", userID: "001")
            })
            $0.authClient = MockAuthClient(
                loginResult: .success(APIResponse(code: 200, data: loginModel, msg: "success")),
                syncResult: .success(APIResponse(code: 200, data: "success", msg: "success"))
            )
        }

        AuthManager.shared.logout()

        await store.send(.appleLoginTapped) {
            $0.isLoading = true
            $0.errorMessage = nil
            $0.loginOrigin = .apple
        }
        await store.receive(.tokenResponse(.success(loginModel))) {
            $0.isLoading = false
        }
        await store.receive(.presentBindMobile(loginModel)) {
            $0.bindMobile = BindMobileAfterLoginFeature.State(
                loginModel: loginModel,
                allowSkip: true
            )
        }
        XCTAssertEqual(AuthManager.shared.unionid, "apple:001")
    }
    
    func testWeChatNotInstalled() async {
        let mockWeChatClient = WeChatClient(
            isInstalled: { false },
            sendAuthRequest: { false }
        )
        
        let store = TestStore(initialState: AuthFeature.State()) {
            AuthFeature()
        } withDependencies: {
            $0.weChatClient = mockWeChatClient
        }
        
        await store.send(.wechatLoginTapped) {
            $0.isLoading = false
            $0.errorMessage = "您的设备未安装微信"
        }
    }
    
    func testAppleLoginCancelledIsSilent() async {
        let store = TestStore(initialState: AuthFeature.State()) {
            AuthFeature()
        } withDependencies: {
            $0.appleSignIn = AppleSignInClient(signIn: { throw AppleSignInError.cancelled })
        }

        await store.send(.appleLoginTapped) {
            $0.isLoading = true
            $0.loginOrigin = .apple
        }
        await store.receive(.appleLoginCancelled) {
            $0.isLoading = false
            $0.errorMessage = nil
        }
    }

    func testAppleLoginRejectedByServerShowsMessage() async {
        let store = TestStore(initialState: AuthFeature.State()) {
            AuthFeature()
        } withDependencies: {
            $0.appleSignIn = AppleSignInClient(signIn: {
                AppleSignInResult(identityToken: "bad", authorizationCode: nil, fullName: nil, userID: "001")
            })
            $0.authClient = MockAuthClient(
                loginResult: .success(APIResponse(code: 401, data: nil, msg: "token invalid")),
                syncResult: .success(APIResponse(code: 200, data: "success", msg: "success"))
            )
        }

        await store.send(.appleLoginTapped) {
            $0.isLoading = true
            $0.loginOrigin = .apple
        }
        await store.receive(.appleLoginFailed("token invalid")) {
            $0.isLoading = false
            $0.errorMessage = "通过 Apple 登录失败：token invalid"
        }
    }

    func testLogoutFlow() async throws {
        AuthManager.shared.logout()
        AuthManager.shared.token = "dummy"
        AuthManager.shared.unionid = "u_logout"
        guard AuthManager.shared.isLoggedIn else {
            throw XCTSkip("Keychain unavailable in test host")
        }

        let store = TestStore(initialState: AuthFeature.State()) {
            AuthFeature()
        }
        store.dependencies.authClient = MockAuthClientEmpty()
        XCTAssertTrue(store.state.isLoggedIn)

        await store.send(.logout) {
            $0.isLoggedIn = false
            $0.isLoading = false
            $0.errorMessage = nil
        }

        XCTAssertNil(AuthManager.shared.token)
        XCTAssertNil(AuthManager.shared.unionid)
    }
}

private struct MockAuthClientEmpty: AuthClientProtocol {
    func login(code: String) -> AnyPublisher<APIResponse<LoginModel>, NetworkError> {
        Empty().eraseToAnyPublisher()
    }
    func loginWithApple(identityToken: String, authorizationCode: String?, fullName: String?) -> AnyPublisher<APIResponse<LoginModel>, NetworkError> {
        Empty().eraseToAnyPublisher()
    }
    func syncUserInfo(loginModel: LoginModel) -> AnyPublisher<APIResponse<String>, NetworkError> {
        Empty().eraseToAnyPublisher()
    }
    func cancelDeleteAccount(token: String) async throws {}
}
