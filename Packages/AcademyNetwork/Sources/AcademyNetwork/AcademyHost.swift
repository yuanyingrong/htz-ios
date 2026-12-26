import Foundation
import NetworkKit

/// 十年持志 / 善本的主机和 H5。只给内部包用，上架包不链接这个模块。
public enum AcademyHost {
    /// 十年持志 API。正式包走 `https://htzclass.com/ten-years/`。
    /// Debug 优先 `HTZ_API_CHECKIN`；未设时若 `HTZ_API_MAIN` 已指到局域网主机，则自动用同一主机的 8081。
    public static var checkIn: URL {
        if let explicit = APIHost.debugOverride("HTZ_API_CHECKIN") { return explicit }
        #if DEBUG
        if let main = APIHost.debugOverride("HTZ_API_MAIN"), let host = main.host, !host.isEmpty {
            let local = host == "127.0.0.1" || host == "localhost" || host.hasPrefix("10.") || host.hasPrefix("192.168.") || host.hasPrefix("172.")
            if local, let url = URL(string: "http://\(host):8081/") { return url }
        }
        if !HTZEdition.isStore,
           let url = URL(string: "http://119.91.239.58/htz-checkin/") {
            return url
        }
        #endif
        return URL(string: "https://htzclass.com/ten-years/")!
    }
}

public enum AcademyWebPage {
    /// 十年持志打卡 H5。Debug 可用 `HTZ_H5_BASE` 指到本机 TenYeas-Vue。
    public static var tenYears: URL {
        h5Override(path: "#/tenyearsHome")
            ?? URL(string: "https://htzclass.com/shanben/#/tenyearsHome")!
    }
    public static var tenYearsGroup: URL {
        h5Override(path: "#/group")
            ?? URL(string: "https://htzclass.com/shanben/#/group")!
    }
    public static var shanben: URL {
        h5Override(path: "#/shanben/calendar")
            ?? URL(string: "https://htzclass.com/shanben/#/shanben/calendar")!
    }
    public static var shanbenCircle: URL {
        h5Override(path: "#/shanben/circle")
            ?? URL(string: "https://htzclass.com/shanben/#/shanben/circle")!
    }
    public static func checkInCircle(date: String? = nil, reportId: String? = nil) -> URL {
        let base = h5Override(path: "#/checkinCircle")
            ?? URL(string: "https://htzclass.com/shanben/#/checkinCircle")!
        var items: [URLQueryItem] = []
        if let date, !date.isEmpty { items.append(.init(name: "date", value: date)) }
        if let reportId, !reportId.isEmpty { items.append(.init(name: "reportId", value: reportId)) }
        guard !items.isEmpty, var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return base }
        var query = URLComponents()
        query.queryItems = items
        let encoded = query.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B") ?? ""
        comps.percentEncodedFragment = "/checkinCircle?" + encoded
        return comps.url ?? base
    }

    private static func h5Override(path: String) -> URL? {
        #if DEBUG
        let baseURL = APIHost.debugOverride("HTZ_H5_BASE")
            ?? (!HTZEdition.isStore ? URL(string: "http://119.91.239.58/htz/") : nil)
        guard let base = baseURL?.absoluteString, !base.isEmpty else { return nil }
        return URL(string: base.hasSuffix("/") ? base + path : base + "/" + path)
        #else
        return nil
        #endif
    }
}
