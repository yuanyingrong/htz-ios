import Foundation
import Moya

/// A feedback attachment: JPEG image bytes, or a video file on disk.
public enum FeedbackAttachment: Equatable, Sendable {
    case image(Data)
    case video(URL)

    var typeName: String {
        switch self {
        case .image: return "image"
        case .video: return "video"
        }
    }
}

public enum HTZAPI {
    case albums
    case album(id: String)
    case recommendations
    case items(sutraId: String, pageIndex: Int, pageSize: Int)
    case playedCountInc(itemId: String)
    case login(code: String)
    case loginWithUnionid(parameters: [String: Any])
    case loginWithApple(parameters: [String: Any])
    /// sutra 手机号短信登录（Debug 固定码 / 网页短信同一条链路）。
    case loginWithSms(mobile: String, code: String)
    case sendLoginSms(mobile: String)
    /// 十年持志：补登记用户（含默认模板），使打卡圈与同步能按 unionid 找到人。
    /// 参数由 `LibraryAPI.checkInEnsureParameters` 拼装；已有档会带上原昵称/头像，避免 `/save` 整档覆盖成默认名。
    case ensureCheckInUser(parameters: [String: String])
    case deleteAccount
    case cancelDeleteAccount
    case deviceSessions(token: String)
    case deleteDeviceSession(id: String, token: String)
    case deleteOtherDeviceSessions(token: String)
    case logoutCurrentDevice(token: String)
    case addUserInfo(parameters: [String: Any])
    case sutraCoverURL(sutraId: String, expireSeconds: Int?)
    case sutraItemFileURL(sutraId: String, sutraItemId: String, expireSeconds: Int?)
    case search(key: String, offset: Int, limit: Int)
    /// 只匹配音频标题。参数、分页、结果结构与 `search` 相同；服务端已按专辑+标题去重。
    case searchTitle(key: String, offset: Int, limit: Int)
    /// 模糊（语义）匹配：单页 top-N，不分页；可选排除源行所属条目。
    case searchSimilar(key: String, limit: Int, excludeItemIds: [String])
    case postListenHistory(itemId: String, position: Int)
    case listenHistories(pageIndex: Int, pageSize: Int)
    case deleteListenHistory(id: String)
    case deleteAllListenHistories
    case addFavorite(itemId: String)
    case favorites
    case deleteFavorite(id: String)
    case deleteAllFavorites
    case notifications(pageIndex: Int, pageSize: Int, token: String? = nil)
    case markNotificationsRead(ids: [String], token: String? = nil)
    case checkInNotifications(user: String, page: Int, size: Int)
    case readCheckInNotifications(user: String, ids: [String]?)
    case userInfo(unionid: String)
    case userInfoByPhone(telephone: String)
    case updateUserInfo(parameters: [String: Any])
    case sendSms(telephone: String, unionid: String)
    case secureKey(appName: String)
    case bindTelephone(telephone: String, code: String, unionid: String)
    case putUserMobile(mobile: String)
    case bindMobileUnified(mobile: String, existingUnionID: String?, token: String?)
    case feedbackAdd(parameters: [String: Any])
    case feedbackUpload(attachment: FeedbackAttachment, filename: String)
    case studyDuration(userId: String)
    case studyCompleted(userId: String)
    case reportUsage(records: [[String: Any]])
    case reportStudyCompleted(userId: String, itemIds: [String])
    case checkInUser(id: String)
    case checkInMonth(userId: String, monthDate: String)
    /// 该用户全部打卡（统计页 / 日课累计同一口径）。
    case checkInAll(userId: String)
    case checkInTemplate(id: String)
    case checkInDefaultTemplate
    case checkInReportByDate(userId: String, date: String)
    case checkInReportsByDate(date: String)
    case saveCheckInReport(fields: [String: String])
    /// 首页「我的团队」：当前用户相关团队某日打卡完成概况（十年持志 8081）。
    case groupsDailyStatus(unionId: String, date: String)
    /// 善本（sutra 主服务）：全部 POST + JSON，路径形如 `get/shanben/stats`。App 只读统计，见 `ShanbenService`；
    /// 记录、行事历、善本圈都在 H5 里。
    case shanben(path: String, parameters: [String: Any])
    case shanbenNotice(path: String, parameters: [String: Any], token: String)
}

