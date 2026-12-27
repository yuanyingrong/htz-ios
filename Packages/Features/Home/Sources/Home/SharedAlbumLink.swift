import Foundation
import NetworkKit

/// 微信和安卓共用的专辑链接，以及浏览器中用户主动点选的 App 入口。
public struct SharedAlbumLink: Hashable, Sendable {
    public let id: String

    public init?(url: URL, isStore: Bool = HTZEdition.isStore) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil, parts.port == nil,
              let ids = parts.queryItems?.filter({ $0.name == "id" }),
              ids.count == 1, let raw = ids.first?.value else { return nil }

        let value: String
        if parts.scheme?.lowercased() == "https",
           parts.host?.lowercased() == "htzclass.com",
           parts.path == "/resources/apk/redirect.html", raw.hasPrefix("album") {
            value = String(raw.dropFirst("album".count))
        } else if parts.scheme?.lowercased() == (isStore ? "htzstore" : "htznext"),
                  parts.host?.lowercased() == "album", parts.path.isEmpty {
            value = raw
        } else {
            return nil
        }
        guard (1...128).contains(value.utf8.count), value.allSatisfy({
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_")
        }) else { return nil }
        id = value
    }

    public func visibleAlbum(in albums: [Album]) -> Album? {
        albums.first { $0.id == id && $0.isLibraryVisible }
    }
}
