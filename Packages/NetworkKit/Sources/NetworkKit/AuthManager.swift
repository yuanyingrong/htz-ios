import Foundation

public class AuthManager {
    public static let shared = AuthManager()
    
    private let tokenKey = "auth_token"
    private let unionidKey = "auth_unionid"
    private let appleUserIdKey = "auth_apple_user_id"
    
    public var token: String? {
        get {
            #if DEBUG
            if let env = ProcessInfo.processInfo.environment["HTZ_TEST_TOKEN"], !env.isEmpty {
                return env
            }
            #endif
            return KeychainHelper.shared.read(forKey: tokenKey)
        }
        set {
            if let newValue = newValue {
                KeychainHelper.shared.save(newValue, forKey: tokenKey)
            } else {
                KeychainHelper.shared.delete(forKey: tokenKey)
            }
        }
    }
    
    public var unionid: String? {
        get {
            #if DEBUG
            if let env = ProcessInfo.processInfo.environment["HTZ_TEST_UNIONID"], !env.isEmpty {
                return env
            }
            #endif
            return UserDefaults.standard.string(forKey: unionidKey)
        }
        set {
            if let newValue = newValue {
                UserDefaults.standard.set(newValue, forKey: unionidKey)
            } else {
                UserDefaults.standard.removeObject(forKey: unionidKey)
            }
        }
    }
    
    /// 通过 Apple 登录时记下的系统用户标识（ASAuthorizationAppleIDCredential.user）。仅本机保存，退出/注销时清除。
    public var appleUserId: String? {
        get { UserDefaults.standard.string(forKey: appleUserIdKey) }
        set {
            if let newValue {
                UserDefaults.standard.set(newValue, forKey: appleUserIdKey)
            } else {
                UserDefaults.standard.removeObject(forKey: appleUserIdKey)
            }
        }
    }

    public var isLoggedIn: Bool {
        return token != nil
    }
    
    private init() {}
    
    public func setupTestAccount() {
        self.unionid = "oJuR607eZwW3LlsaxcAExu1pOVpA"
        self.token = "c4626290-32c1-565d-a52d-bdad435206f1"
        #if DEBUG
        // 连本机后端联调时，用环境变量换成本机那边的测试账号
        let env = ProcessInfo.processInfo.environment
        if let token = env["HTZ_TEST_TOKEN"], !token.isEmpty { self.token = token }
        if let unionid = env["HTZ_TEST_UNIONID"], !unionid.isEmpty { self.unionid = unionid }
        #endif
    }
    
    public func logout() {
        self.token = nil
        self.unionid = nil
        self.appleUserId = nil
        WeChatProfileCache.clear()
        // The on-device history belongs to the account that just signed out.
        LocalHistory.shared.removeAll()
    }
}
