import AcademyNetwork
import Foundation
import NetworkKit

/// 「十年持志」每日打卡的统计：连续 / 本月 / 累计天数和最近 7 天，数据来自后台。
/// 真正打卡（和打卡圈的点赞评论）仍在后台托管的 H5 页里，见 `CheckInPage`。
public enum CheckInStats {
    public struct Day: Equatable, Identifiable {
        public var date: String
        public var label: String
        public var checked: Bool
        public var id: String { date }
    }

    public struct Summary: Equatable {
        public var continuousDays = 0
        public var monthDays = 0
        public var totalDays = 0
        public var checkedInToday = false
        public var recent: [Day] = []
        /// 本月 / 本年的长养、精进累乘（没打卡的日子不乘）。
        public var monthGrowth = CheckInGrowth.Period()
        public var yearGrowth = CheckInGrowth.Period()
        /// 累乘等级（历史最高，只升不降）。只在自己的打卡页显示。
        public var level = CheckInLevel.Info()

        public init() {}
    }

    public static func summary(
        dates: Set<String>,
        states: [String: String] = [:],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Summary {
        var stats = Summary()
        stats.totalDays = dates.count
        let today = dayKey(now, calendar: calendar)
        stats.checkedInToday = dates.contains(today)

        var recent: [Day] = []
        for offset in stride(from: 6, through: 0, by: -1) {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            let key = dayKey(date, calendar: calendar)
            recent.append(Day(date: key, label: weekLabel(date, calendar: calendar), checked: dates.contains(key)))
        }
        stats.recent = recent

        var cursor = now
        if !stats.checkedInToday {
            cursor = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        }
        var streak = 0
        while dates.contains(dayKey(cursor, calendar: calendar)) {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
            if streak > 5000 { break }
        }
        stats.continuousDays = streak

        let monthPrefix = String(today.prefix(7))
        stats.monthDays = dates.filter { $0.hasPrefix(monthPrefix) }.count
        stats.monthGrowth = CheckInGrowth.period(dates: dates, states: states, now: now, year: false, calendar: calendar)
        stats.yearGrowth = CheckInGrowth.period(dates: dates, states: states, now: now, year: true, calendar: calendar)
        stats.level = CheckInLevel.info(dates: dates, states: states, now: now, calendar: calendar)
        return stats
    }

    public static func load(unionid: String, academy: AcademyLibraryClient) async -> Summary {
        guard !unionid.isEmpty else { return summary(dates: []) }
        let result = await checkIn(userId: unionid, academy: academy)
        return summary(dates: result.dates, states: result.states)
    }

    private static func checkIn(userId: String, academy: AcademyLibraryClient) async -> (dates: Set<String>, states: [String: String]) {
        // 优先全量记录（带精气神状态，算长养 / 精进累乘）；失败退回只有日期的接口，状态按长养算。
        if let records = await academy.checkInAllRecords(userId) {
            var states: [String: String] = [:]
            var dates = Set<String>()
            for record in records {
                guard let day = normalize(record.date) else { continue }
                dates.insert(day)
                states[day] = record.state
            }
            return (dates, states)
        }
        return (await checkInDates(userId: userId, academy: academy), [:])
    }

    private static func checkInDates(userId: String, academy: AcademyLibraryClient) async -> Set<String> {
        // 与 H5 打卡首页 / 统计页对齐：优先全量 getReportInfoListById；失败再按注册月逐月拉。
        if let all = await academy.checkInAllDates(userId) {
            return Set(all.compactMap(normalize))
        }
        let calendar = Calendar.current
        let start = await registerMonth(userId: userId, academy: academy)
            ?? calendar.date(byAdding: .month, value: -11, to: Date())
            ?? Date()
        let months = monthKeys(from: start, calendar: calendar)
        var dates = Set<String>()
        let chunk = 6
        var index = 0
        while index < months.count {
            let slice = Array(months[index..<min(index + chunk, months.count)])
            index += chunk
            await withTaskGroup(of: [String].self) { group in
                for month in slice {
                    group.addTask { await academy.checkInDates(userId, month).compactMap(normalize) }
                }
                for await monthDates in group {
                    dates.formUnion(monthDates)
                }
            }
        }
        return dates
    }

    private static func monthKeys(from start: Date, calendar: Calendar) -> [String] {
        var keys: [String] = []
        var cursor = calendar.date(from: calendar.dateComponents([.year, .month], from: start)) ?? start
        let end = calendar.date(from: calendar.dateComponents([.year, .month], from: Date())) ?? Date()
        while cursor <= end && keys.count < 120 {
            keys.append(monthKey(cursor, calendar: calendar))
            guard let next = calendar.date(byAdding: .month, value: 1, to: cursor) else { break }
            cursor = next
        }
        return keys
    }

    private static func registerMonth(userId: String, academy: AcademyLibraryClient) async -> Date? {
        guard let month = await academy.checkInStartMonth(userId) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM"
        return formatter.date(from: month)
    }

    static func normalize(_ date: String?) -> String? {
        guard let date else { return nil }
        let parts = date.trimmingCharacters(in: .whitespaces).split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]) else { return nil }
        let dayText = parts[2].prefix { $0.isNumber }
        guard let day = Int(dayText) else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    private static func monthKey(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM"
        return formatter.string(from: date)
    }

    private static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func weekLabel(_ date: Date, calendar: Calendar) -> String {
        switch calendar.component(.weekday, from: date) {
        case 1: return "日"
        case 2: return "一"
        case 3: return "二"
        case 4: return "三"
        case 5: return "四"
        case 6: return "五"
        default: return "六"
        }
    }
}