public enum APIHost {
    /// 主服务（sutra api-server）。Debug 构建可以用环境变量 `HTZ_API_MAIN` 指到本机的后端联调；正式包里没有这条路径。
    /// 用计算属性而不是 `static let`，避免包初始化时机早于环境变量注入时读到空值。
    public static var main: URL {
        debugOverride("HTZ_API_MAIN")
            ?? URL(string: "http://app.htzchina.org:9100/")!
    }
    /// Debug 可用环境变量指到本机：`HTZ_API_SEARCH`、`HTZ_API_PERSONAL`、`HTZ_API_CHECKIN`。正式包固定线上地址。
    public static var search: URL {
        debugOverride("HTZ_API_SEARCH")
            ?? URL(string: "http://app.htzchina.org:9100/search/")!
    }
    public static var personal: URL {
        debugOverride("HTZ_API_PERSONAL")
            ?? URL(string: "http://app.htzchina.org:8082/htz-api-pyservice/api/v1/")!
    }
    /// 十年持志 API（8081）。Debug 优先 `HTZ_API_CHECKIN`；未设时若 `HTZ_API_MAIN` 已指到局域网主机，则自动用同一主机的 8081。
    public static var checkIn: URL {
        if let explicit = debugOverride("HTZ_API_CHECKIN") { return explicit }
        #if DEBUG
        if let main = debugOverride("HTZ_API_MAIN"), let host = main.host, !host.isEmpty {
            let local = host == "127.0.0.1" || host == "localhost" || host.hasPrefix("10.") || host.hasPrefix("192.168.") || host.hasPrefix("172.")
            if local, let url = URL(string: "http://\(host):8081/") { return url }
        }
        #endif
        return URL(string: "http://app.htzchina.org:8081/")!
    }

    /// Debug 默认连广州测试机。Scheme 环境变量仍可覆盖；Xcode 常把 Scheme 写回旧局域网地址，所以主机不依赖 Scheme。
    #if DEBUG
    private static let debugHostDefaults: [String: String] = [
        "HTZ_API_MAIN": "http://119.91.239.58/htz-api/",
        "HTZ_API_CHECKIN": "http://119.91.239.58/htz-checkin/",
        "HTZ_H5_BASE": "http://119.91.239.58/htz/",
    ]

    /// Debug 固定短信验证码。优先环境变量 `HTZ_SMS_DEV_CODE`；连广州测试机时默认 `123456`。
    public static var debugSmsDevCode: String? {
        if let value = ProcessInfo.processInfo.environment["HTZ_SMS_DEV_CODE"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !value.isEmpty {
            return value
        }
        if isGuangzhouTest(main) { return "123456" }
        return nil
    }
    #endif

    fileprivate static func debugOverride(_ key: String) -> URL? {
        #if DEBUG
        if let value = ProcessInfo.processInfo.environment[key], let url = URL(string: value), !isStaleLocalLabHost(url) {
            return url
        }
        if let value = debugHostDefaults[key], let url = URL(string: value) { return url }
        #endif
        return nil
    }

    /// 本机联调栈已停；Scheme 里若还留着旧局域网地址，当作无效，改走 Debug 默认（广州机）。
    #if DEBUG
    private static func isStaleLocalLabHost(_ url: URL) -> Bool {
        guard let host = url.host else { return false }
        return host == "10.255.160.19" || host == "127.0.0.1" || host == "localhost"
    }
    #endif
    public static let legacyJSON = URL(string: "http://htzshanghai.top/resources/app_json/")!
    public static let sutraOSS = "https://htz-sutra.oss-cn-shanghai.aliyuncs.com/"
}

public enum WebPage {
    public static let agreement = URL(string: "http://android.neixinchan.com/resources/agreement.html")!
    public static let privacy = URL(string: "http://android.neixinchan.com/resources/privacy.html")!
    /// 十年持志打卡 H5。Debug 可用 `HTZ_H5_BASE`（如 `http://10.255.160.19:8080/`）指到本机 TenYeas-Vue。
    /// 打卡页挂在 `/shanben/`，但必须用 **http** 打开：H5 打卡接口是 `http://…:8081`，
    /// 用 https 进页会被 WKWebView 当混合内容拦掉（旧 `/tenyears/` 也是 http）。
    public static var tenYears: URL {
        h5Override(path: "#/tenyearsHome")
            ?? URL(string: "http://app.htzchina.org/shanben/#/tenyearsHome")!
    }
    /// 十年持志「我的团队」H5（与打卡同站、同鉴权；安卓 `HTZ_TEN_YEARS_GROUP_URL`）。
    public static var tenYearsGroup: URL {
        h5Override(path: "#/group")
            ?? URL(string: "http://app.htzchina.org/shanben/#/group")!
    }
    /// 善本 H5（独立目录 `/shanben/`，不跟十年持志共用站点目录）：行事历、我的善本、善本圈都在里面。
    /// 登录靠 App 往 localStorage 写的 `htz_token`。
    /// Debug 可用 `HTZ_H5_BASE`（如 `http://10.255.160.19:8080/`）把善本指到本机 TenYeas-Vue。
    public static var shanben: URL {
        h5Override(path: "#/shanben/calendar")
            ?? URL(string: "https://app.htzchina.org/shanben/#/shanben/calendar")!
    }
    /// 善本圈 H5。
    public static var shanbenCircle: URL {
        h5Override(path: "#/shanben/circle")
            ?? URL(string: "https://app.htzchina.org/shanben/#/shanben/circle")!
    }
    /// 打卡圈 H5（可带 date / reportId 定位）。
    public static func checkInCircle(date: String? = nil, reportId: String? = nil) -> URL {
        let base = h5Override(path: "#/checkinCircle")
            ?? URL(string: "http://app.htzchina.org/shanben/#/checkinCircle")!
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
        guard let base = APIHost.debugOverride("HTZ_H5_BASE")?.absoluteString, !base.isEmpty else { return nil }
        return URL(string: base.hasSuffix("/") ? base + path : base + "/" + path)
        #else
        return nil
        #endif
    }
    public static let help = URL(string: "http://android.neixinchan.com/resources/apk/help.md")!
    public static let academy = URL(string: "https://htz.org.cn/htsy/purpose/")!
}

extension HTZAPI: TargetType {
    public var baseURL: URL {
        switch self {
        case .search, .searchTitle, .searchSimilar:
            return APIHost.search
        case .addUserInfo, .userInfo, .userInfoByPhone, .updateUserInfo, .sendSms, .secureKey, .bindTelephone, .notifications,
             .markNotificationsRead, .feedbackAdd, .feedbackUpload, .studyDuration, .studyCompleted,
             .reportUsage, .reportStudyCompleted:
            return APIHost.personal
        case .checkInNotifications, .readCheckInNotifications, .checkInUser, .checkInMonth, .checkInAll, .checkInTemplate, .checkInDefaultTemplate,
             .checkInReportByDate, .checkInReportsByDate, .saveCheckInReport, .ensureCheckInUser, .groupsDailyStatus:
            return APIHost.checkIn
        default:
            return APIHost.main
        }
    }

