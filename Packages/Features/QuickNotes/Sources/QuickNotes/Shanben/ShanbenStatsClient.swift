import ComposableArchitecture
import Foundation
import AcademyNetwork
import NetworkKit
import QuickNotesCore

/// 日课首页「善本」卡片上的今日 / 累计条数，取自服务端。取不到返回 `nil`（卡片保持原样）。
public struct ShanbenStatsClient: Sendable {
    public var load: @Sendable () async -> NoteStats?

    public init(load: @escaping @Sendable () async -> NoteStats?) {
        self.load = load
    }
}

extension ShanbenStatsClient: DependencyKey {
    public static let liveValue = ShanbenStatsClient {
        guard let token = AuthManager.shared.token, !token.isEmpty else { return nil }
        guard let stats = try? await ShanbenService().stats() else { return nil }
        return NoteStats(today: stats.today, total: stats.total)
    }

    public static let testValue = ShanbenStatsClient { nil }
    public static let previewValue = ShanbenStatsClient { NoteStats(today: 2, total: 31) }
}

extension DependencyValues {
    public var shanbenStats: ShanbenStatsClient {
        get { self[ShanbenStatsClient.self] }
        set { self[ShanbenStatsClient.self] = newValue }
    }
}
