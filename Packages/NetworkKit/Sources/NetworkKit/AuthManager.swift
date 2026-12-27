import Foundation
import Security

/// 只供音频签名。Keychain 仍按原策略保存，播放队列关闭后不保留内存副本。
final class PlaybackCredential {
    private let lock = NSLock()
    private var active = false
    private var cached: String?

    func setActive(_ active: Bool, read: () -> (value: String?, status: OSStatus)) {
        lock.lock()
        defer { lock.unlock() }
        self.active = active
        if active {
            // 第一集可能已下载，起播时没有签名请求。
            _ = resolve(read())
        } else {
            cached = nil
        }
    }

    func token(read: () -> (value: String?, status: OSStatus)) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return resolve(read())
    }

    private func resolve(_ result: (value: String?, status: OSStatus)) -> String? {
        if result.status == errSecInteractionNotAllowed { return cached }
        let value = result.status == errSecSuccess ? result.value : nil
        cached = active ? value : nil
        return value
    }

    func replaceToken(_ write: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        cached = nil
        write()
    }

    func reject(_ token: String) {
        lock.lock()
        defer { lock.unlock() }
        if cached == token { cached = nil }
    }
}

public class AuthManager {
    public static let shared = AuthManager()
    
    private let tokenKey = "auth_token"
    private let playbackCredential = PlaybackCredential()
    private let unionidKey = "auth_unionid"
    private let appleUserIdKey = "auth_apple_user_id"
    
    public var token: String? {
        get {
            return KeychainHelper.shared.read(forKey: tokenKey)
        }
        set {
            playbackCredential.replaceToken {
                if let newValue = newValue {
                    KeychainHelper.shared.save(newValue, forKey: tokenKey)
                } else {
                    KeychainHelper.shared.delete(forKey: tokenKey)
                }
            }
        }
    }

    public func setPlaybackActive(_ active: Bool) {
        playbackCredential.setActive(active) { KeychainHelper.shared.readWithStatus(forKey: tokenKey) }
    }

    var mediaToken: String? {
        playbackCredential.token { KeychainHelper.shared.readWithStatus(forKey: tokenKey) }
    }
    
    /// 账号 id（微信 unionid / `apple:…`）。和 token 一样进 Keychain，避免只清了 UserDefaults
    /// 后仍带着 token「已登录」、却开不了「同步到十年持志」这类按账号存的开关。
    public var unionid: String? {
        get { Self.readPersisted(key: unionidKey) }
        set { Self.writePersisted(newValue, key: unionidKey) }
    }
    
    /// 通过 Apple 登录时记下的系统用户标识（ASAuthorizationAppleIDCredential.user）。仅本机保存，退出/注销时清除。
    public var appleUserId: String? {
        get { Self.readPersisted(key: appleUserIdKey) }
        set { Self.writePersisted(newValue, key: appleUserIdKey) }
    }

    /// 有 token 且有账号 id 才算登录。只有 token、没有 unionid 时同步开关和日课分账号都会空跑。
    public var isLoggedIn: Bool {
        guard token != nil else { return false }
        guard let unionid, !unionid.isEmpty else { return false }
        return true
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
        // The on-device history / favorites belong to the account that just signed out.
        LocalHistory.shared.removeAll()
        LocalFavorites.shared.removeAll()
        NotificationCenter.default.post(name: .htzLibraryShouldRefresh, object: nil)
    }

    /// 主服务端明确拒绝了本地 token（HTTP 401 + token invalid）时的自愈。
    /// `usedToken` 是发起那次请求时带的 token：请求在路上时用户可能已经重新登录，
    /// 拿旧 token 的 401 去清新登录态会把刚登上的账号又踢掉。
    public func onTokenRejected(_ usedToken: String) {
        playbackCredential.reject(usedToken)
        guard !usedToken.isEmpty, token == usedToken else { return }
        logout()
        NotificationCenter.default.post(name: .htzSessionCleared, object: nil)
    }

    /// Call after a successful login (or bind that merges purchased access) so album lists refresh.
    public func notifyLibraryShouldRefresh() {
        NotificationCenter.default.post(name: .htzLibraryShouldRefresh, object: nil)
    }

    /// 清掉「有 token、没账号 id」的残缺会话。否则系统设置里开「同步到十年持志」会写不进去，开关一刷新又关。
    public func sanitizeSession() {
        guard token != nil else { return }
        guard let unionid, !unionid.isEmpty else {
            logout()
            return
        }
    }

    /// 从登录结果里取出账号 id。Apple 登录若服务端没带 `union_id`，用本机的 Apple user id 拼 `apple:…`。
    public static func resolveUnionid(from loginModel: LoginModel, appleUserId: String? = nil) -> String? {
        if let id = loginModel.unionId?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
            return id
        }
        if let id = loginModel.wxLoginResp?.unionid?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
            return id
        }
        if let id = loginModel.appleUserId?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
            return id.hasPrefix("apple:") ? id : "apple:\(id)"
        }
        if let id = appleUserId?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
            return id.hasPrefix("apple:") ? id : "apple:\(id)"
        }
        return nil
    }

    // MARK: - Keychain + UserDefaults

    /// 先读 Keychain；没有再读 UserDefaults，并迁进 Keychain（旧安装只写在 UD 里）。
    private static func readPersisted(key: String) -> String? {
        if let value = KeychainHelper.shared.read(forKey: key), !value.isEmpty {
            return value
        }
        if let value = UserDefaults.standard.string(forKey: key), !value.isEmpty {
            KeychainHelper.shared.save(value, forKey: key)
            return value
        }
        return nil
    }

    private static func writePersisted(_ value: String?, key: String) {
        if let value, !value.isEmpty {
            KeychainHelper.shared.save(value, forKey: key)
            UserDefaults.standard.set(value, forKey: key)
        } else {
            KeychainHelper.shared.delete(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}
