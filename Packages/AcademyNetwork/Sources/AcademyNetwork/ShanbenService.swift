import Foundation
import Moya

/// 善本在 App 里只剩「读数」：善本卡上的今日 / 累计条数，以及同步到十年持志用的某一天条数。
public struct ShanbenService: Sendable {
    public typealias Transport = @Sendable (AcademyAPI) async throws -> (status: Int, data: Data)

    private let transport: Transport

    public init(transport: @escaping Transport = ShanbenService.liveTransport) {
        self.transport = transport
    }

    private static let provider = MoyaProvider<AcademyAPI>()

    public static let liveTransport: Transport = { target in
        try await withCheckedThrowingContinuation { continuation in
            provider.request(target) { result in
                switch result {
                case let .success(response):
                    continuation.resume(returning: (response.statusCode, response.data))
                case let .failure(error):
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func stats() async throws -> ShanbenStats {
        let value = try await call("get/shanben/stats")
        guard let object = value as? [String: Any] else { throw ShanbenError.malformed }
        return ShanbenStats(today: (object["today"] as? Int) ?? 0, total: (object["total"] as? Int) ?? 0)
    }

    public func dayCounts(on day: String) async throws -> ShanbenDayCounts {
        var ids = Set<String>()
        var page = 0
        while true {
            try _Concurrency.Task.checkCancellation()
            let body: [String: Any] = ["from": day, "to": day, "page_index": page, "page_size": 100]
            let value = try await call("get/shanben/deeds", body)
            if value is NSNull { break }
            guard let rows = value as? [[String: Any]], rows.count <= 100 else { throw ShanbenError.malformed }
            for row in rows {
                guard let id = row["id"] as? String, !id.isEmpty, ids.insert(id).inserted else {
                    throw ShanbenError.malformed
                }
            }
            if rows.count < 100 { break }
            page += 1
        }
        return ShanbenDayCounts(total: ids.count)
    }

    private func call(_ path: String, _ parameters: [String: Any] = [:]) async throws -> Any? {
        let status: Int
        let data: Data
        do {
            (status, data) = try await transport(.shanben(path: path, parameters: parameters))
        } catch let error as ShanbenError {
            throw error
        } catch {
            throw ShanbenError.offline
        }
        return try Self.unwrap(status: status, data: data)
    }

    static func unwrap(status: Int, data: Data) throws -> Any? {
        if status == 401 { throw ShanbenError.unauthorized }
        if status >= 500 { throw ShanbenError.server(status: status) }

        let json = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? [String: Any]
        let code = json?["code"] as? Int
        if code == 20100 { throw ShanbenError.unauthorized }

        guard (200...299).contains(status) else {
            if let code { throw ShanbenError.rejected(code: code) }
            throw ShanbenError.server(status: status)
        }
        guard let json, let code else { throw ShanbenError.malformed }
        guard code == 200 else { throw ShanbenError.rejected(code: code) }
        return json["data"]
    }
}

public struct ShanbenStats: Equatable, Sendable {
    public var today: Int
    public var total: Int

    public init(today: Int = 0, total: Int = 0) {
        self.today = today
        self.total = total
    }
}

public struct ShanbenDayCounts: Equatable, Sendable {
    public var total: Int

    public init(total: Int = 0) {
        self.total = total
    }
}

public enum ShanbenError: Error, Equatable, Sendable {
    case offline
    case unauthorized
    case server(status: Int)
    case rejected(code: Int)
    case malformed

    public var isRetryable: Bool {
        switch self {
        case .offline, .unauthorized, .server: return true
        case .rejected, .malformed: return false
        }
    }
}
