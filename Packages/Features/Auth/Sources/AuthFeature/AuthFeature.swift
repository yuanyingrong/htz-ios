import Foundation
import ComposableArchitecture
import NetworkKit
import Combine

// MARK: - WeChat Client Interface
public struct WeChatClient: Sendable {
    public var isInstalled: @Sendable () -> Bool
    public var sendAuthRequest: @Sendable () async throws -> Bool
    
    public init(
        isInstalled: @escaping @Sendable () -> Bool,
        sendAuthRequest: @escaping @Sendable () async throws -> Bool
    ) {
        self.isInstalled = isInstalled
        self.sendAuthRequest = sendAuthRequest
    }
}

// Default to test/mock value so the SPM module compiles without referencing WXApi
extension WeChatClient: DependencyKey {
    public static let liveValue = Self(
        isInstalled: { false },
        sendAuthRequest: { false }
    )
    
    public static let testValue = Self(
        isInstalled: { true },
        sendAuthRequest: { true }
    )
}

extension DependencyValues {
    public var weChatClient: WeChatClient {
        get { self[WeChatClient.self] }
        set { self[WeChatClient.self] = newValue }
    }
}

// MARK: - Auth Client Dependency Registration
public struct AuthClientDependencyKey: DependencyKey {
    public static let liveValue: AuthClientProtocol = AuthClient()
    public static let testValue: AuthClientProtocol = AuthClient()
}

extension DependencyValues {
    public var authClient: AuthClientProtocol {
        get { self[AuthClientDependencyKey.self] }
        set { self[AuthClientDependencyKey.self] = newValue }
    }
}

/// 账号已申请注销（7 天等待期内）。学员选「撤销注销并登录」后，按 `continuation` 继续原来的登录收尾。
public struct PendingDeletion: Equatable {
    public enum Continuation: Equatable {
        /// 微信 / Apple 登录：继续走 `beginSession`（同步用户信息）。
        case login(LoginModel)
        /// 手机号登录：token 还没写入本机，撤销后再写入。
        case phone(PendingPhoneLogin)
    }

    public let dueAt: Int64
    public let continuation: Continuation

    var token: String {
        switch continuation {
        case let .login(model): return model.token ?? ""
        case let .phone(phone): return phone.token
        }
    }
}

// MARK: - Auth Feature Reducer
@Reducer
public struct AuthFeature {
    public enum LoginOrigin: Equatable {
        case wechat
        case apple
    }

    @ObservableState
    public struct State: Equatable {
        public var isLoading: Bool = false
        public var errorMessage: String?
        public var isLoggedIn: Bool = false
        public var loginOrigin: LoginOrigin = .wechat
        @Presents public var phoneLogin: PhoneLoginFeature.State?
        @Presents public var bindMobile: BindMobileAfterLoginFeature.State?
        public var pendingDeletion: PendingDeletion?
        
        public init() {
            AuthManager.shared.sanitizeSession()
            self.isLoggedIn = AuthManager.shared.isLoggedIn
        }
    }
    
    public enum Action: Equatable {
        case wechatLoginTapped
        case appleLoginTapped
        case appleLoginFailed(String)
        case appleLoginCancelled
        case phoneLoginTapped
        case phoneLogin(PresentationAction<PhoneLoginFeature.Action>)
        case bindMobile(PresentationAction<BindMobileAfterLoginFeature.Action>)
        case receiveAuthCode(String)
        case tokenResponse(Swift.Result<LoginModel, NetworkError>)
        case syncResponse(Swift.Result<Bool, NetworkError>)
        /// Apple 授权窗关掉后再弹绑定手机，避免系统 sheet 叠在一起弹不出来、界面一直转圈。
        case presentBindMobile(LoginModel)
        case logout
        case clearError
        case cancelDeletionAndLogin
        case keepDeletionPending
        case deletionCancelled
        case deletionCancelFailed(String)
        /// 启动时订阅主 API 的 token 失效通知，把界面退回登录页。
        case watchSession
        case sessionCleared
    }
    
    @Dependency(\.weChatClient) var weChatClient
    @Dependency(\.authClient) var authClient
    @Dependency(\.appleSignIn) var appleSignIn
    
