import Foundation
import Moya

/// 善本在 App 里只剩「读数」：善本卡上的今日 / 累计条数，以及同步到十年持志用的某一天条数。
/// 记录、行事历、搜索、图片上传、善本圈都在 H5（TenYeas-Vue）里，数据在服务端，App 不再存善本。
///
/// `transport` 只负责「发出去、拿到状态码和内容」，可以换成假的做测试。
public struct ShanbenService: Sendable {
    public typealias Transport = @Sendable (HTZAPI) async throws -> (status: Int, data: Data)

    private let transport: Transport

    public init(transport: @escaping Transport = ShanbenService.liveTransport) {
        self.transport = transport
    }

    private static let provider = MoyaProvider<HTZAPI>()

    /// 真实网络：Moya 对非 2xx 也会返回 Response（带状态码和内容），只有没连上才算失败。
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

    // MARK: Calls

    /// 今日条数和累计条数。
    public func stats() async throws -> ShanbenStats {
        let value = try await call("get/shanben/stats")
        guard let object = value as? [String: Any] else { throw ShanbenError.malformed }
        return ShanbenStats(today: (object["today"] as? Int) ?? 0, total: (object["total"] as? Int) ?? 0)
    }

    /// 只取当天的总数。分页重复或数据缺失时保留待发记录，避免把不完整的结果写成零。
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

    // MARK: Plumbing

    private func call(_ path: String, _ parameters: [String: Any] = [:]) async throws -> Any? {
        let status: Int
        let data: Data
        do {
            (status, data) = try await transport(.shanben(path: path, parameters: parameters))
        } catch let error as ShanbenError {
            throw error
        } catch {
            throw ShanbenError.offline // 没连上、超时、被打断
        }
        return try Self.unwrap(status: status, data: data)
    }

    /// 服务端统一返回 `{code, data}`，200 才算成功。失败时按状态码分成能重试的和不能重试的。
    static func unwrap(status: Int, data: Data) throws -> Any? {
        if status == 401 { throw ShanbenError.unauthorized }
        if status >= 500 { throw ShanbenError.server(status: status) }

        let json = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? [String: Any]
        let code = json?["code"] as? Int
        if code == 20100 { throw ShanbenError.unauthorized } // token invalid

        guard (200...299).contains(status) else {
            if let code { throw ShanbenError.rejected(code: code) }
            // 4xx 但没有业务码：不是我们的接口在说话（路由不存在的纯文本 404、网关、代理的错误页），
            // 典型场景是 App 比后端先上线。当成服务端暂时不可用，稍后重试。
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

/// 某一天善本的条数。
public struct ShanbenDayCounts: Equatable, Sendable {
    public var total: Int

    public init(total: Int = 0) {
        self.total = total
    }
}

public enum ShanbenError: Error, Equatable, Sendable {
    /// 没连上网络或请求超时：过一会儿再试。
    case offline
    /// token 无效或过期：重新登录之前别再试。
    case unauthorized
    /// 服务端出错（5xx）：过一会儿再试。
    case server(status: Int)
    /// 服务端明确拒绝：重试没有用。
    case rejected(code: Int)
    /// 返回的东西读不懂。
    case malformed

    /// 以后再试有意义吗。
    public var isRetryable: Bool {
        switch self {
        case .offline, .unauthorized, .server: return true
        case .rejected, .malformed: return false
        }
    }
}
