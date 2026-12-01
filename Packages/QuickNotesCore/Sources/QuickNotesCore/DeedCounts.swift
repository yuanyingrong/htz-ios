import Foundation

/// 善本的记录、行事历都在 H5 里，数据在服务端，App 本机不存善本。这里只放同步到十年持志要用的东西：
/// 某一天善本的条数（以及其中带「家务」「家人陪伴」标签的条数）。
public enum DeedTags {
    /// 十年持志模板里的「家务」「家人陪伴」取自善本：给善本打上这两个标签（场景分组，服务端默认标签里的固定 id），
    /// 当天带这个标签的条数就是这一项的值。
    public static let houseworkTagID = "tag_scene_housework"
    public static let familyTimeTagID = "tag_scene_family_time"
}

public struct DeedDayCounts: Equatable, Sendable {
    public var total: Int
    public var housework: Int
    public var familyTime: Int

    public init(total: Int = 0, housework: Int = 0, familyTime: Int = 0) {
        self.total = total
        self.housework = housework
        self.familyTime = familyTime
    }
}

/// 谁来告诉同步「某一天善本记了几条」。App 启动时装上一个去服务端取的实现；
/// 小组件扩展读不到登录 token，不装，所以扩展里发出去的打卡不会动善本、家务、家人陪伴这三项，保留十年持志里已有的值。
/// 返回 `nil` = 取不到（没网、没登录、服务端暂时不可用）：同样不动这三项，不会把已有的写成 0。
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
