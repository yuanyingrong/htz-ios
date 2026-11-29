import ComposableArchitecture
import Foundation
import Moya

/// 善本的接口调用。`transport` 只负责「发出去、拿到状态码和内容」，可以换成假的做测试；
/// 其余（认业务码、把失败分成能重试的和不能重试的、解码）都在这里。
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

    public func categories() async throws -> [ShanbenCategory] {
        try decode([ShanbenCategory].self, from: await call("get/shanben/categories"))
    }

    public func tags() async throws -> [ShanbenTag] {
        try decode([ShanbenTag].self, from: await call("get/shanben/tags"))
    }

    public func createDeed(_ draft: ShanbenDeedDraft) async throws -> ShanbenRemoteDeed {
        try decode(ShanbenRemoteDeed.self, from: await call("post/shanben/deed", draft.parameters))
    }

    /// 本机旧记录导入（单批 ≤100 条）。服务端逐条返回结果，一条失败不影响其它。
    public func importDeeds(_ drafts: [ShanbenDeedDraft]) async throws -> [ShanbenImportResult] {
        let body: [String: Any] = ["deeds": drafts.map(\.parameters)]
        return try decode([ShanbenImportResult].self, from: await call("post/shanben/deed/batch", body))
    }

    public func updateDeed(id: String, _ draft: ShanbenDeedDraft) async throws -> ShanbenRemoteDeed {
        var body = draft.parameters
        body["id"] = id
        return try decode(ShanbenRemoteDeed.self, from: await call("put/shanben/deed", body))
    }

    public func deleteDeed(id: String) async throws {
        _ = try await call("delete/shanben/deed", ["id": id])
    }

    /// 我的善本，按发生日期倒序翻页。
    public func myDeeds(pageIndex: Int, pageSize: Int = 100) async throws -> [ShanbenRemoteDeed] {
        let body: [String: Any] = ["page_index": pageIndex, "page_size": pageSize]
        return try decode([ShanbenRemoteDeed].self, from: await call("get/shanben/deeds", body))
    }

    /// 上传一张图片（JPEG），返回文件 ID。
    public func uploadPhoto(_ jpeg: Data) async throws -> String {
        let value = try await send(.shanbenUpload(data: jpeg))
        guard let object = value as? [String: Any], let id = object["file_id"] as? String, !id.isEmpty else {
            throw ShanbenError.malformed
        }
        return id
    }

    /// 文件 ID 换可以直接打开的地址（1 小时有效，一次 ≤30 个）。看不见的不在结果里。
    public func photoURLs(_ ids: [String]) async throws -> [String: String] {
        guard !ids.isEmpty else { return [:] }
        let value = try await call("post/shanben/photo/urls", ["file_ids": ids])
        guard let object = value as? [String: Any], let urls = object["urls"] as? [String: String] else {
            throw ShanbenError.malformed
        }
        return urls
    }

    // MARK: Plumbing

    private func call(_ path: String, _ parameters: [String: Any] = [:]) async throws -> Any? {
        try await send(.shanben(path: path, parameters: parameters))
    }

    private func send(_ target: HTZAPI) async throws -> Any? {
        let status: Int
        let data: Data
        do {
            (status, data) = try await transport(target)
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
            // 4xx 且带着业务码：服务端明确说了不行（内容、日期、分类不合要求），重试没有用。
            if let code { throw ShanbenError.rejected(code: code) }
            // 4xx 但没有业务码：不是我们的接口在说话，而是别的东西（路由不存在的纯文本 404、网关、
            // 代理的错误页）。典型场景是 App 比后端先上线。这种情况当成服务端暂时不可用，稍后重试，
            // 不能把学员的记录标成「被拒绝」后就再也不发。
            throw ShanbenError.server(status: status)
        }
        guard let json, let code else { throw ShanbenError.malformed }
        guard code == 200 else { throw ShanbenError.rejected(code: code) }
        return json["data"]
    }

    private func decode<T: Decodable>(_ type: T.Type, from value: Any?) throws -> T {
        guard let value, !(value is NSNull) else {
            // 空列表有时是 null：当成空数组
            if T.self is any RangeReplaceableCollection.Type, let empty = try? JSONDecoder().decode(T.self, from: Data("[]".utf8)) {
                return empty
            }
            throw ShanbenError.malformed
        }
        guard JSONSerialization.isValidJSONObject(value) || value is String || value is NSNumber,
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
        else { throw ShanbenError.malformed }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw ShanbenError.malformed
        }
    }
}
