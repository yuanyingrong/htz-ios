import Foundation
import Combine
import Moya

public protocol AuthClientProtocol {
    func login(code: String) -> AnyPublisher<APIResponse<LoginModel>, NetworkError>
    func loginWithApple(identityToken: String, authorizationCode: String?, fullName: String?) -> AnyPublisher<APIResponse<LoginModel>, NetworkError>
    func syncUserInfo(loginModel: LoginModel) -> AnyPublisher<APIResponse<String>, NetworkError>
    /// 撤销注销申请。`token` 是待撤销账号的 token（此时可能还没写入本机）。
    func cancelDeleteAccount(token: String) async throws
}

public class AuthClient: AuthClientProtocol {
    private let networkManager: NetworkManager<HTZAPI>
    
    public init(networkManager: NetworkManager<HTZAPI> = NetworkManager<HTZAPI>()) {
        self.networkManager = networkManager
    }
    
    public func login(code: String) -> AnyPublisher<APIResponse<LoginModel>, NetworkError> {
        return networkManager.request(.login(code: code))
    }
    
    public func loginWithApple(identityToken: String, authorizationCode: String?, fullName: String?) -> AnyPublisher<APIResponse<LoginModel>, NetworkError> {
        // device 字段由 HTZAPI.loginWithApple 统一合并，这里只组业务字段。
        var body: [String: Any] = ["identity_token": identityToken]
        if let authorizationCode, !authorizationCode.isEmpty { body["authorization_code"] = authorizationCode }
        if let fullName, !fullName.isEmpty { body["full_name"] = fullName }
        return networkManager.request(.loginWithApple(parameters: body))
    }

    public func cancelDeleteAccount(token: String) async throws {
        AuthManager.shared.token = token
        try await LibraryAPI.cancelDeleteAccount()
    }

    public func syncUserInfo(loginModel: LoginModel) -> AnyPublisher<APIResponse<String>, NetworkError> {
        // Prefer the WeChat payload; fall back to the profile fields of the login response itself.
        let wx = loginModel.wxLoginResp ?? WeChatLoginResponse(
            country: nil,
            unionid: loginModel.unionId,
            city: nil,
            privilege: nil,
            sex: nil,
            province: nil,
            nickname: loginModel.name,
            openid: nil,
            headimgurl: loginModel.avatar
        )
        return Future<APIResponse<String>, NetworkError> { promise in
            _Concurrency.Task {
                await LibraryAPI.syncWeChatProfile(wx)
                promise(.success(APIResponse(code: 200, data: "", msg: nil)))
            }
        }
        .eraseToAnyPublisher()
    }
}
