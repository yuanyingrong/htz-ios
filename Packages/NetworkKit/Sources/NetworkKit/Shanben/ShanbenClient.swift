import ComposableArchitecture
import Foundation

/// 善本的服务端接口，给 TCA 的 reducer 用。`liveValue` 走真实网络；测试里替换成假的。
@DependencyClient
public struct ShanbenClient: Sendable {
    public var categories: @Sendable () async throws -> [ShanbenCategory]
    public var tags: @Sendable () async throws -> [ShanbenTag]
    public var createDeed: @Sendable (_ draft: ShanbenDeedDraft) async throws -> ShanbenRemoteDeed
    public var importDeeds: @Sendable (_ drafts: [ShanbenDeedDraft]) async throws -> [ShanbenImportResult]
    public var updateDeed: @Sendable (_ id: String, _ draft: ShanbenDeedDraft) async throws -> ShanbenRemoteDeed
    public var deleteDeed: @Sendable (_ id: String) async throws -> Void
    public var myDeeds: @Sendable (_ pageIndex: Int, _ pageSize: Int) async throws -> [ShanbenRemoteDeed]
    public var uploadPhoto: @Sendable (_ jpeg: Data) async throws -> String
    public var photoURLs: @Sendable (_ ids: [String]) async throws -> [String: String]
}

extension ShanbenClient: DependencyKey {
    public static let liveValue: ShanbenClient = {
        let service = ShanbenService()
        return ShanbenClient(
            categories: { try await service.categories() },
            tags: { try await service.tags() },
            createDeed: { try await service.createDeed($0) },
            importDeeds: { try await service.importDeeds($0) },
            updateDeed: { try await service.updateDeed(id: $0, $1) },
            deleteDeed: { try await service.deleteDeed(id: $0) },
            myDeeds: { try await service.myDeeds(pageIndex: $0, pageSize: $1) },
            uploadPhoto: { try await service.uploadPhoto($0) },
            photoURLs: { try await service.photoURLs($0) }
        )
    }()

    public static let testValue = ShanbenClient()
}

public extension DependencyValues {
    var shanben: ShanbenClient {
        get { self[ShanbenClient.self] }
        set { self[ShanbenClient.self] = newValue }
    }
}
