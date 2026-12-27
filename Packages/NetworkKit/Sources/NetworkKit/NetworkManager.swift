import Foundation
import Moya
import Combine
import CombineMoya

public enum NetworkError: Error, LocalizedError, Equatable {
    case decodingError(Error)
    case apiError(String)
    case accessDenied
    /// 主服务端 401 + token invalid：本地登录态已失效，需重新登录。
    case unauthorized
    case transport(String)
    case unknown

    public var errorDescription: String? {
        switch self {
        case let .decodingError(error):
            return "数据解析失败：\(error.localizedDescription)"
        case let .apiError(message):
            return message
        case .accessDenied:
            return "没有访问权限"
        case .unauthorized:
            return "登录已失效，请重新登录"
        case let .transport(message):
            return message
        case .unknown:
            return "网络请求失败，请稍后重试"
        }
    }

    public static func == (lhs: NetworkError, rhs: NetworkError) -> Bool {
        switch (lhs, rhs) {
        case let (.decodingError(lhsError), .decodingError(rhsError)):
            return lhsError.localizedDescription == rhsError.localizedDescription
        case let (.apiError(lhsMsg), .apiError(rhsMsg)):
            return lhsMsg == rhsMsg
        case (.accessDenied, .accessDenied):
            return true
        case (.unauthorized, .unauthorized):
            return true
        case let (.transport(lhsMsg), .transport(rhsMsg)):
            return lhsMsg == rhsMsg
        case (.unknown, .unknown):
            return true
        default:
            return false
        }
    }
}


public class NetworkManager<Target: TargetType> {
    private let provider: MoyaProvider<Target>
    private let decoder: JSONDecoder
    
    public init(
        provider: MoyaProvider<Target> = MoyaProvider<Target>(),
        decoder: JSONDecoder = JSONDecoder()
    ) {
        self.provider = provider
        self.decoder = decoder
        self.decoder.keyDecodingStrategy = .convertFromSnakeCase
    }
    
    /// Moya's publisher captures the provider weakly, so a temporary `NetworkManager()`
    /// would otherwise drop the request silently and never complete.
    private func responsePublisher(_ target: Target) -> AnyPublisher<Response, MoyaError> {
        let provider = provider
        return provider.requestPublisher(target)
            .handleEvents(receiveCompletion: { _ in withExtendedLifetime(provider) {} })
            .eraseToAnyPublisher()
    }

    public func requestData(_ target: Target) -> AnyPublisher<Data, NetworkError> {
        responsePublisher(target)
            .tryMap { (response: Response) -> Data in
                try Self.validate(response)
                return response.data
            }
            .mapError { error -> NetworkError in
                if let netErr = error as? NetworkError { return netErr }
                return NetworkError.transport(Self.transportDescription(error))
            }
            .eraseToAnyPublisher()
    }

    /// 原始响应（含状态码与响应头）。模糊搜索要用 `X-Search-Similar` 区分失败原因。
    public func requestResponse(_ target: Target) -> AnyPublisher<Response, NetworkError> {
        responsePublisher(target)
            .mapError { NetworkError.transport(Self.transportDescription($0)) }
            .eraseToAnyPublisher()
    }

    public func request<T: Codable>(_ target: Target) -> AnyPublisher<T, NetworkError> {
        return responsePublisher(target)
            .tryMap { (response: Response) -> Data in
                try Self.validate(response)
                return response.data
            }
            .decode(type: T.self, decoder: decoder)
            .mapError { error -> NetworkError in
                if let netErr = error as? NetworkError {
                    return netErr
                } else if let decodingError = error as? DecodingError {
                    return NetworkError.decodingError(decodingError)
                }
                return NetworkError.transport(Self.transportDescription(error))
            }
            .eraseToAnyPublisher()
    }

    /// Shared status / business-code checks for both typed and raw requests.
    private static func validate(_ response: Response) throws {
        if Self.consumeMainAPITokenRejection(response) {
            throw NetworkError.unauthorized
        }
        if response.statusCode == 403 {
            throw NetworkError.accessDenied
        }

        if let json = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any] {
            let code = (json["code"] as? Int) ?? Int(json["code"] as? String ?? "")
            if code == 90001 {
                throw NetworkError.accessDenied
            }
            // 2xx with a non-success business code (e.g. 20100 on some paths).
            if (200...299).contains(response.statusCode), let code, code != 200, code != 0 {
                let msg = json["data"] as? String ?? json["msg"] as? String ?? "Request failed"
                throw NetworkError.apiError(msg)
            }
        }

        guard (200...299).contains(response.statusCode) else {
            throw NetworkError.apiError("HTTP status \(response.statusCode)")
        }
    }

    /// 与安卓 `HttpClientUtils.checkTokenRejected` 对齐：主服务端 + 401 + body 含 token invalid。
    /// 登录接口（`post/login…`）也可能回同样文案（拒的是 code / identity_token），不能清会话。
    @discardableResult
    static func consumeMainAPITokenRejection(_ response: Response) -> Bool {
        guard response.statusCode == 401 else { return false }
        guard let url = response.request?.url else { return false }
        guard isMainAPI(url) else { return false }
        let path = url.path.lowercased()
        if path.contains("/post/login") { return false }

        let body = String(data: response.data, encoding: .utf8) ?? ""
        guard body.localizedCaseInsensitiveContains("token invalid") else { return false }

        let usedToken = response.request?.value(forHTTPHeaderField: "token") ?? ""
        guard !usedToken.isEmpty else { return false }

        AuthManager.shared.onTokenRejected(usedToken)
        return true
    }

    private static func isMainAPI(_ url: URL) -> Bool {
        // 8081 / 8082 以及它们在 htzclass.com 上的反代，401 语义不同，不能清登录态。
        if url.port == 8081 || url.port == 8082 { return false }
        if url.path.contains("htz-api-pyservice") { return false }
        // 与安卓 `HTZ_MAIN_API_PREFIX` 一样：按主服务 base URL 前缀认，兼容 Debug 改到局域网。
        let main = APIHost.main.absoluteString
        let trimmed = main.hasSuffix("/") ? String(main.dropLast()) : main
        let absolute = url.absoluteString
        return absolute.hasPrefix(main) || absolute.hasPrefix(trimmed + "/") || absolute.hasPrefix(trimmed + "?")
    }

    /// Extracts the underlying URLSession / transport error instead of collapsing it to `.unknown`.
    private static func transportDescription(_ error: Error) -> String {
        let unwrapped: Error
        if let moya = error as? MoyaError, case let .underlying(underlying, _) = moya {
            unwrapped = underlying
        } else {
            unwrapped = error
        }
        let ns = unwrapped as NSError
        let leaf = (ns.userInfo[NSUnderlyingErrorKey] as? NSError) ?? ns
        #if DEBUG
        return "\(leaf.localizedDescription) (\(leaf.domain) \(leaf.code))"
        #else
        return leaf.localizedDescription
        #endif
    }
}

public extension AnyPublisher {
    func async() async throws -> Output {
        try await withCheckedThrowingContinuation { continuation in
            var cancellable: AnyCancellable?
            var resumed = false
            cancellable = self.first().sink(
                receiveCompletion: { completion in
                    if !resumed {
                        resumed = true
                        switch completion {
                        case .finished:
                            continuation.resume(throwing: NetworkError.unknown)
                        case let .failure(error):
                            continuation.resume(throwing: error)
                        }
                    }
                    cancellable?.cancel()
                },
                receiveValue: { value in
                    guard !resumed else { return }
                    resumed = true
                    continuation.resume(returning: value)
                }
            )
        }
    }
}
