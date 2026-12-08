import ComposableArchitecture
import Foundation
import NetworkKit
import QuickNotesCore

/// One filled column of the 黄庭禅观察表.
public struct ObservationEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var occurredAt: Date
    public var createdAt: Date
    public var moodName: String
    public var moodRange: Int
    public var tightness: Int
    public var temperature: Int
    public var focusPercent: Int
    public var guanZiZai: Int

    public init(
        id: UUID,
        occurredAt: Date,
        createdAt: Date,
        moodName: String,
        moodRange: Int,
        tightness: Int,
        temperature: Int,
        focusPercent: Int,
        guanZiZai: Int
    ) {
        self.id = id
        self.occurredAt = occurredAt
        self.createdAt = createdAt
        self.moodName = moodName
        self.moodRange = moodRange
        self.tightness = tightness
        self.temperature = temperature
        self.focusPercent = focusPercent
        self.guanZiZai = guanZiZai
    }
}

/// The fields of the course sheet. Ranges and wording live here once so the form, the history and
/// the validation cannot drift apart; change the sheet by editing this type.
public enum ObservationSchema {
    public static let moodRange = 1...5
    public static let energyRange = 1...10
    public static let focusSteps = Array(stride(from: 0, through: 100, by: 10))
    public static let guanZiZai = [
        (value: 1, name: "抗拒"),
        (value: 2, name: "忍耐"),
        (value: 3, name: "和平共处"),
        (value: 4, name: "欢迎它的发生（爱）"),
    ]

    public static func guanZiZaiName(_ value: Int) -> String {
        guanZiZai.first { $0.value == value }?.name ?? ""
    }

    public static let notes = [
        "在任何感受下皆自在，而非寻找一种自在的感受。",
        "专注在内，是进步的阶梯。",
        "不问为什么，只问有什么。",
    ]

    public static func isValid(_ entry: ObservationEntry) -> Bool {
        !entry.moodName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && moodRange.contains(entry.moodRange)
            && energyRange.contains(entry.tightness)
            && energyRange.contains(entry.temperature)
            && (0...100).contains(entry.focusPercent)
            && guanZiZai.contains { $0.value == entry.guanZiZai }
    }

    public static func stats(_ entries: [ObservationEntry], now: Date = Date()) -> NoteStats {
        NoteStats(
            today: entries.filter { NoteCalendar.isSameDay($0.occurredAt, now) }.count,
            total: entries.count
        )
    }
}

public struct ObservationStoreClient: Sendable {
    public var all: @Sendable () -> [ObservationEntry]
    public var add: @Sendable (ObservationEntry) -> Void
    public var remove: @Sendable (UUID) -> Void

    public init(
        all: @escaping @Sendable () -> [ObservationEntry],
        add: @escaping @Sendable (ObservationEntry) -> Void,
        remove: @escaping @Sendable (UUID) -> Void
    ) {
        self.all = all
        self.add = add
        self.remove = remove
    }
}

extension ObservationStoreClient: DependencyKey {
    public static let liveValue: ObservationStoreClient = {
        let store = RecordStore<ObservationEntry>(name: "observation", account: { AuthManager.shared.unionid })
        return ObservationStoreClient(
            all: { store.all() },
            add: { store.add($0) },
            remove: { store.remove(id: $0) }
        )
    }()

    /// A fresh in-memory store per test.
    public static var testValue: ObservationStoreClient {
        let store = RecordStore<ObservationEntry>(name: "observation", directory: nil, account: { "test" })
        return ObservationStoreClient(
            all: { store.all() },
            add: { store.add($0) },
            remove: { store.remove(id: $0) }
        )
    }
}

extension DependencyValues {
    public var observationStore: ObservationStoreClient {
        get { self[ObservationStoreClient.self] }
        set { self[ObservationStoreClient.self] = newValue }
    }
}