    public var path: String {
        switch self {
        case .albums: return "get/sutras"
        case .album: return "get/sutra"
        case .recommendations: return "get/recommendations"
        case .items: return "get/sutra/items"
        case .playedCountInc: return "put/sutra/item/playedcount/inc"
        case .login: return "post/login"
        case .loginWithUnionid: return "post/login/unionid"
        case .loginWithApple: return "post/login/apple"
        case .loginWithSms: return "post/login/sms"
        case .sendLoginSms: return "post/login/sms/send"
        case .ensureCheckInUser: return "save"
        case .deleteAccount: return "post/user/delete"
        case .cancelDeleteAccount: return "post/user/delete/cancel"
        case .deviceSessions: return "get/user/sessions"
        case .deleteDeviceSession: return "post/user/session/delete"
        case .deleteOtherDeviceSessions: return "post/user/session/delete-others"
        case .logoutCurrentDevice: return "post/logout"
        case .addUserInfo: return "userinfo/add"
        case .sutraCoverURL: return "get/sutra/cover_url"
        case .sutraItemFileURL: return "get/sutra/item/file_url"
        case .search: return "search"
        case .searchTitle: return "search_title"
        case .searchSimilar: return "similar"
        case .postListenHistory: return "post/listen/history"
        case .listenHistories: return "get/listen/histories"
        case .deleteListenHistory: return "delete/listen/history"
        case .deleteAllListenHistories: return "delete/listen/histories/all"
        case .addFavorite: return "post/favorite"
        case .favorites: return "get/favorites"
        case .deleteFavorite: return "delete/favorite"
        case .deleteAllFavorites: return "delete/favorites/all"
        case .checkInNotifications: return "getCheckinNotifications"
        case .readCheckInNotifications: return "markCheckinNotificationsRead"
        case .notifications: return "get/notifications"
        case .markNotificationsRead: return "put/user/notifications"
        case .userInfo: return "userinfo/get"
        case .userInfoByPhone: return "userinfo/getbyphone"
        case .updateUserInfo: return "userinfo/update"
        case .sendSms: return "api/telephone/getSmsCode"
        case .secureKey: return "getaksk"
        case .bindTelephone: return "api/telephone/bindTelephone"
        case .putUserMobile: return "put/user/mobile"
        case .bindMobileUnified: return "post/user/bind-mobile"
        case .feedbackAdd: return "feedback/add"
        case .feedbackUpload: return "feedback/upload"
        case .studyDuration: return "study/duration"
        case .studyCompleted: return "study/completed"
        case .reportUsage: return "usage/report/batch"
        case .reportStudyCompleted: return "study/completed/report"
        case .checkInUser: return "getById"
        case .checkInMonth: return "getReportInfoListByIdAndMonth"
        case .checkInAll: return "getReportInfoListById"
        case .checkInTemplate: return "getReportTemplateById"
        case .checkInDefaultTemplate: return "getAllDefaultTemplate2"
        case .checkInReportByDate: return "getReportInfoByUserIdAndDate"
        case .checkInReportsByDate: return "getReportInfoByDate"
        case .saveCheckInReport: return "saveReportInfo"
        case .groupsDailyStatus: return "getMyGroupsDailyStatus"
        case let .shanben(path, _), let .shanbenNotice(path, _, _): return path
        }
    }

