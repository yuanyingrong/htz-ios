import ComposableArchitecture
import Foundation
import NetworkKit

/// The cards on the 日课 page.
public enum HubItem: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case practice
    case deed
    case wait
    case observation
    case alarms
    case checkIn

    public var title: String {
        switch self {
        case .practice: return "养气功课"
        case .deed: return "善本"
        case .wait: return "宽两秒"
        case .observation: return "黄庭禅观察表"
        case .alarms: return "闹钟"
        case .checkIn: return "每日打卡"
        }
    }

    public var icon: String {
        switch self {
        case .practice: return "sparkles"
        case .deed: return "leaf"
        case .wait: return "hand.tap"
        case .observation: return "square.grid.3x3"
        case .alarms: return "alarm"
        case .checkIn: return "calendar"
        }
    }

    /// 每日打卡 belongs to the public 打卡圈 and is switched on in 系统设置; the rest are private to the account.
    public var isPublic: Bool { self == .checkIn }
}

/// Which cards the student shows on 日课 and in what order. A preference of the screen only: hiding
/// a card does not switch off its alarms or reminders and does not delete anything it recorded.
public struct HubLayout: Codable, Equatable, Sendable {
    public var order: [HubItem]
    public var hidden: Set<HubItem>

    public init(order: [HubItem] = HubItem.allCases, hidden: Set<HubItem> = []) {
        self.order = order
        self.hidden = hidden
        normalize()
    }

    public static let `default` = HubLayout()

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Unknown names from a later version are dropped rather than failing the whole layout.
        let rawOrder = (try? c.decodeIfPresent([String].self, forKey: .order)) ?? []
        let rawHidden = (try? c.decodeIfPresent([String].self, forKey: .hidden)) ?? []
        order = rawOrder.compactMap(HubItem.init(rawValue:))
        hidden = Set(rawHidden.compactMap(HubItem.init(rawValue:)))
        normalize()
    }

    /// No duplicates, and any card the saved layout does not know yet (a new feature) goes at the end.
    private mutating func normalize() {
        var seen = Set<HubItem>()
        order = order.filter { seen.insert($0).inserted }
        for item in HubItem.allCases where !seen.contains(item) { order.append(item) }
    }

    public func isShown(_ item: HubItem) -> Bool { !hidden.contains(item) }

    public mutating func setShown(_ item: HubItem, _ shown: Bool) {
        if shown { hidden.remove(item) } else { hidden.insert(item) }
    }

    /// Moves cards inside the given (visible-to-the-editor) list, the way `onMove` hands them over.
    public mutating func move(within available: [HubItem], from source: IndexSet, to destination: Int) {
        var list = order.filter(available.contains)
        list.move(fromOffsets: source, toOffset: destination)
        // Put the reordered cards back into the slots the available cards already occupied.
        var iterator = list.makeIterator()
        order = order.map { available.contains($0) ? (iterator.next() ?? $0) : $0 }
    }

    /// The cards to draw, in order: the ones the student has not hidden and whose part is switched on.
    public func visible(showsNotes: Bool, showsCheckIn: Bool) -> [HubItem] {
        order.filter { item in
            guard isShown(item) else { return false }
            return item == .checkIn ? showsCheckIn : showsNotes
        }
    }

    /// The cards that can be arranged right now.
    public func available(showsNotes: Bool, showsCheckIn: Bool) -> [HubItem] {
        order.filter { $0 == .checkIn ? showsCheckIn : showsNotes }
    }
}

public struct HubLayoutClient: Sendable {
    public var load: @Sendable () -> HubLayout
    public var save: @Sendable (HubLayout) -> Void

    public init(load: @escaping @Sendable () -> HubLayout, save: @escaping @Sendable (HubLayout) -> Void) {
        self.load = load
        self.save = save
    }
}

extension HubLayoutClient: DependencyKey {
    public static let liveValue = HubLayoutClient(
        load: {
            guard let data = UserDefaults.standard.data(forKey: HubLayoutStorage.key()),
                  let layout = try? JSONDecoder().decode(HubLayout.self, from: data)
            else { return .default }
            return layout
        },
        save: { layout in
            guard let data = try? JSONEncoder().encode(layout) else { return }
            UserDefaults.standard.set(data, forKey: HubLayoutStorage.key())
        }
    )

    /// Keeps the layout in memory, fresh for each test.
    public static var testValue: HubLayoutClient {
        let box = LockIsolated(HubLayout.default)
        return HubLayoutClient(load: { box.value }, save: { box.setValue($0) })
    }
}

private enum HubLayoutStorage {
    static func key() -> String {
        let account = AuthManager.shared.unionid ?? ""
        return "quicknotes.hublayout.\(account.isEmpty ? "guest" : account)"
    }
}

extension DependencyValues {
    public var hubLayout: HubLayoutClient {
        get { self[HubLayoutClient.self] }
        set { self[HubLayoutClient.self] = newValue }
    }
}
