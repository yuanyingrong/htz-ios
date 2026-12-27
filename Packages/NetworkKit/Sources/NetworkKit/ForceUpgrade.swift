import Foundation

/// 启动时向日志后端询问是否必须升级。配置按内部包和上架包分开，默认关闭。
public struct ForceUpgradeStatus: Equatable, Sendable {
    public var force: Bool
    public var enabled: Bool
    public var minVersion: String
    public var minBuild: String
    public var latestVersion: String
    public var updateURL: URL?
    public var message: String
    public var channel: String

    public init(
        force: Bool,
        enabled: Bool = false,
        minVersion: String = "",
        minBuild: String = "",
        latestVersion: String = "",
        updateURL: URL? = nil,
        message: String = ForceUpgradePolicy.defaultMessage,
        channel: String = ""
    ) {
        self.force = force
        self.enabled = enabled
        self.minVersion = minVersion
        self.minBuild = minBuild
        self.latestVersion = latestVersion
        self.updateURL = updateURL
        self.message = message
        self.channel = channel
    }
}

public enum ForceUpgradePolicy {
    public static let defaultMessage = "当前版本过低，请更新后继续使用"

    /// `2.1.03` 与 `2.1.3` 视为同一版本；缺段按 0 补齐。非法字符串返回 `nil`。
    public static func compareVersion(_ left: String, _ right: String) -> ComparisonResult? {
        guard let a = parseVersion(left), let b = parseVersion(right) else { return nil }
        let width = max(a.count, b.count)
        let lhs = a + Array(repeating: 0, count: width - a.count)
        let rhs = b + Array(repeating: 0, count: width - b.count)
        if lhs == rhs { return .orderedSame }
        return lhs.lexicographicallyPrecedes(rhs) ? .orderedAscending : .orderedDescending
    }

    public static func requiresForce(
        enabled: Bool,
        currentVersion: String,
        currentBuild: String,
        minVersion: String,
        minBuild: String
    ) -> Bool {
        guard enabled else { return false }
        let minVersion = minVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        let minBuild = minBuild.trimmingCharacters(in: .whitespacesAndNewlines)
        if !minVersion.isEmpty {
            guard let compared = compareVersion(currentVersion, minVersion) else { return false }
            if compared == .orderedAscending { return true }
        }
        if !minBuild.isEmpty {
            guard let floor = Int(minBuild), let build = Int(currentBuild.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                return false
            }
            if build < floor { return true }
        }
        return false
    }

    private static func parseVersion(_ value: String) -> [Int]? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy(\.isNumber), let number = Int(part) else { return nil }
            numbers.append(number)
        }
        return numbers
    }
}

public enum ForceUpgradeAPI {
    public static func check(
        bundleID: String = Bundle.main.bundleIdentifier ?? "",
        version: String = AppInfo.version,
        build: String = AppInfo.build,
        isStore: Bool = HTZEdition.isStore
    ) async throws -> ForceUpgradeStatus {
        var components = URLComponents(
            url: URL(string: "ios/upgrade", relativeTo: APIHost.personal)!.absoluteURL,
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "bundle_id", value: bundleID),
            URLQueryItem(name: "version", value: version),
            URLQueryItem(name: "build", value: build),
            URLQueryItem(name: "channel", value: isStore ? "store" : "testflight"),
        ]
        guard let url = components.url else { throw NetworkError.unknown }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false else {
            throw NetworkError.unknown
        }
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let code = object?["code"].map { "\($0)" } ?? ""
        guard code == "0" else { throw NetworkError.apiError("版本检查失败") }
        let payload = object?["data"] as? [String: Any] ?? [:]
        // 旧后端只按 Bundle 区分，不能把另一个版本的升级规则套到当前版本。
        let serverChannel = string(payload["channel"])
        if !matchesEdition(channel: serverChannel, isStore: isStore) {
            return ForceUpgradeStatus(force: false, channel: isStore ? "store" : "testflight")
        }
        let enabled = bool(payload["enabled"])
        let minVersion = string(payload["min_version"])
        let minBuild = string(payload["min_build"])
        let serverForce = bool(payload["force"])
        let localForce = ForceUpgradePolicy.requiresForce(
            enabled: enabled,
            currentVersion: version,
            currentBuild: build,
            minVersion: minVersion,
            minBuild: minBuild
        )
        let message = string(payload["message"])
        return ForceUpgradeStatus(
            force: serverForce && localForce,
            enabled: enabled,
            minVersion: minVersion,
            minBuild: minBuild,
            latestVersion: string(payload["latest_version"]),
            updateURL: URL(string: string(payload["update_url"])),
            message: message.isEmpty ? ForceUpgradePolicy.defaultMessage : message,
            channel: string(payload["channel"])
        )
    }

    static func matchesEdition(channel: String, isStore: Bool) -> Bool {
        if channel == "store" { return isStore }
        if channel == "testflight" { return !isStore }
        return true
    }

    /// 后台没填更新地址时，上架包按 Bundle 查 App Store；内部包打开 TestFlight。
    public static func resolveUpdateURL(
        preferred: URL?,
        bundleID: String = Bundle.main.bundleIdentifier ?? "",
        channel: String,
        isStore: Bool = HTZEdition.isStore
    ) async -> URL? {
        if let preferred { return preferred }
        if !isStore {
            return URL(string: "itms-beta://")
        }
        return await appStoreURL(bundleID: bundleID)
    }

    public static func appStoreURL(bundleID: String) async -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        components.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleID),
            URLQueryItem(name: "country", value: "cn"),
        ]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = object["results"] as? [[String: Any]],
              let first = results.first
        else { return nil }
        if let track = first["trackViewUrl"] as? String, let url = URL(string: track) {
            return url
        }
        if let trackId = first["trackId"] {
            return URL(string: "https://apps.apple.com/cn/app/id\(trackId)")
        }
        return nil
    }

    private static func string(_ value: Any?) -> String {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return ""
    }

    private static func bool(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.boolValue }
        if let text = value as? String { return text == "1" || text.lowercased() == "true" }
        return false
    }
}
