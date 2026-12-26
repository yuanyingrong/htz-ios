import Foundation

/// Tiny deploy fingerprint for in-app H5 (`version.json` next to `index.html`).
/// App compares it with the last seen value: same → keep HTTP cache; different →
/// load `index.html?v=…` ignoring local cache so the new hashed JS/CSS are picked up.
enum HTZWebVersion {
    struct Resolved: Sendable {
        var url: URL
        var cachePolicy: URLRequest.CachePolicy
    }

    private static let defaultsPrefix = "htz.web.version."

    static func resolve(_ pageURL: URL) async -> Resolved {
        let scheme = pageURL.scheme?.lowercased() ?? ""
        guard scheme == "http" || scheme == "https" else {
            return Resolved(url: pageURL, cachePolicy: .useProtocolCachePolicy)
        }
        guard let versionURL = versionURL(for: pageURL) else {
            return Resolved(url: pageURL, cachePolicy: .useProtocolCachePolicy)
        }

        var request = URLRequest(url: versionURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard
                let http = response as? HTTPURLResponse,
                (200..<300).contains(http.statusCode),
                let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                let version = object["version"] as? String,
                !version.isEmpty
            else {
                return Resolved(url: pageURL, cachePolicy: .useProtocolCachePolicy)
            }

            let key = defaultsPrefix + cacheKey(for: versionURL)
            let previous = UserDefaults.standard.string(forKey: key)
            let busted = withVersionQuery(pageURL, version: version)
            if previous != version {
                UserDefaults.standard.set(version, forKey: key)
                return Resolved(url: busted, cachePolicy: .reloadIgnoringLocalCacheData)
            }
            return Resolved(url: busted, cachePolicy: .useProtocolCachePolicy)
        } catch {
            return Resolved(url: pageURL, cachePolicy: .useProtocolCachePolicy)
        }
    }

    /// `http://host/htz/#/shanben` → `http://host/htz/version.json`
    static func versionURL(for pageURL: URL) -> URL? {
        guard var components = URLComponents(url: pageURL, resolvingAgainstBaseURL: false) else { return nil }
        components.fragment = nil
        components.query = nil
        var path = components.path
        if path.isEmpty { path = "/" }
        if !path.hasSuffix("/") {
            if path.split(separator: "/").last?.contains(".") == true {
                path = (path as NSString).deletingLastPathComponent
            }
            if !path.hasSuffix("/") { path += "/" }
        }
        components.path = path + "version.json"
        return components.url
    }

    static func withVersionQuery(_ pageURL: URL, version: String) -> URL {
        guard var components = URLComponents(url: pageURL, resolvingAgainstBaseURL: false) else { return pageURL }
        var items = (components.queryItems ?? []).filter { $0.name != "v" }
        items.append(URLQueryItem(name: "v", value: version))
        components.queryItems = items
        return components.url ?? pageURL
    }

    private static func cacheKey(for versionURL: URL) -> String {
        "\(versionURL.host ?? "")\(versionURL.path)"
    }
}
