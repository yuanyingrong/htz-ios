import Foundation

// 把宽两秒、养气功课、善本同步到「十年持志」（8081 `patchReportInfo`）的全部逻辑。
//
// 放在无依赖的 Core 里，是为了 App 和小组件扩展用同一份：桌面小组件 / 控制中心点一下宽两秒，
// 扩展自己就能把当天的打卡补发出去，不必等 App 打开。这里只用 Foundation，不碰 Keychain、TCA 和 Moya
// （十年持志的接口只认 `userId`，不要 token，和 H5 一样）。

/// 十年持志里「这一天」同步前要读的东西：打卡记录上的模板、当天已有字段、前一天的宽两秒累计。
public struct CheckInContext: Equatable, Sendable {
    public var templateId: String
    public var titles: [String]
    public var existing: [String: String]
    /// 前一天已存的「宽两秒当日练习总数」。`nil` = 没取到，沿用当天已有的值，不乱写。
    public var previousKuanTotal: Int?

    public init(
        templateId: String,
        titles: [String],
        existing: [String: String],
        previousKuanTotal: Int? = nil
    ) {
        self.templateId = templateId
        self.titles = titles
        self.existing = existing
        self.previousKuanTotal = previousKuanTotal
    }
}

/// 构造合并视图。实际发送时只选取本次修改的字段。
public enum CheckInPayload {
    /// 服务端没返回模板时的兜底顺序（与十年持志默认模板 / 养气功课 + 善本一致）。
    public static let fallbackTitles = [
        "早睡", "早起", "静坐", "站桩", "宽两秒", "诵读经典", "经典学习", "七分饱", "运动", "善本"
    ]

    /// 养气功课可同步项 + 善本的默认 `report_template` id（线上 `saveTemplate` 建的那份；旧默认 `"2"` 项序不对）。
    public static let defaultTemplateId = "872"

