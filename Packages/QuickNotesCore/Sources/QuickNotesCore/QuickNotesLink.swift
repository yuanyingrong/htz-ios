import Foundation

/// 小组件点一下要打开的页面。小组件拼出链接，App 解析链接，两边用同一份定义。
///
/// 形如 `htznext://quicknotes/deed`。链接只负责「去哪一页」，不带任何账号或记录内容。
public enum QuickNotesLink: String, CaseIterable, Equatable, Sendable {
    /// 善本（H5 行事历页）。小组件已经不用了，保留给通知点开、旧链接用。
    case deed
    /// 养气功课。
    case practice
    /// 宽两秒。
    case wait
    /// 计时器（日课「闹钟」页的第二栏）。
    case timer

    public static let scheme = "htznext"
    public static let host = "quicknotes"

    public var url: URL {
        URL(string: "\(Self.scheme)://\(Self.host)/\(rawValue)")!
    }

    /// 不认识的链接返回 `nil`，调用方当作什么都没发生。
    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
              url.host?.lowercased() == Self.host,
              let page = url.pathComponents.dropFirst().first,
              let link = Self(rawValue: page.lowercased())
        else { return nil }
        self = link
    }
}
