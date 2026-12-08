import Foundation

/// 善本的记录、行事历都在 H5 里，数据在服务端，App 本机不存善本。
/// 同步到十年持志时只用到某一天善本的条数。
public struct DeedDayCounts: Equatable, Sendable {
    public var total: Int

    public init(total: Int = 0) {
        self.total = total
    }
}

/// 谁来告诉同步「某一天善本记了几条」。App 启动时装上一个去服务端取的实现；
/// 小组件扩展读不到登录 token，不装，所以扩展里发出去的打卡不会动「善本」这一项，保留十年持志里已有的值。
/// 返回 `nil` = 取不到（没网、没登录、服务端暂时不可用）：同样不动，不会把已有的写成 0。
public enum DeedCountsSource {
    public typealias Provider = @Sendable (_ day: Date, _ account: String) async -> DeedDayCounts?

    private static let lock = NSLock()
    nonisolated(unsafe) private static var provider: Provider?

    public static func install(_ provider: @escaping Provider) {
        lock.lock()
        defer { lock.unlock() }
        self.provider = provider
    }

    public static func counts(on day: Date, account: String) async -> DeedDayCounts? {
        lock.lock()
        let current = provider
        lock.unlock()
        return await current?(day, account)
    }
}