    public var method: Moya.Method {
        switch self {
        case .checkInNotifications, .userInfo, .userInfoByPhone, .sendSms, .secureKey, .bindTelephone,
             .studyDuration, .studyCompleted, .checkInUser, .checkInMonth, .checkInAll,
             .checkInTemplate, .checkInDefaultTemplate, .checkInReportByDate, .checkInReportsByDate, .groupsDailyStatus:
            return .get
        case .playedCountInc:
            return .put
        default:
            return .post
        }
    }

    public var task: Task {
        switch self {
        case .albums:
            return json(["page_index": 0, "page_size": 500])
        case let .album(id):
            return json(["id": id])
        case let .items(sutraId, pageIndex, pageSize):
            return json(["sutra_id": sutraId, "page_index": pageIndex, "page_size": pageSize])
        case let .playedCountInc(itemId):
            return json(["id": itemId])
        case let .login(code):
            return json(LoginDeviceInfo.merge(into: ["code": code]))
        case let .loginWithSms(mobile, code):
            return json(LoginDeviceInfo.merge(into: ["mobile": mobile, "code": code]))
        case let .sendLoginSms(mobile):
            return json(["mobile": mobile])
        case let .ensureCheckInUser(parameters):
            // 只补用户档（人），不写 templateId；open=1 才会进打卡圈。
            return .requestParameters(parameters: parameters, encoding: URLEncoding.httpBody)
        case let .loginWithUnionid(parameters), let .loginWithApple(parameters):
            return json(LoginDeviceInfo.merge(into: parameters))
        case let .updateUserInfo(parameters), let .feedbackAdd(parameters), let .addUserInfo(parameters):
            return json(parameters)
        case let .deleteDeviceSession(id, _):
            return json(["session_id": id])
        case .deleteAccount, .cancelDeleteAccount, .deviceSessions, .deleteOtherDeviceSessions, .logoutCurrentDevice:
            return .requestPlain
        case let .sutraCoverURL(sutraId, expireSeconds):
            var params: [String: Any] = ["sutra_id": sutraId]
            if let expireSeconds { params["expire_seconds"] = expireSeconds }
            return json(params)
        case let .sutraItemFileURL(sutraId, sutraItemId, expireSeconds):
            var params: [String: Any] = ["sutra_id": sutraId, "sutra_item_id": sutraItemId]
            if let expireSeconds { params["expire_seconds"] = expireSeconds }
            return json(params)
        case let .search(key, offset, limit), let .searchTitle(key, offset, limit):
            return json(["key": key, "output_offset": offset, "max_outputs": limit])
        case let .searchSimilar(key, limit, excludeItemIds):
            var params: [String: Any] = ["key": key, "max_outputs": limit]
            if !excludeItemIds.isEmpty {
                params["exclude_item_ids"] = excludeItemIds
            }
            return json(params)
        case let .postListenHistory(itemId, position):
            // `position` is seconds on the device; the server stores milliseconds like Android does.
            return json(["sutra_item_id": itemId, "last_position": position * 1000])
        case let .listenHistories(pageIndex, pageSize), let .notifications(pageIndex, pageSize, _):
            return json(["page_index": pageIndex, "page_size": pageSize])
        case let .deleteListenHistory(id), let .deleteFavorite(id):
            return json(["id": id])
        case .favorites:
            return json(["page_index": 0, "page_size": 500])
        case .recommendations, .deleteAllListenHistories, .deleteAllFavorites:
            return .requestPlain
        case let .addFavorite(itemId):
            return json(["sutra_item_id": itemId])
        case let .checkInNotifications(user, page, size):
            return query(["userId": user, "page": page, "pageSize": size])
        case let .readCheckInNotifications(user, ids):
            var body: [String: Any] = ["userId": user]
            if let ids { body["ids"] = ids }
            return json(body)
        case let .markNotificationsRead(ids, _):
            // Personal server (8082) expects a raw JSON array body, same as Android
            // `PUT /put/user/notifications` — not `{"ids":[...]}`.
            let data = (try? JSONSerialization.data(withJSONObject: ids)) ?? Data("[]".utf8)
            return .requestData(data)
        case let .userInfo(unionid):
            return query(["unionid": unionid])
        case let .userInfoByPhone(telephone):
            return query(["telephone": telephone])
        case let .secureKey(appName):
            return query(["appName": appName])
        case let .sendSms(telephone, unionid):
            return query(["telephone": telephone, "unionid": unionid])
        case let .bindTelephone(telephone, code, unionid):
            return query(["telephone": telephone, "code": code, "unionid": unionid])
        case let .putUserMobile(mobile):
            return json(["mobile": mobile])
        case let .bindMobileUnified(mobile, existingUnionID, _):
            var params: [String: Any] = ["mobile": mobile]
            if let existingUnionID, !existingUnionID.isEmpty {
                params["existing_union_id"] = existingUnionID
            }
            return json(LoginDeviceInfo.merge(into: params))
        case let .feedbackUpload(attachment, filename):
            let file: MultipartFormData
            switch attachment {
            case let .image(data):
                file = MultipartFormData(provider: .data(data), name: "file", fileName: filename, mimeType: "image/jpeg")
            case let .video(url):
                let mime = url.pathExtension.lowercased() == "mov" ? "video/quicktime" : "video/mp4"
                file = MultipartFormData(provider: .file(url), name: "file", fileName: filename, mimeType: mime)
            }
            let type = MultipartFormData(provider: .data(Data(attachment.typeName.utf8)), name: "type")
            return .uploadMultipart([file, type])
        case let .studyDuration(userId), let .studyCompleted(userId):
            return query(["user_id": userId])
        case let .reportUsage(records):
            let body = (try? JSONSerialization.data(withJSONObject: records)) ?? Data("[]".utf8)
            return .requestData(body)
        case let .reportStudyCompleted(userId, itemIds):
            return json(["user_id": userId, "item_ids": itemIds])
        case let .checkInUser(id):
            return query(["id": id])
        case let .checkInMonth(userId, monthDate):
            return query(["userId": userId, "monthDate": monthDate])
        case let .checkInAll(userId):
            return query(["userId": userId])
        case let .checkInTemplate(id):
            return query(["id": id])
        case .checkInDefaultTemplate:
            return .requestPlain
        case let .checkInReportByDate(userId, date):
            return query(["userId": userId, "date": date])
        case let .checkInReportsByDate(date):
            return query(["date": date])
        case let .saveCheckInReport(fields):
            return .requestParameters(parameters: fields, encoding: URLEncoding.httpBody)
        case let .groupsDailyStatus(unionId, date):
            return query(["unionId": unionId, "date": date])
        case let .shanben(_, parameters), let .shanbenNotice(_, parameters, _):
            return json(parameters)
        }
    }

