import Foundation

/// 内部全功能包和上架包共用同一个 Bundle ID，按构建时写入 Info.plist 的标记区分。
/// 上架包固定走 `htzclass.com` 这套新域名；Debug 也不落到广州测试机，除非 Scheme 显式覆盖。
public enum HTZEdition {
    /// 旧上架测试包的 Bundle ID，仅用于兼容。
    public static let storeBundleID = "com.htzclass.htz"
    public static let internalBundleID = "cn.org.htz.next.HTZNext"

    public static var isStore: Bool {
        detectStore(
            edition: Bundle.main.object(forInfoDictionaryKey: "HTZEdition") as? String,
            bundleID: Bundle.main.bundleIdentifier
        )
    }

    static func detectStore(edition: String?, bundleID: String?) -> Bool {
        if let edition { return edition == "store" }
        return bundleID == storeBundleID
    }

    public static var channel: String { isStore ? "store" : "testflight" }
}
