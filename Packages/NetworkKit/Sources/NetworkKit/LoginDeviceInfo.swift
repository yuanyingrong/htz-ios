import Foundation
import UIKit

/// 主服务端多设备会话字段（`device_id` / `platform` / `device_name` / `app_version`）。
/// 同 `device_id` 重登只替换本端凭证；不同设备互不踢下线。
public enum LoginDeviceInfo {
    private static let keychainKey = "login_device_id"

    /// 写入登录 / 绑手机等会签发会话的请求体。
    public static func merge(into parameters: [String: Any]) -> [String: Any] {
        var body = parameters
        for (key, value) in fields {
            body[key] = value
        }
        return body
    }

    public static var fields: [String: String] {
        [
            "device_id": deviceID,
            "platform": "ios",
            "device_name": deviceName,
            "app_version": AppInfo.version,
        ]
    }

    /// Keychain 里的稳定 UUID；读不到时再落到 IDFV，最后才现场生成。
    public static var deviceID: String {
        if let saved = KeychainHelper.shared.read(forKey: keychainKey), !saved.isEmpty {
            return String(saved.prefix(64))
        }
        let fresh = UIDevice.current.identifierForVendor?.uuidString
            ?? UUID().uuidString
        KeychainHelper.shared.save(fresh, forKey: keychainKey)
        return String(fresh.prefix(64))
    }

    /// 不用 `UIDevice.name`（iOS 16+ 无 entitlement 只剩通用名），用机型标识。
    public static var deviceName: String {
        let machine = utsnameMachine
        if machine.isEmpty { return "iPhone" }
        return String(machine.prefix(64))
    }

    private static var utsnameMachine: String {
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafePointer(to: &systemInfo.machine) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
    }
}
