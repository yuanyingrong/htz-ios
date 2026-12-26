import ComposableArchitecture
import Foundation
import NetworkKit
import SwiftUI

/// 首页上的卡片。
public enum HomeItem: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case recommendations
    case history
    case study

    public var title: String {
        switch self {
        case .recommendations: return "推荐专辑"
        case .history: return "收听历史"
        case .study: return "学习统计"
        }
    }

    public var icon: String {
        switch self {
        case .recommendations: return "waveform"
        case .history: return "clock"
        case .study: return "chart.bar"
        }
    }
}

/// 首页显示哪些卡片、按什么顺序。只改显示，不影响收听记录。
public struct HomeLayout: Codable, Equatable, Sendable {
    public var order: [HomeItem]
    public var hidden: Set<HomeItem>

    public init(order: [HomeItem] = HomeItem.allCases, hidden: Set<HomeItem> = []) {
        self.order = order
        self.hidden = hidden
        normalize()
    }

    public static let `default` = HomeLayout()

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawOrder = (try? c.decodeIfPresent([String].self, forKey: .order)) ?? []
        let rawHidden = (try? c.decodeIfPresent([String].self, forKey: .hidden)) ?? []
        order = rawOrder.compactMap(HomeItem.init(rawValue:))
        hidden = Set(rawHidden.compactMap(HomeItem.init(rawValue:)))
        normalize()
    }

    /// 去掉重复，新卡片补在末尾。
    private mutating func normalize() {
        var seen = Set<HomeItem>()
        order = order.filter { seen.insert($0).inserted }
        for item in HomeItem.allCases where !seen.contains(item) { order.append(item) }
    }

    public func isShown(_ item: HomeItem) -> Bool { !hidden.contains(item) }

    public mutating func setShown(_ item: HomeItem, _ shown: Bool) {
        if shown { hidden.remove(item) } else { hidden.insert(item) }
    }

    /// 按编辑列表里的拖动结果，把这些卡片放回它们原来占的位置。
    public mutating func move(within available: [HomeItem], from source: IndexSet, to destination: Int) {
        var list = order.filter(available.contains)
        list.move(fromOffsets: source, toOffset: destination)
        var iterator = list.makeIterator()
        order = order.map { available.contains($0) ? (iterator.next() ?? $0) : $0 }
    }

    /// 首页要画的卡片：学员没藏起来的。
    public func visible() -> [HomeItem] {
        order.filter(isShown)
    }

    /// 此刻能在编辑页里排列的卡片。
    public func available() -> [HomeItem] {
        order
    }
}

public struct HomeLayoutClient: Sendable {
    public var load: @Sendable () -> HomeLayout
    public var save: @Sendable (HomeLayout) -> Void

    public init(load: @escaping @Sendable () -> HomeLayout, save: @escaping @Sendable (HomeLayout) -> Void) {
        self.load = load
        self.save = save
    }
}

extension HomeLayoutClient: DependencyKey {
    public static let liveValue = HomeLayoutClient(
        load: {
            guard let data = UserDefaults.standard.data(forKey: HomeLayoutStorage.key()),
                  let layout = try? JSONDecoder().decode(HomeLayout.self, from: data)
            else { return .default }
            return layout
        },
        save: { layout in
            guard let data = try? JSONEncoder().encode(layout) else { return }
            UserDefaults.standard.set(data, forKey: HomeLayoutStorage.key())
        }
    )

    public static var testValue: HomeLayoutClient {
        let box = LockIsolated(HomeLayout.default)
        return HomeLayoutClient(load: { box.value }, save: { box.setValue($0) })
    }
}

private enum HomeLayoutStorage {
    static func key() -> String {
        let account = AuthManager.shared.unionid ?? ""
        return "home.layout.\(account.isEmpty ? "guest" : account)"
    }
}

extension DependencyValues {
    public var homeLayout: HomeLayoutClient {
        get { self[HomeLayoutClient.self] }
        set { self[HomeLayoutClient.self] = newValue }
    }
}

/// 内部包装上的首页附加卡片、设置行和文案。上架包保持空。
public enum HomeAcademySlot {
    nonisolated(unsafe) public static var section: (() -> AnyView)?
    nonisolated(unsafe) public static var settingsRows: (() -> AnyView)?
    nonisolated(unsafe) public static var fontScaleSubtitle: String = "应用内文字会跟着变"
    nonisolated(unsafe) public static var restoreMessage: String =
        "恢复默认设置将重置播放模式、歌词字号和界面字号，不会影响登录状态和已下载内容。确定要恢复吗？"
    nonisolated(unsafe) public static var deleteAccountMessage: String =
        "申请注销后，账号将在 7 天后删除。期间重新登录即可撤销注销。到期后将删除你的账号、个人资料、收藏和收听记录，且无法恢复。确定要申请注销吗？"
    nonisolated(unsafe) public static var onRestoreDefaults: () -> Void = {}
}

public enum NoticePages {
    nonisolated(unsafe) public static var interactionPage: ((URL, NoticeSource, NoticeAccount) -> AnyView)?
}

public enum StoreLegal {
    public static func bundledHTML(_ name: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: "html")
    }
}
