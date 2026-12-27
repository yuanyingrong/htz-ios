import Foundation

/// 两个安装身份：内部全功能包，和准备上架的新 Bundle。
/// 上架包固定走 `htzclass.com` 这套新域名；Debug 也不落到广州测试机，除非 Scheme 显式覆盖。
public enum HTZEdition {
    public static let storeBundleID = "com.htzclass.htz"
    public static let internalBundleID = "cn.org.htz.next.HTZNext"

    public static var isStore: Bool {
        Bundle.main.bundleIdentifier == storeBundleID
    }
}