    public init() {}
    
    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .wechatLoginTapped:
                state.loginOrigin = .wechat
                return handleWechatLoginTapped(state: &state)

            case .phoneLoginTapped:
                state.phoneLogin = PhoneLoginFeature.State()
                return .none

            case .phoneLogin(.presented(.delegate(.loggedIn))):
                state.phoneLogin = nil
                state.isLoggedIn = true
                return .none

            case let .phoneLogin(.presented(.delegate(.pendingDeletion(pending)))):
                state.phoneLogin = nil
                state.isLoading = false
                state.pendingDeletion = PendingDeletion(dueAt: pending.dueAt, continuation: .phone(pending))
                return .none

            case .phoneLogin:
                return .none

            case let .bindMobile(.presented(.delegate(.bound(unifiedModel)))):
                state.bindMobile = nil
                return beginSession(state: &state, loginModel: unifiedModel)

            case let .bindMobile(.presented(.delegate(.skipped(loginModel)))):
                guard state.bindMobile?.allowSkip == true else { return .none }
                state.bindMobile = nil
                return beginSession(state: &state, loginModel: loginModel)

            case .bindMobile(.presented(.delegate(.cancelled))):
                state.bindMobile = nil
                AuthManager.shared.logout()
                return .none

            case .bindMobile(.dismiss):
                // Apple 可跳过时下滑等同跳过；微信强制绑定，关掉就退回登录。
                if let pending = state.bindMobile {
                    state.bindMobile = nil
                    if pending.allowSkip {
                        return beginSession(state: &state, loginModel: pending.loginModel)
                    }
                    AuthManager.shared.logout()
                }
                return .none

            case .bindMobile:
                return .none

            case .appleLoginTapped:
                state.loginOrigin = .apple
                state.isLoading = true
                state.errorMessage = nil
                return handleAppleLogin()

            case let .appleLoginFailed(message):
                state.isLoading = false
                state.errorMessage = "通过 Apple 登录失败：\(message)"
                return .none

            case .appleLoginCancelled:
                state.isLoading = false
                return .none

            case let .receiveAuthCode(code):
                return handleReceiveAuthCode(state: &state, code: code)
                
            case let .tokenResponse(result):
                return handleTokenResponse(state: &state, result: result)
                
            case .syncResponse:
                return handleSyncResponse(state: &state)

            case let .presentBindMobile(loginModel):
                state.isLoading = false
                state.bindMobile = BindMobileAfterLoginFeature.State(
                    loginModel: loginModel,
                    allowSkip: state.loginOrigin == .apple
                )
                return .none
                
            case .logout:
                return handleLogout(state: &state)

            case .watchSession:
                return .run { send in
                    for await _ in NotificationCenter.default.notifications(named: .htzSessionCleared) {
                        await send(.sessionCleared)
                    }
                }
                .cancellable(id: AuthSessionWatchID.id, cancelInFlight: true)

            case .sessionCleared:
                state.isLoggedIn = false
                state.isLoading = false
                state.errorMessage = nil
                state.bindMobile = nil
                state.phoneLogin = nil
                return .none
                
            case .clearError:
                return handleClearError(state: &state)

            case .cancelDeletionAndLogin:
                return handleCancelDeletion(state: &state)

            case .deletionCancelled:
                guard let pending = state.pendingDeletion else { return .none }
                state.pendingDeletion = nil
                state.isLoading = false
                switch pending.continuation {
                case let .login(loginModel):
                    // 撤销注销后仍要走手机号绑定（微信强制、Apple 可跳过）。
                    return finishAuthLogin(state: &state, loginModel: loginModel)
                case let .phone(phone):
                    LibraryAPI.completePendingPhoneLogin(phone)
                    state.isLoggedIn = true
                    return .none
                }

            case let .deletionCancelFailed(message):
                state.isLoading = false
                state.errorMessage = message
                return .none

