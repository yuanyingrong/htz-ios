import Foundation
import Moya
import NetworkKit

public enum AcademyAPI {
    /// 十年持志：补登记用户（含默认模板），使打卡圈与同步能按 unionid 找到人。
    case ensureCheckInUser(parameters: [String: String])
    case checkInNotifications(user: String, page: Int, size: Int)
    case readCheckInNotifications(user: String, ids: [String]?)
    case checkInUser(id: String)
    case checkInMonth(userId: String, monthDate: String)
    case checkInAll(userId: String)
    case checkInTemplate(id: String)
    case checkInDefaultTemplate
    case checkInReportByDate(userId: String, date: String)
    case checkInReportsByDate(date: String)
    case saveCheckInReport(fields: [String: String])
    case groupsDailyStatus(unionId: String, date: String)
    /// 善本（sutra 主服务）：全部 POST + JSON。
    case shanben(path: String, parameters: [String: Any])
    case shanbenNotice(path: String, parameters: [String: Any], token: String)
}

extension AcademyAPI: TargetType {
    public var baseURL: URL {
        switch self {
        case .shanben, .shanbenNotice:
            return APIHost.main
        default:
            return AcademyHost.checkIn
        }
    }

    public var path: String {
        switch self {
        case .ensureCheckInUser: return "save"
        case .checkInNotifications: return "getCheckinNotifications"
        case .readCheckInNotifications: return "markCheckinNotificationsRead"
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
        case .checkInNotifications, .checkInUser, .checkInMonth, .checkInAll,
             .checkInTemplate, .checkInDefaultTemplate, .checkInReportByDate, .checkInReportsByDate, .groupsDailyStatus:
            return .get
        default:
            return .post
        }
    }

    public var task: Task {
        switch self {
        case let .ensureCheckInUser(parameters):
            return .requestParameters(parameters: parameters, encoding: URLEncoding.httpBody)
        case let .checkInNotifications(user, page, size):
            return query(["userId": user, "page": page, "pageSize": size])
        case let .readCheckInNotifications(user, ids):
            var body: [String: Any] = ["userId": user]
            if let ids { body["ids"] = ids }
            return json(body)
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
        case .saveCheckInReport, .ensureCheckInUser:
            headers["Content-Type"] = "application/x-www-form-urlencoded"
        default:
            headers["Content-Type"] = "application/json"
        }
        switch self {
        case .checkInNotifications, .readCheckInNotifications:
            break
        case let .shanbenNotice(_, _, token):
            headers["token"] = token
        default:
            headers["token"] = AuthManager.shared.token
        }
        return headers
    }

    public var sampleData: Data { Data() }

    private func json(_ parameters: [String: Any]) -> Task {
        .requestParameters(parameters: parameters, encoding: JSONEncoding.default)
    }

    private func query(_ parameters: [String: Any]) -> Task {
        .requestParameters(parameters: parameters, encoding: URLEncoding.queryString)
    }
}
