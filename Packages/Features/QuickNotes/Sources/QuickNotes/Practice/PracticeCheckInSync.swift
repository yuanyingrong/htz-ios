import ComposableArchitecture
import Foundation
import NetworkKit
import QuickNotesCore

/// 把当日「养气功课」数据映射并提交到「十年持志」（8081 `/saveReportInfo`）。
public enum PracticeCheckInSync {
    /// 服务端没返回模板时的兜底顺序（与十年持志默认模板一致）。
    public static let fallbackTitles = [
        "静坐", "站桩", "诵读经典", "经典学习", "宽两秒", "早睡", "早起", "运动"
    ]

    /// 生成 `POST /saveReportInfo` 表单字段。保留 `existing` 里当天已在十年持志填好的内容。
    public static func buildPayload(
        userId: String,
        day: PracticeDay,
        waitCount: Int,
        stage: WaitStage,
        context: LibraryAPI.CheckInSyncContext,
        now: Date = Date()
    ) -> [String: String] {
        let titles = context.titles.isEmpty ? fallbackTitles : context.titles
        var fields: [String: String] = [:]

        // 后端 `saveReportInfo` 是整条覆盖保存：没提交的字段会被清空。所以先把当天已有的全部字段原样带上，
        // 再只覆盖养气功课对应的那几项（包括超出模板项数的 value21… 等）。
        for (key, value) in context.existing {
            fields[key] = value
        }
        fields["userId"] = userId
        fields["templateId"] = context.templateId
        fields["date"] = day.id
        fields["kuanLiangMiao"] = stage.title
        fields["createTime"] = timestampString(now)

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

        // 按模板顺序填入 value1...valueN
        for (index, rawTitle) in titles.enumerated() {
            let key = "value\(index + 1)"
            let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if let mapped = mappedValue(for: title, day: day, waitCount: waitCount) {
                fields[key] = mapped
            } else if let existingValue = context.existing[key] {
                fields[key] = existingValue
            } else {
                fields[key] = "0"
            }
        }
        return fields
    }

    private static func mappedValue(for title: String, day: PracticeDay, waitCount: Int) -> String? {
        switch title {
        case "静坐", "禅坐", "打坐":
            return twoSegmentValue(day.zuoFirstMinutes, day.zuoSecondMinutes)
        case "站桩":
            return twoSegmentValue(day.zhanFirstMinutes, day.zhanSecondMinutes)
        case "宽两秒":
            return "\(max(0, waitCount))"
        case "诵读经典", "读经典":
            return "\(Int(max(0, day.classicMinutes).rounded()))"
        case "经典学习":
            return "\(Int(max(0, day.classicStudyMinutes).rounded()))"
        case "早睡":
            return day.sleepAt != nil ? "1" : "0"
        case "早起":
            return day.wakeAt != nil ? "1" : "0"
        case "运动":
            return "\(Int(max(0, day.moveMinutes).rounded()))"
        default:
            return nil
        }
    }

    private static func twoSegmentValue(_ first: Double, _ second: Double) -> String {
        let a = Int(max(0, first).rounded())
        let b = Int(max(0, second).rounded())
        return b > 0 ? "\(a)+\(b)" : "\(a)"
    }

    private static func timestampString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = NoteCalendar.calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }
}

/// 养气功课自动同步到「十年持志」的依赖客户端。
public struct PracticeCheckInClient: Sendable {
    public var isAutoSyncEnabled: @Sendable () -> Bool
    public var setAutoSyncEnabled: @Sendable (Bool) -> Void
    public var sync: @Sendable (_ day: PracticeDay, _ waitCount: Int, _ stage: WaitStage, _ now: Date) async throws -> Void

    public init(
        isAutoSyncEnabled: @escaping @Sendable () -> Bool,
        setAutoSyncEnabled: @escaping @Sendable (Bool) -> Void,
        sync: @escaping @Sendable (_ day: PracticeDay, _ waitCount: Int, _ stage: WaitStage, _ now: Date) async throws -> Void
    ) {
        self.isAutoSyncEnabled = isAutoSyncEnabled
        self.setAutoSyncEnabled = setAutoSyncEnabled
        self.sync = sync
    }
}

extension PracticeCheckInClient: DependencyKey {
    private static func key() -> String {
        let account = AuthManager.shared.unionid ?? "guest"
        return "quicknotes.practice.autosync_checkin.\(account)"
    }

    public static let liveValue = PracticeCheckInClient(
        isAutoSyncEnabled: {
            UserDefaults.standard.bool(forKey: key())
        },
        setAutoSyncEnabled: { enabled in
            UserDefaults.standard.set(enabled, forKey: key())
        },
        sync: { day, waitCount, stage, now in
            guard let userId = AuthManager.shared.unionid, !userId.isEmpty else {
                throw NetworkError.apiError("请先登录")
            }
            let context = try await LibraryAPI.checkInSyncContext(userId: userId, date: day.id)
            let fields = PracticeCheckInSync.buildPayload(
                userId: userId,
                day: day,
                waitCount: waitCount,
                stage: stage,
                context: context,
                now: now
            )
            try await LibraryAPI.saveCheckInReport(fields: fields)
        }
    )

    public static let testValue = PracticeCheckInClient(
        isAutoSyncEnabled: { false },
        setAutoSyncEnabled: { _ in },
        sync: { _, _, _, _ in }
    )
}

extension DependencyValues {
    public var practiceCheckIn: PracticeCheckInClient {
        get { self[PracticeCheckInClient.self] }
        set { self[PracticeCheckInClient.self] = newValue }
    }
}