            case .keepDeletionPending:
                // 暂不撤销：回到登录页，账号仍会在期限到后删除。
                state.pendingDeletion = nil
                state.isLoading = false
                state.errorMessage = nil
                AuthManager.shared.logout()
                return .none
            }
        }
        .ifLet(\.$phoneLogin, action: \.phoneLogin) {
            PhoneLoginFeature()
        }
        .ifLet(\.$bindMobile, action: \.bindMobile) {
            BindMobileAfterLoginFeature()
        }
    }
    
    // MARK: - Reducer Helpers
    
    private func handleWechatLoginTapped(state: inout State) -> Effect<Action> {
        state.isLoading = true
        state.errorMessage = nil
        
        if weChatClient.isInstalled() {
            return .run { send in
                // Start listening for auth response notification
                let notifications = NotificationCenter.default.notifications(named: NSNotification.Name("WeChatAuthCodeNotification"))
                
                do {
                    let success = try await weChatClient.sendAuthRequest()
                    if !success {
                        await send(.tokenResponse(Swift.Result<LoginModel, NetworkError>.failure(.apiError("无法唤起微信"))))
                        return
                    }
                } catch {
                    await send(.tokenResponse(Swift.Result<LoginModel, NetworkError>.failure(.apiError(error.localizedDescription))))
                    return
                }
                
                for await notification in notifications {
                    if let code = notification.userInfo?["code"] as? String {
                        await send(.receiveAuthCode(code))
                        break
                    } else if let error = notification.userInfo?["error"] as? String {
                        await send(.tokenResponse(Swift.Result<LoginModel, NetworkError>.failure(.apiError(error))))
                        break
                    }
                }
            }
        } else {
            state.isLoading = false
            state.errorMessage = "您的设备未安装微信"
            return .none
        }
    }
    
    private func handleAppleLogin() -> Effect<Action> {
        .run { send in
            do {
                let apple = try await appleSignIn.signIn()
                let response = try await Self.withTimeout(seconds: 25) {
                    try await authClient.loginWithApple(
                        identityToken: apple.identityToken,
                        authorizationCode: apple.authorizationCode,
                        fullName: apple.fullName
                    )
                    .eraseToAnyPublisher()
                    .async()
                }

                guard response.code == 200, let loginModel = response.data else {
                    await send(.appleLoginFailed(response.msg ?? "服务暂不可用，请稍后再试"))
                    return
                }
                AuthManager.shared.appleUserId = apple.userID
                await send(.tokenResponse(Swift.Result<LoginModel, NetworkError>.success(loginModel)))
            } catch AppleSignInError.cancelled {
                await send(.appleLoginCancelled)
            } catch is TimeoutError {
                await send(.appleLoginFailed("登录超时，请检查网络后重试"))
            } catch {
                await send(.appleLoginFailed(error.localizedDescription))
            }
        }
    }

    private func handleReceiveAuthCode(state: inout State, code: String) -> Effect<Action> {
        state.isLoading = true
        state.errorMessage = nil
        
        return .run { send in
            do {
                let response = try await authClient.login(code: code)
                    .eraseToAnyPublisher()
                    .async()
                
                if response.code == 200, let loginModel = response.data {
                    await send(.tokenResponse(Swift.Result<LoginModel, NetworkError>.success(loginModel)))
                } else {
                    await send(.tokenResponse(Swift.Result<LoginModel, NetworkError>.failure(.apiError(response.msg ?? "登录失败"))))
                }
            } catch {
                await send(.tokenResponse(Swift.Result<LoginModel, NetworkError>.failure(error as? NetworkError ?? .unknown)))
            }
        }
    }
    
    private func handleCancelDeletion(state: inout State) -> Effect<Action> {
        guard let pending = state.pendingDeletion else { return .none }
        state.isLoading = true
        state.errorMessage = nil
        let token = pending.token
        return .run { send in
            do {
                // 撤销注销接口按 token 识别账号；这时 token 还没有正式写入本机。
                try await authClient.cancelDeleteAccount(token: token)
                await send(.deletionCancelled)
            } catch {
                AuthManager.shared.token = nil
                await send(.deletionCancelFailed("撤销注销失败，请稍后再试"))
            }
        }
    }

    private func handleTokenResponse(state: inout State, result: Swift.Result<LoginModel, NetworkError>) -> Effect<Action> {
        switch result {
        case let .success(loginModel):
            // 账号已申请注销：先问学员是否撤销，撤销前不写入 token，也不进入主界面。
            if let dueAt = loginModel.deletionDueAt, dueAt > 0 {
                state.isLoading = false
                state.errorMessage = nil
                state.pendingDeletion = PendingDeletion(dueAt: dueAt, continuation: .login(loginModel))
                return .none
            }
            return finishAuthLogin(state: &state, loginModel: loginModel)

        case let .failure(error):
            state.isLoading = false
            let prefix = state.loginOrigin == .apple ? "通过 Apple 登录失败" : "微信登录失败"
            state.errorMessage = "\(prefix): \(error.localizedDescription)"
            AuthManager.shared.logout()
            return .none
        }
    }

    /// 微信 / Apple 拿到 token 后的共用收尾：未绑手机则弹绑定页（微信不可跳过，Apple 可跳过）。
    private func finishAuthLogin(state: inout State, loginModel: LoginModel) -> Effect<Action> {
        if (loginModel.mobile ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let unionid = AuthManager.resolveUnionid(
                from: loginModel,
                appleUserId: AuthManager.shared.appleUserId
            ) else {
                state.isLoading = false
                state.errorMessage = "登录信息不完整，请重试"
                AuthManager.shared.logout()
                return .none
            }
            // 微信尚未完成强制绑定。仅绑定页持有临时凭证，重启不能恢复为正式会话。
            if state.loginOrigin == .apple {
                AuthManager.shared.token = loginModel.token
                AuthManager.shared.unionid = unionid
            }
            state.isLoading = false
            // Apple 授权窗刚关时立刻再 sheet，系统常会吞掉；延后一拍再弹。
            if state.loginOrigin == .apple {
                let model = loginModel
                return .run { send in
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    await send(.presentBindMobile(model))
                }
            }
            state.bindMobile = BindMobileAfterLoginFeature.State(
                loginModel: loginModel,
                allowSkip: false
            )
            return .none
        }
        return beginSession(state: &state, loginModel: loginModel)
    }

    private func beginSession(state: inout State, loginModel: LoginModel) -> Effect<Action> {
        guard let unionid = AuthManager.resolveUnionid(
            from: loginModel,
            appleUserId: AuthManager.shared.appleUserId
        ) else {
            state.isLoading = false
            state.isLoggedIn = false
            state.errorMessage = "登录信息不完整，请重试"
            AuthManager.shared.logout()
            return .none
        }
        AuthManager.shared.token = loginModel.token
        AuthManager.shared.unionid = unionid
        // 凭证已落盘就进主界面；资料同步放后台，避免 userInfo / 十年持志 卡住时一直「正在登录」。
        state.isLoading = false
        state.isLoggedIn = true
        AuthManager.shared.notifyLibraryShouldRefresh()

        return .run { send in
            do {
                _ = try await Self.withTimeout(seconds: 15) {
                    try await authClient.syncUserInfo(loginModel: loginModel)
                        .eraseToAnyPublisher()
                        .async()
                }
            } catch {
                // 同步失败不影响已登录；下次进「我的」还会再拉资料。
            }
            // Purchase flags may only appear after profile sync links 小鹅通; refresh again.
            AuthManager.shared.notifyLibraryShouldRefresh()
            await send(.syncResponse(Swift.Result<Bool, NetworkError>.success(true)))
        }
    }

    private func handleSyncResponse(state: inout State) -> Effect<Action> {
        state.isLoading = false
        state.isLoggedIn = true
        return .none
    }

    fileprivate struct TimeoutError: Error {}

    fileprivate static func withTimeout<T: Sendable>(
        seconds: Double,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw TimeoutError()
            }
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }
    
    private func handleLogout(state: inout State) -> Effect<Action> {
        AuthManager.shared.logout()
        state.isLoggedIn = false
        state.isLoading = false
        state.errorMessage = nil
        return .none
    }
    
    private func handleClearError(state: inout State) -> Effect<Action> {
        state.errorMessage = nil
        return .none
    }
}

private enum AuthSessionWatchID: Hashable { case id }