    /// 保留 `existing` 里当天已在十年持志填好的内容，只覆盖能从 App 记录算出来的那几项。
    public static func build(
        userId: String,
        day: PracticeDay,
        waitCount: Int,
        stage: WaitStage,
        deeds: DeedDayCounts? = nil,
        share: String? = nil,
        waitGoal: Int? = nil,
        clearWait: Bool = false,
        context: CheckInContext,
        now: Date = Date()
    ) -> [String: String] {
        let writeWait = waitCount > 0 || clearWait
        let titles = context.titles.isEmpty ? fallbackTitles : context.titles
        // 兼容页面的合并预览，发送前按编辑项和实际差异筛选。
        var fields = context.existing
        fields["userId"] = userId
        // 打卡圈用 templateId 取文案。context 已按「有值跟当天 / 无值跟最近用过」选好；
        // 这里只兜底：缺省时用当天已有 → 默认养气功课+善本模板。
        // 不可在已有自定义模板时强行写默认 id，否则 H5 加项保存后再被 App 同步盖回去。
        if !context.templateId.isEmpty {
            fields["templateId"] = context.templateId
        } else if let existingTid = context.existing["templateId"], !existingTid.isEmpty {
            fields["templateId"] = existingTid
        } else {
            fields["templateId"] = defaultTemplateId
        }
        fields["date"] = day.id
        fields["createTime"] = timestampString(now)

        // 宽两秒「当日练习总数」：和 H5 一样，当天次数没到阶段目标就归零，到了就累加前一天的总数。
        if writeWait {
            let goal = waitGoal ?? stage.dailyGoal
            let recordedStage = WaitStage.allCases.first { $0.dailyGoal == goal } ?? stage
            fields["kuanLiangMiao"] = recordedStage.title
            if waitCount < goal {
                fields["kuanLiangMiaoCount"] = "0"
            } else if let previous = context.previousKuanTotal {
                fields["kuanLiangMiaoCount"] = String(previous + waitCount)
            }
        }

        // 心得体会（宽两秒页）→ `share`；每日反省（养气功课页）→ `note`。
        // 没在 App 里写过（nil）就保留十年持志里已有的；写过再清空就一起清掉。
        if let share { fields["share"] = share }
        if let reflection = day.reflection {
            fields["note"] = String(reflection.prefix(PracticeDay.reflectionLimit))
        }
        // 精气神长养：养气功课得分到 50 分自动选「得到长养」(1)；这一天过去了仍没到 50 分（但记过东西）
        // 选「没有长养」(0)。当天还没过、分数不到 50 时不动，保留已有的。
        let score = day.record(kuanCount: waitCount, kuanGoal: waitGoal ?? stage.dailyGoal).breakdown.displayTotal
        if let state = growthState(score: score, day: day, now: now) {
            fields["state"] = state
        }

        // 早睡 / 早起时间
        if let sleepAt = day.sleepAt {
            fields["zaoShuiTime"] = NoteCalendar.timeText(sleepAt)
            fields["zaoShuiTimeVisible"] = "1"
        } else {
            if let old = context.existing["zaoShuiTime"] { fields["zaoShuiTime"] = old }
            fields["zaoShuiTimeVisible"] = context.existing["zaoShuiTimeVisible"] ?? "0"
        }
        if let wakeAt = day.wakeAt {
            fields["zaoQiTime"] = NoteCalendar.timeText(wakeAt)
            fields["zaoQiTimeVisible"] = "1"
        } else {
            if let old = context.existing["zaoQiTime"] { fields["zaoQiTime"] = old }
            fields["zaoQiTimeVisible"] = context.existing["zaoQiTimeVisible"] ?? "0"
        }

        // 按模板顺序填入 value1...valueN。
        // 「七分饱」一行：早/午/晚饱腹档位拼成数字，如 7+8+9 → "789"；未记的餐位写 0。
        // App 没记过的项（分钟为 0 且用户没动过、餐位全未选、早睡早起未填）返回 nil，保留十年持志已有值，
        // 避免只点了宽两秒就把 H5 填好的静坐 / 早睡等盖成 0。用户在 App 里改过再清成 0，则写回 0。
        // 宽两秒本身始终以 App 次数为准。
        for (index, rawTitle) in titles.enumerated() {
            let key = "value\(index + 1)"
            let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !writeWait && WaitStage.allCases.contains(where: { $0.title == title }) { continue }
            let mapped: String?
            if title == "七分饱" || title.hasPrefix("七分饱") {
                mapped = dietDigits(day)
            } else {
                mapped = mappedValue(for: title, day: day, waitCount: waitCount, deeds: deeds)
            }
            if let mapped {
                fields[key] = mapped
            } else if let existingValue = context.existing[key] {
                fields[key] = existingValue
            } else {
                fields[key] = "0"
            }
        }

        // 「诵读经典」分钟在 valueN；诵读的专辑名写到独立字段 sutraRead（H5「诵读的经典」）。
        if let readTitle = day.classicReadTitle {
            fields["sutraRead"] = readTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // 「经典学习」分钟在 valueN；专辑名写到独立字段 sutraStudy（H5「学习的经典」）。
        let albumNames = day.classicStudyAlbumNames
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !albumNames.isEmpty {
            fields["sutraStudy"] = albumNames.joined(separator: "、")
        }
        return fields
    }

    /// 养气功课得分达到这个数，当天就算「精气神得到长养」。
    public static let growthScore = 50

    /// 养气功课得分达到这个数，当天就算「精进」（`state = "2"`，累乘 ×1.02；长养 ×1.01）。
    public static let advanceScore = 80

    /// 自动选的「精气神长养」：`"2"` 精进（≥80 分），`"1"` 得到长养（≥50 分），`"0"` 没有长养，`nil` = 不动。
    /// 分数掉回 80 以下时会改写回 `"1"`，不会把当天的精进留在原地。
    /// 一分都没记（score 为 0）的日子不碰：可能这天是在十年持志里填的，不能拿 App 的空记录去覆盖。
    public static func growthState(score: Int, day: PracticeDay, now: Date) -> String? {
        if score >= advanceScore { return "2" }
        if score >= growthScore { return "1" }
        let dayIsOver = now >= NoteCalendar.endOfDay(day.dayStart)
        if dayIsOver, score > 0 { return "0" }
        return nil
    }

    /// 这份表单里有没有任何一项是「真的记过」的。全是 0 / 空、当天在十年持志也没有记录时，不去凭空建一条空打卡。
    public static func hasContent(_ fields: [String: String], titleCount: Int) -> Bool {
        for index in 1...max(titleCount, 1) {
            let value = (fields["value\(index)"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty, value != "0" { return true }
        }
        return ["sutraRead", "sutraStudy", "note", "share"].contains { !(fields[$0] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private static func mappedValue(
        for title: String, day: PracticeDay, waitCount: Int, deeds: DeedDayCounts?
    ) -> String? {
        switch title {
        case "静坐", "禅坐", "打坐":
            return twoSegmentValue(day.zuoFirstMinutes, day.zuoSecondMinutes, touched: day.hasTouched(.zuo))
        case "站桩":
            return twoSegmentValue(day.zhanFirstMinutes, day.zhanSecondMinutes, touched: day.hasTouched(.zhan))
        case "宽两秒", "成人成己", "大小先后":
            return "\(max(0, waitCount))"
        case "诵读经典", "读经典":
            return minutesValue(day.classicMinutes, touched: day.hasTouched(.classic))
        case "经典学习":
            // 收听时长自动填入，用户不能在页上清零；0 仍当没取到，保留 H5。
            return minutesValue(day.classicStudyMinutes)
        case "早睡":
            // 没在 App 填过睡觉时间 → 不动 H5；填过再按是否 22:00 前睡写成 1/0。
            guard day.sleepAt != nil else { return nil }
            return RestClock.didEarlySleep(day.sleepAt) ? "1" : "0"
        case "早起":
            guard day.wakeAt != nil else { return nil }
            return RestClock.didEarlyWake(day.wakeAt) ? "1" : "0"
        case "运动":
            return minutesValue(day.moveMinutes, touched: day.hasTouched(.move))
        // 善本条数取自服务端；取不到（nil）就不动，保留十年持志里已有的值。
        case "善本":
            return deeds.map { "\(max(0, $0.total))" }
        default:
            return nil
        }
    }

    /// 早/午/晚 → 「789」这种三位数字；七分=7、八分=8、九分=9，未记餐位=0。
    /// 三餐都未记时返回 `nil`，同步时保留十年持志已有值（和善本一样）。
    public static func dietDigits(_ day: PracticeDay) -> String? {
        let meals = [day.breakfast, day.lunch, day.dinner]
        if meals.allSatisfy({ $0 == .unset }) { return nil }
        return meals.map(dietDigit(for:)).joined()
    }

    private static func dietDigit(for meal: MealFullness) -> String {
        switch meal {
        case .unset: return "0"
        case .seven: return "7"
        case .eight: return "8"
        case .ninePlus: return "9"
        }
    }

    /// 两段分钟；两段都是 0 且用户没动过 → `nil` 保留 H5；动过再清零 → 写 `"0"`。
    private static func twoSegmentValue(_ first: Double, _ second: Double, touched: Bool) -> String? {
        let a = Int(max(0, first).rounded())
        let b = Int(max(0, second).rounded())
        if a == 0 && b == 0 { return touched ? "0" : nil }
        return b > 0 ? "\(a)+\(b)" : "\(a)"
    }

    private static func minutesValue(_ minutes: Double, touched: Bool = false) -> String? {
        let n = Int(max(0, minutes).rounded())
        if n == 0 { return touched ? "0" : nil }
        return "\(n)"
    }

    private static func timestampString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = NoteCalendar.calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }
}

public enum CheckInSyncError: Error, Equatable, LocalizedError, Sendable {
    case signedOut
    case http(Int)
    case deedsUnavailable
    case invalidReport
    case badTemplate
    case saveRejected(String)

    public var errorDescription: String? {
        switch self {
        case .signedOut: return "请先登录"
        case let .http(code): return "十年持志服务暂时不可用（\(code)）"
        case .deedsUnavailable: return "善本条数暂时取不到，稍后补发"
        case .invalidReport: return "打卡记录格式异常，已暂停保存"
        case .badTemplate: return "没取到你的打卡模板，稍后重试"
        case let .saveRejected(detail):
            let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "十年持志保存失败" : "十年持志保存失败：\(trimmed)"
        }
    }
}

/// 十年持志（8081）的最小客户端：只有同步用得到的那几个接口。
public struct CheckInRemote: Sendable {
    public var baseURL: URL
    private let session: URLSession

    public init(
        baseURL: URL = QuickNotesShared.checkInBaseURL,
        timeout: TimeInterval = 10,
        protocolClasses: [AnyClass]? = nil
    ) {
        self.baseURL = baseURL
        let configuration = URLSessionConfiguration.ephemeral
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout * 2
        self.session = URLSession(configuration: configuration)
    }

    /// 拼路径时强制保留 base 的 path 前缀（如 `/htz-checkin/`），避免无尾斜杠时被 `appendingPathComponent` 吃掉。
    private func endpoint(_ path: String) -> URL {
        var base = baseURL.absoluteString
        if !base.hasSuffix("/") { base += "/" }
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return URL(string: base + trimmed) ?? baseURL.appendingPathComponent(trimmed)
    }

    private func get(_ path: String, _ query: [String: String]) async throws -> Data {
        var components = URLComponents(url: endpoint(path), resolvingAgainstBaseURL: false)
        components?.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components?.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.setValue("HTZNext-CheckIn/1", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw CheckInSyncError.http(http.statusCode)
        }
        return data
    }

    public func save(fields: [String: String]) async throws {
        var request = URLRequest(url: endpoint("patchReportInfo"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("HTZNext-CheckIn/1", forHTTPHeaderField: "User-Agent")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        request.httpBody = fields
            .sorted { $0.key < $1.key }
            .map { key, value in
                let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
                let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
                return "\(k)=\(v)"
            }
            .joined(separator: "&")
            .data(using: .utf8)
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw CheckInSyncError.http(http.statusCode)
        }
        let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            ?? ""
        guard text == "success" else {
            throw CheckInSyncError.saveRejected(String(text.prefix(80)))
        }
    }

    /// 读取这一天要用的模板、已有记录和前一天的累计。
    /// 模板只认打卡记录（当天 → 本月最近）和默认 `872`，不读用户档 `templateId`。
    /// 取不到当天已有记录时直接抛错，避免按错误的模板写入。
    public func context(userId: String, day: Date) async throws -> CheckInContext {
        let date = NoteCalendar.dayKey(day)
        let previousDate = NoteCalendar.calendar.date(byAdding: .day, value: -1, to: day)
            .map(NoteCalendar.dayKey)
        let monthPrefix = Self.monthPrefix(from: date)

        async let reportData = get("getReportInfoByUserIdAndDate", ["userId": userId, "date": date])
        async let monthData = try? get(
            "getReportInfoListByIdAndMonth",
            ["userId": userId, "monthDate": monthPrefix]
        )
        async let previous = previousTotal(userId: userId, date: previousDate)

        let existing = try Self.reportFields(try await reportData, date: date)

        let reportTemplateId = existing["templateId"] ?? ""
        let monthTemplateId = Self.latestTemplateId(fromMonthData: await monthData)
        // 有打卡值跟当天模板；无打卡值跟本月最近一条。不再读用户档。
        let candidates = Self.templateCandidates(
            reportTemplateId: reportTemplateId,
            monthTemplateId: monthTemplateId,
            dayHasValues: Self.hasReportValues(existing)
        )
        var templateId = ""
        var titles: [String] = []
        for candidate in candidates {
            let loaded = Self.titles(from: try? await get("getReportTemplateById", ["id": candidate]))
            if !loaded.isEmpty {
                templateId = candidate
                titles = loaded
                break
            }
        }
        if titles.isEmpty {
            let hadNamedTemplate = !candidates.isEmpty
            // 挂过模板却一个都取不到：不退默认，免得写进错位格子。
            if hadNamedTemplate { throw CheckInSyncError.badTemplate }
            let defaultId = CheckInPayload.defaultTemplateId
            titles = Self.titles(from: try? await get("getReportTemplateById", ["id": defaultId]))
            if titles.isEmpty {
                titles = Self.titles(from: try? await get("getAllDefaultTemplate2", [:]))
            }
            if titles.isEmpty { titles = CheckInPayload.fallbackTitles }
            if titles.isEmpty { throw CheckInSyncError.badTemplate }
            templateId = defaultId
        }
        return CheckInContext(
            templateId: templateId,
            titles: titles,
            existing: existing,
            previousKuanTotal: await previous
        )
    }

    /// 前一天已存的宽两秒总数：没有记录 = 0；请求失败 = nil（不知道，别乱写）。
    private func previousTotal(userId: String, date: String?) async -> Int? {
        guard let date else { return nil }
        guard let data = try? await get("getReportInfoByUserIdAndDate", ["userId": userId, "date": date]) else {
            return nil
        }
        guard let fields = try? Self.reportFields(data, date: date) else { return nil }
        guard let raw = fields["kuanLiangMiaoCount"], let value = Int(raw.trimmingCharacters(in: .whitespaces)), value >= 0 else {
            return 0
        }
        return value
    }

    // MARK: Template pick

    /// 对齐 H5 `hasReportValues`：value1…20 里只要出现过字段（含 `"0"` / 空串）就算有打卡值。
    static func hasReportValues(_ existing: [String: String]) -> Bool {
        for index in 1...20 where existing["value\(index)"] != nil {
            return true
        }
        return false
    }

    /// `yyyy-MM-dd` → `yyyy-MM-`，给 `getReportInfoListByIdAndMonth` 用。
    static func monthPrefix(from dayKey: String) -> String {
        let parts = dayKey.split(separator: "-")
        guard parts.count >= 2 else { return dayKey }
        return "\(parts[0])-\(parts[1])-"
    }

    /// 本月记录里日期最新且带 templateId 的那条（对齐 H5 `initReportTemplateId`）。
    static func latestTemplateId(fromMonthData data: Data?) -> String {
        guard let data, let raw = try? JSONSerialization.jsonObject(with: data) else { return "" }
        let rows: [[String: Any]]
        if let array = raw as? [[String: Any]] {
            rows = array
        } else if let dict = raw as? [String: Any], let array = dict["data"] as? [[String: Any]] {
            rows = array
        } else {
            return ""
        }
        var bestDate = ""
        var bestId = ""
        for row in rows {
            let fields = stringFields(row)
            let tid = (fields["templateId"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tid.isEmpty else { continue }
            let date = fields["date"] ?? ""
            if date >= bestDate {
                bestDate = date
                bestId = tid
            }
        }
        return bestId
    }

    /// 候选顺序：有打卡值必须先当天（避免 valueN 错位）；无打卡值先本月最近用过的。不包含用户档。
    static func templateCandidates(
        reportTemplateId: String,
        monthTemplateId: String,
        dayHasValues: Bool
    ) -> [String] {
        let ordered = dayHasValues
            ? [reportTemplateId, monthTemplateId]
            : [monthTemplateId, reportTemplateId]
        var seen = Set<String>()
        var result: [String] = []
        for raw in ordered {
            let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, seen.insert(id).inserted else { continue }
            result.append(id)
        }
        return result
    }

    // MARK: Parsing

    /// 后端有时直接给对象，有时包一层 `data`（对象或 JSON 字符串）；没有记录时是空串 / null。
    // Java 未找到当天记录时返回空响应。对非空响应要求能识别为打卡，避免整条覆盖。
    static func reportFields(_ data: Data, date: String) throws -> [String: String] {
        if data.isEmpty { return [:] }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["error"] == nil, json["success"] as? Bool != false,
              json["code"] == nil || ["0", "200"].contains(text(json["code"]))
        else { throw CheckInSyncError.invalidReport }
        let fields = stringFields(unwrap(json))
        guard fields["date"].map({ $0 == date }) ?? true,
              fields["error"] == nil, fields["code"] == nil,
              hasReportValues(fields) || ["date", "templateId", "kuanLiangMiaoCount", "note", "share"]
                .contains(where: { fields[$0] != nil })
        else { throw CheckInSyncError.invalidReport }
        return fields
    }

    static func object(from data: Data?) -> [String: Any] {
        guard let data, !data.isEmpty,
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return unwrap(raw)
    }

    private static func unwrap(_ json: [String: Any]) -> [String: Any] {
        if let object = json["data"] as? [String: Any] { return object }
        if let text = json["data"] as? String,
           let data = text.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return object
        }
        return json
    }

    static func stringFields(_ object: [String: Any]) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in object {
            if let string = value as? String {
                result[key] = string
            } else if let number = value as? NSNumber {
                result[key] = number.stringValue
            }
        }
        return result
    }

    private static func text(_ value: Any?) -> String {
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return ""
    }

    /// 模板返回字符串数组 `["静坐_分钟", …]`；默认模板可能是 `[{template: "静坐_分钟"}]` 或包了一层 `data`。
    static func titles(from data: Data?) -> [String] {
        guard let data, let raw = try? JSONSerialization.jsonObject(with: data) else { return [] }
        func first(_ template: String) -> String? {
            let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
            // 线上模板常把未用槽位存成 "" 或 "_"；空标题不能占 valueN，否则和 H5 有效项错位。
            guard !trimmed.isEmpty, trimmed != "_" else { return nil }
            let head = trimmed.split(separator: "_", maxSplits: 1, omittingEmptySubsequences: false)
                .first
                .map(String.init)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !head.isEmpty else { return nil }
            return head
        }
        if let strings = raw as? [String] {
            return strings.compactMap(first)
        }
        var rows: [[String: Any]] = []
        if let array = raw as? [[String: Any]] {
            rows = array
        } else if let dict = raw as? [String: Any] {
            if let array = dict["data"] as? [[String: Any]] {
                rows = array
            } else if let strings = dict["data"] as? [String] {
                return strings.compactMap(first)
            }
        }
        return rows.compactMap { row in
            if let template = row["template"] as? String, let head = first(template) { return head }
            if let title = row["title"] as? String, !title.isEmpty {
                return title.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return nil
        }
    }
}

public enum CheckInSync {
    // MARK: 开关与待补发（App 和小组件共用，存在 App Group）

    private static func enabledKey(_ account: String) -> String { "quicknotes.checkin.autosync.\(account)" }
    private static func dirtyKey(_ account: String) -> String { "quicknotes.checkin.dirty.\(account)" }

    /// 开关变了（系统设置里点的）。App 这边收到就把今天发一次。
    public static let enabledDidChange = Notification.Name("quicknotes.checkin.enabledDidChange")

    /// 记录变了就自动同步到十年持志。开关在「系统设置」里，**默认开**；关着时宽两秒、养气功课、善本都不发，
    /// 小组件点一下也只记在本机。
    public static func isEnabled(account: String? = QuickNotesShared.account) -> Bool {
        guard let account, !account.isEmpty else { return false }
        let defaults = QuickNotesShared.defaults
        if let stored = defaults.object(forKey: enabledKey(account)) as? Bool { return stored }
        // 旧版开关存在 App 自己的 UserDefaults 里。
        if let legacy = UserDefaults.standard.object(forKey: "quicknotes.practice.autosync_checkin.\(account)") as? Bool {
            return legacy
        }
        return true
    }

    public static func setEnabled(_ enabled: Bool, account: String? = QuickNotesShared.account) {
        guard let account, !account.isEmpty else { return }
        QuickNotesShared.defaults.set(enabled, forKey: enabledKey(account))
        NotificationCenter.default.post(name: enabledDidChange, object: nil)
    }

    private static func pending(_ account: String) -> [PendingCheckIn] {
        // 旧版只有日期。迁移时只补缺项，避免把已在 H5 更新的内容回滚。
        let defaults = QuickNotesShared.defaults
        let key = dirtyKey(account)
        let legacy = defaults.stringArray(forKey: key) ?? []
        let store = PendingCheckIn.store(account)
        if !legacy.isEmpty {
            for day in legacy { PendingCheckIn.enqueue(day, [.backfill, .deeds, .growth], account: account) }
            if Set(legacy).isSubset(of: Set(store.all().map(\.id))) { defaults.removeObject(forKey: key) }
        }
        return store.all().sorted { $0.id < $1.id }
    }

    public static func dirtyDays(account: String? = QuickNotesShared.account) -> [String] {
        guard let account, !account.isEmpty else { return [] }
        return pending(account).map(\.id)
    }

    public static func markDirty(_ day: Date, account: String? = QuickNotesShared.account,
                                 fields: Set<CheckInField> = [.backfill, .deeds, .growth]) {
        guard let account, !account.isEmpty else { return }
        PendingCheckIn.enqueue(NoteCalendar.dayKey(day), fields, account: account)
    }

    static func markSettled(_ day: Date, account: String) {
        if let job = pending(account).first(where: { $0.id == NoteCalendar.dayKey(day) }) {
            job.acknowledge(job.fields, account: account)
        }
    }

    // MARK: 同步

    private static func finalizedKey(_ account: String) -> String { "quicknotes.checkin.finalized.\(account)" }

    /// 已经「收尾」到哪一天（`yyyy-MM-dd`）。一天过去后要再发一次，让「精气神长养」按当天最终得分定下来。
    public static func finalizedThrough(account: String?) -> String? {
        guard let account, !account.isEmpty else { return nil }
        return QuickNotesShared.defaults.string(forKey: finalizedKey(account))
    }

    /// 还没收尾的、已经过去的日子（最多往前 7 天，不含今天）。
    /// 第一次用（没有记号）把这 7 天都收一遍，避免更早几天永远补不上「精气神长养」。
    static func daysToFinalize(now: Date, account: String) -> [Date] {
        let finalized = finalizedThrough(account: account)
        var days: [Date] = []
        for offset in 1...7 {
            guard let day = NoteCalendar.calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            let key = NoteCalendar.dayKey(day)
            if let finalized {
                if key > finalized { days.append(day) }
            } else {
                days.append(day)
            }
        }
        return days
    }

    /// 有没有要补发的（失败留下的待发，或过去的日子还没收尾）。回到前台时用它决定要不要发。
    public static func needsFlush(now: Date = Date(), account: String? = QuickNotesShared.account) -> Bool {
        guard let account, !account.isEmpty, isEnabled(account: account) else { return false }
        return !dirtyDays(account: account).isEmpty || !daysToFinalize(now: now, account: account).isEmpty
    }

    /// 小组件没有善本凭证，只处理当日宽两秒，不确认 App 的其他待发项。
    @discardableResult
    public static func flush(
        now: Date = Date(),
        account: String? = QuickNotesShared.account,
        remote: CheckInRemote = CheckInRemote(),
        markToday: Bool = true,
        widget: Bool = false
    ) async throws -> Bool {
        guard let account, !account.isEmpty, isEnabled(account: account) else { return false }
        guard QuickNotesShared.account == account else { throw CheckInSyncError.signedOut }
        if markToday { markDirty(now, account: account, fields: widget ? [.wait, .growth] : [.backfill, .deeds, .growth]) }
        let past = widget ? [] : daysToFinalize(now: now, account: account)
        for day in past { markDirty(day, account: account, fields: [.deeds, .growth]) }
        let jobs = pending(account)
        // 日期已进入持久队列，单日失败留在队列里，不再阻塞其他日期。
        let keys = Set(jobs.map(\.id))
        if let newest = past.map(NoteCalendar.dayKey).max(), past.allSatisfy({ keys.contains(NoteCalendar.dayKey($0)) }) {
            QuickNotesShared.defaults.set(newest, forKey: finalizedKey(account))
        }
        var failure: Error?
        var sentAny = false
        for job in jobs {
            try checkSession(account)
            if widget && job.id != NoteCalendar.dayKey(now) { continue }
            guard let day = date(fromKey: job.id) else { continue }
            var fields = widget ? job.fields.intersection([.wait, .growth]) : job.fields
            let deeds = fields.contains(.deeds) ? await DeedCountsSource.counts(on: day, account: account) : nil
            try checkSession(account)
            if fields.contains(.deeds), deeds == nil {
                fields.remove(.deeds)
                failure = CheckInSyncError.deedsUnavailable
            }
            guard !fields.isEmpty else { continue }
            do {
                let sent = try await syncStored(day: day, now: now, account: account, remote: remote,
                                                fields: fields, deeds: deeds)
                sentAny = sentAny || sent
                job.acknowledge(fields, account: account)
            } catch is CancellationError { throw CancellationError() }
            catch CheckInSyncError.signedOut { throw CheckInSyncError.signedOut }
            catch { failure = error }
        }
        if let failure { throw failure }
        return sentAny
    }

    private static func checkSession(_ account: String) throws {
        try Task.checkCancellation()
        guard QuickNotesShared.account == account else { throw CheckInSyncError.signedOut }
        guard isEnabled(account: account) else { throw CancellationError() }
    }

    // 只有明确撤销过的日期才允许用本地零次覆盖远端。成功保存后清除标记。
    public static func markWaitUndo(day: Date, account: String) {
        QuickNotesShared.defaults.set(true, forKey: undoKey(day, account))
    }

    private static func undoKey(_ day: Date, _ account: String) -> String {
        "quicknotes.wait.undo.\(account).\(NoteCalendar.dayKey(day))"
    }

    /// 同步某一天，数据取自共享的记录文件（和页面、小组件看到的是同一份）。
    /// 返回 `true` = 发了；`false` = 这天什么都没记过、十年持志上也没有记录，没必要建一条空打卡。
    @discardableResult
    public static func sync(
        day: Date,
        now: Date = Date(),
        account: String? = QuickNotesShared.account,
        remote: CheckInRemote = CheckInRemote()
    ) async throws -> Bool {
        guard let account, !account.isEmpty else { throw CheckInSyncError.signedOut }
        try checkSession(account)
        let result = await DeedCountsSource.counts(on: day, account: account)
        try checkSession(account)
        guard let deeds = result else { throw CheckInSyncError.deedsUnavailable }
        return try await syncStored(day: day, now: now, account: account, remote: remote,
                                    fields: [.backfill, .deeds, .growth], deeds: deeds)
    }

    private static func syncStored(day: Date, now: Date, account: String, remote: CheckInRemote,
                                   fields: Set<CheckInField>, deeds: DeedDayCounts?) async throws -> Bool {
        guard QuickNotesShared.account == account else { throw CheckInSyncError.signedOut }
        let practice = RecordStore<PracticeDay>(name: "practice", account: { account }).all()
            .first { $0.id == NoteCalendar.dayKey(day) } ?? PracticeDay(dayStart: day)
        let entries = RecordStore<WaitEntry>(name: "wait", account: { account }).all()
            .filter { NoteCalendar.isSameDay($0.occurredAt, day) }
        let current = QuickNotesShared.stage(for: account) ?? .wide
        let stage = NoteCalendar.isSameDay(day, now) ? current
            : (entries.max(by: { $0.occurredAt < $1.occurredAt })?.stage ?? current)
        let notes = RecordStore<WaitNote>(name: WaitNotes.storeName, account: { account })
        let undo = undoKey(day, account)
        let clear = entries.isEmpty && QuickNotesShared.defaults.bool(forKey: undo)
        let sent = try await sync(
            day: practice, waitCount: entries.count, stage: stage, deeds: deeds,
            share: WaitNotes.text(on: day, in: notes), now: now, account: account,
            remote: remote, clearWait: clear, requireCurrentAccount: true, changes: fields
        )
        if clear && fields.contains(.wait) { QuickNotesShared.defaults.removeObject(forKey: undo) }
        return sent
    }

    /// 用调用方给的数据同步（页面里刚改的内容优先）。
    @discardableResult
    public static func sync(
        day: PracticeDay,
        waitCount: Int,
        stage: WaitStage,
        deeds: DeedDayCounts? = nil,
        share: String? = nil,
        waitGoal: Int? = nil,
        now: Date = Date(),
        account: String,
        remote: CheckInRemote = CheckInRemote(),
        clearWait: Bool = false,
        requireCurrentAccount: Bool = false,
        changes: Set<CheckInField>? = nil
    ) async throws -> Bool {
        func checkBeforeSending() throws {
            if requireCurrentAccount { try checkSession(account) }
            else { try Task.checkCancellation() }
        }
        try checkBeforeSending()
        let context = try await remote.context(userId: account, day: day.dayStart)
        var fields = CheckInPayload.build(
            userId: account, day: day, waitCount: waitCount, stage: stage,
            deeds: deeds, share: share, waitGoal: waitGoal, clearWait: clearWait, context: context, now: now
        )
        try checkBeforeSending()
        var touched = changes ?? CheckInField.changes(from: nil, to: day)
        if changes == nil {
            if waitCount > 0 || clearWait { touched.insert(.wait) }
            if share != nil { touched.insert(.share) }
            if deeds != nil { touched.insert(.deeds) }
        }
        let titles = context.titles.isEmpty ? CheckInPayload.fallbackTitles : context.titles
        // 只有显式编辑后清空，才清掉旧值。补发和首次启用时保留网页填写的内容。
        var cleared = Set<CheckInField>()
        if touched.contains(.sleep), day.sleepAt == nil {
            fields["zaoShuiTime"] = ""
            fields["zaoShuiTimeVisible"] = "0"
            cleared.insert(.sleep)
        }
        if touched.contains(.wake), day.wakeAt == nil {
            fields["zaoQiTime"] = ""
            fields["zaoQiTimeVisible"] = "0"
            cleared.insert(.wake)
        }
        if touched.contains(.diet), CheckInPayload.dietDigits(day) == nil { cleared.insert(.diet) }
        var patch: [String: String] = [:]
        func include(_ key: String, group: CheckInField) {
            guard let value = fields[key], value != context.existing[key] else { return }
            let fill = touched.contains(.backfill) && context.existing[key] == nil
                && !value.isEmpty && value != "0" && group != .deeds && group != .growth
            if touched.contains(group) || fill { patch[key] = value }
        }
        for field in CheckInField.allCases {
            for key in field.columns { include(key, group: field) }
        }
        for (i, title) in titles.prefix(20).enumerated() {
            guard let group = CheckInField.slot(title) else { continue }
            if group == .deeds && deeds == nil { continue }
            let key = "value\(i + 1)"
            if cleared.contains(group) { fields[key] = "0" }
            include(key, group: group)
        }
        guard !patch.isEmpty else { return false }
        if context.existing.isEmpty && !CheckInPayload.hasContent(patch, titleCount: titles.count) { return false }
        patch["userId"] = account
        patch["date"] = day.id
        patch["templateId"] = fields["templateId"]
        patch["expectedTemplateId"] = context.existing["templateId"] ?? ""
        patch["createTime"] = fields["createTime"]
        try checkBeforeSending()
        try await remote.save(fields: patch)
        return true
    }

    public static func date(fromKey key: String) -> Date? {
        guard key.utf8.count == 10 else { return nil }
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let result = NoteCalendar.date(year: parts[0], month: parts[1], day: parts[2])
        return NoteCalendar.dayKey(result) == key ? result : nil
    }
}
