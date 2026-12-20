import ComposableArchitecture
import Foundation
import NetworkKit
import SwiftUI

/// 首页上的卡片。
public enum HomeItem: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case shortcuts
    case recommendations
    case history
    case group
    case shanbenCircle
    case checkInCircle
    case study

    public var title: String {
        switch self {
        case .shortcuts: return "快捷入口"
        case .recommendations: return "推荐专辑"
        case .history: return "收听历史"
        case .group: return "我的团队"
        case .shanbenCircle: return "最新善本圈"
        case .checkInCircle: return "最新打卡圈"
        case .study: return "学习统计"
        }
    }

    public var icon: String {
        switch self {
        case .shortcuts: return "square.grid.2x2"
        case .recommendations: return "waveform"
        case .history: return "clock"
        case .group: return "person.2"
        case .shanbenCircle: return "leaf"
        case .checkInCircle: return "checkmark.seal"
        case .study: return "chart.bar"
        }
    }

    /// 日课开关关掉后，这些卡片不再出现在首页，也不出现在编辑列表里。
    public var needsDailyCourse: Bool {
        switch self {
        case .shortcuts, .group, .checkInCircle: return true
        case .recommendations, .history, .shanbenCircle, .study: return false
        }
    }
}

/// 首页显示哪些卡片、按什么顺序。只改显示，不影响收听记录和打卡数据。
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

    /// 首页要画的卡片：学员没藏起来、并且对应开关打开了的。
    public func visible(showsDailyCourse: Bool) -> [HomeItem] {
        order.filter { item in
            guard isShown(item) else { return false }
            return showsDailyCourse || !item.needsDailyCourse
        }
    }

    /// 此刻能在编辑页里排列的卡片。
    public func available(showsDailyCourse: Bool) -> [HomeItem] {
        order.filter { showsDailyCourse || !$0.needsDailyCourse }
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

/// 首页快捷入口。点进去由 App 壳切到日课并打开对应页面。
public enum HomeShortcut: String, Equatable, Sendable, CaseIterable {
    case checkIn
    case wait
    case practice
    case deed

    public var title: String {
        switch self {
        case .checkIn: return "每日打卡"
        case .wait: return "宽两秒"
        case .practice: return "养气功课"
        case .deed: return "善本"
        }
    }

    public var icon: String {
        switch self {
        case .checkIn: return "calendar"
        case .wait: return "hand.tap"
        case .practice: return "sparkles"
        case .deed: return "leaf"
        }
    }
}