    public var headers: [String: String]? {
        var headers: [String: String] = [:]
        switch self {
        case .feedbackUpload:
            break // multipart: Moya sets the boundary itself
        case .saveCheckInReport, .ensureCheckInUser:
            headers["Content-Type"] = "application/x-www-form-urlencoded"
        default:
            headers["Content-Type"] = "application/json"
        }
        // 设备操作须使用确认时校验过的凭证，防止组装请求期间换号。
        switch self {
        case .checkInNotifications, .readCheckInNotifications:
            break // 十年持志按 unionid 查询，不向 8081 发送主服务 token。
        case let .notifications(_, _, token), let .markNotificationsRead(_, token), let .bindMobileUnified(_, _, token):
            headers["token"] = token ?? AuthManager.shared.token
        case let .shanbenNotice(_, _, token), let .deviceSessions(token), let .deleteDeviceSession(_, token),
             let .deleteOtherDeviceSessions(token), let .logoutCurrentDevice(token):
            headers["token"] = token
        default:
            headers["token"] = AuthManager.shared.token
        }
        return headers
    }

    public var sampleData: Data {
        Data()
    }

    private func json(_ parameters: [String: Any]) -> Task {
        .requestParameters(parameters: parameters, encoding: JSONEncoding.default)
    }

    private func query(_ parameters: [String: Any]) -> Task {
        .requestParameters(parameters: parameters, encoding: URLEncoding.queryString)
    }
}
