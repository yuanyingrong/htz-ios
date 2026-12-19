import CryptoKit
import Foundation

/// 只解码展示及下线所需的会话字段。id 是服务端会话 ID，不能用本机 device_id 替代。
public struct LoginDeviceSession: Decodable, Identifiable, Equatable, Sendable {
    public let id: String
    public let platform: String?
    public let deviceName: String?
    public let appVersion: String?
    public let lastActiveAt: Int64?
    public let isCurrent: Bool
}

public enum DeviceDisconnect: Equatable, Sendable {
    case one(String)
    case others
}

public struct DeviceSessionList: Equatable, Sendable {
    public let devices: [LoginDeviceSession]
    private let loginFingerprint: Data

    public var current: LoginDeviceSession? { devices.first(where: \.isCurrent) }
    public var others: [LoginDeviceSession] { devices.filter { !$0.isCurrent } }

    public func allows(_ target: DeviceDisconnect) -> Bool {
        guard current != nil else { return false }
        switch target {
        case let .one(id): return others.contains { $0.id == id }
        case .others: return !others.isEmpty
        }
    }

    private struct Payload: Decodable {
        let list: [LoginDeviceSession]
        let total: Int?
    }

    init(data: Data, token: String) throws {
        let payload = try decodeSessionResponse(Payload.self, from: data)
        let rows = payload.list
        // 无法确定当前设备或列表不完整时，绝不提供下线操作。
        guard payload.total == nil || payload.total == rows.count,
              rows.allSatisfy({ !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              Set(rows.map(\.id)).count == rows.count,
              rows.isEmpty || rows.filter(\.isCurrent).count == 1 else {
            throw NetworkError.apiError("设备列表不完整，请刷新重试")
        }
        self.devices = rows
        // 同一账号重新登录也会更换会话。凭证本身不放入页面状态和 action。
        self.loginFingerprint = Data(SHA256.hash(data: Data(token.utf8)))
    }

    func endpoint(for target: DeviceDisconnect, token: String) throws -> HTZAPI {
        guard !token.isEmpty, loginFingerprint == Data(SHA256.hash(data: Data(token.utf8))) else {
            throw NetworkError.unauthorized
        }
        guard allows(target) else { throw NetworkError.accessDenied }
        switch target {
        case let .one(id): return .deleteDeviceSession(id: id, token: token)
        case .others: return .deleteOtherDeviceSessions(token: token)
        }
    }
}

private struct SessionEnvelope<Payload: Decodable>: Decodable {
    let code: Int
    let data: Payload?
}

private func decodeSessionResponse<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    let envelope = try decoder.decode(SessionEnvelope<T>.self, from: data)
    guard envelope.code == 200, let payload = envelope.data else {
        throw NetworkError.apiError("设备管理响应异常，请刷新重试")
    }
    return payload
}

extension DeviceDisconnect {
    private struct Result: Decodable {
        let deletedCount: Int?
        let msg: String?
    }

    func deletedCount(from data: Data) throws -> Int {
        let result = try decodeSessionResponse(Result.self, from: data)
        switch self {
        case .one where result.msg == "success": return 1
        case .others:
            if let count = result.deletedCount, count >= 0 { return count }
        default: break
        }
        throw NetworkError.apiError("无法确认下线结果，请刷新设备列表")
    }
}

extension LibraryAPI {
    /// 主动退出时先捕获旧凭证，本地退出不等待网络，也不在下一次登录后重试。
    static func logoutCurrentDevice() {
        guard let token = AuthManager.shared.token, !token.isEmpty else { return }
        Task {
            _ = try? await NetworkManager<HTZAPI>().requestData(.logoutCurrentDevice(token: token)).async()
        }
    }

    private static func deviceLoginToken() throws -> String {
        guard let token = AuthManager.shared.token, !token.isEmpty,
              let account = AuthManager.shared.unionid, !account.isEmpty else {
            throw NetworkError.unauthorized
        }
        return token
    }

    static func deviceSessions() async throws -> DeviceSessionList {
        let token = try deviceLoginToken()
        let data = try await NetworkManager<HTZAPI>().requestData(.deviceSessions(token: token)).async()
        guard AuthManager.shared.token == token else { throw NetworkError.unauthorized }
        return try DeviceSessionList(data: data, token: token)
    }

    static func disconnectDevice(_ target: DeviceDisconnect, in list: DeviceSessionList) async throws -> Int {
        let token = try deviceLoginToken()
        let endpoint = try list.endpoint(for: target, token: token)
        let data = try await NetworkManager<HTZAPI>().requestData(endpoint).async()
        guard AuthManager.shared.token == token else { throw NetworkError.unauthorized }
        return try target.deletedCount(from: data)
    }
}
