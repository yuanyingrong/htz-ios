import ComposableArchitecture
import Foundation
import NetworkKit
import QuickNotesCore

public struct PracticeStoreClient: Sendable {
    public var all: @Sendable () -> [PracticeDay]
    /// Adds the day, or replaces it when that day is already stored.
    public var upsert: @Sendable (PracticeDay) -> Void

    public init(all: @escaping @Sendable () -> [PracticeDay], upsert: @escaping @Sendable (PracticeDay) -> Void) {
        self.all = all
        self.upsert = upsert
    }

    /// `didChange` runs after every write; the live store uses it to refresh the 养气功课 widget and sync 十年持志.
    static func make(_ store: RecordStore<PracticeDay>, didChange: @escaping @Sendable (Date, Set<CheckInField>) -> Void = { _, _ in }) -> PracticeStoreClient {
        PracticeStoreClient(
            all: { store.all() },
            upsert: { day in
                let previous = store.all().first { $0.id == day.id }
                if previous != nil {
                    store.replace(day)
                } else {
                    store.add(day)
                }
                didChange(day.dayStart, CheckInField.changes(from: previous, to: day))
            }
        )
    }
}

extension PracticeStoreClient: DependencyKey {
    public static let liveValue = make(
        RecordStore<PracticeDay>(name: "practice", account: { AuthManager.shared.unionid }),
        didChange: { day, fields in
            QuickNotesShared.reloadWidgets()
            CheckInSyncCenter.shared.kick(day: day, fields: fields)
        }
    )

    /// A fresh in-memory store per test.
    public static var testValue: PracticeStoreClient {
        make(RecordStore<PracticeDay>(name: "practice", directory: nil, account: { "test" }))
    }
}

/// How long / which albums the student listened to in the app today. 日课 does not know about the
/// player, so the app shell fills this in; without it there is simply no hint.
public struct ListenTimeClient: Sendable {
    public var todayMinutes: @Sendable () -> Int?
    public var todayAlbumNames: @Sendable () -> [String]

    public init(
        todayMinutes: @escaping @Sendable () -> Int?,
        todayAlbumNames: @escaping @Sendable () -> [String] = { [] }
    ) {
        self.todayMinutes = todayMinutes
        self.todayAlbumNames = todayAlbumNames
    }
}

extension ListenTimeClient: DependencyKey {
    public static let liveValue = ListenTimeClient(todayMinutes: { nil }, todayAlbumNames: { [] })
    public static let testValue = ListenTimeClient(todayMinutes: { nil }, todayAlbumNames: { [] })
}

extension DependencyValues {
    public var practiceStore: PracticeStoreClient {
        get { self[PracticeStoreClient.self] }
        set { self[PracticeStoreClient.self] = newValue }
    }

    public var listenTime: ListenTimeClient {
        get { self[ListenTimeClient.self] }
        set { self[ListenTimeClient.self] = newValue }
    }
}
