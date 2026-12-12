import Foundation
import PlayerFeature
import NetworkKit

public enum HomeStats {
    public struct Bar: Equatable, Identifiable {
        var label: String
        var milliseconds: Int
        public var id: String { label }
    }

    public struct Study: Equatable {
        var totalMilliseconds = 0
        var monthMilliseconds = 0
        var completedLessons = 0
        var todayText = "0秒"
        var weekText = "0秒"
        var monthText = "0秒"
        var bars: [Bar] = []
        /// Merged per-day totals (`yyyy-MM-dd` → ms) these numbers were computed from.
        var durations: [String: Int] = [:]

        var totalParts: (String, String) {
            HomeStats.splitDuration(totalMilliseconds)
        }

        /// 「我的」三列统计用：和累计学习一样拆成数字 + 单位，避免「12小时34分钟」换行。
        var monthParts: (String, String) {
            HomeStats.splitDuration(monthMilliseconds)
        }
    }

    public static func study(durations: [String: Int], completed: Int, now: Date = Date(), calendar: Calendar = .current) -> Study {
        var stats = Study()
        stats.completedLessons = completed
        stats.durations = durations
        stats.totalMilliseconds = durations.values.reduce(0, +)
        let today = dayKey(now, calendar: calendar)
        stats.todayText = formatDuration(durations[today] ?? 0)

        var week = 0
        let weekday = calendar.component(.weekday, from: now)
        let sinceMonday = (weekday - 2 + 7) % 7
        if let monday = calendar.date(byAdding: .day, value: -sinceMonday, to: now) {
            for offset in 0...sinceMonday {
                if let date = calendar.date(byAdding: .day, value: offset, to: monday) {
                    week += durations[dayKey(date, calendar: calendar)] ?? 0
                }
            }
        }
        stats.weekText = formatDuration(week)

        var month = 0
        let day = calendar.component(.day, from: now)
        if let start = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) {
            for offset in 0..<day {
                if let date = calendar.date(byAdding: .day, value: offset, to: start) {
                    month += durations[dayKey(date, calendar: calendar)] ?? 0
                }
            }
        }
        stats.monthMilliseconds = month
        stats.monthText = formatDuration(month)

        var bars: [Bar] = []
        for offset in stride(from: 6, through: 0, by: -1) {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            let key = dayKey(date, calendar: calendar)
            bars.append(Bar(label: weekLabel(date, calendar: calendar), milliseconds: durations[key] ?? 0))
        }
        stats.bars = bars
        return stats
    }

    static func splitDuration(_ milliseconds: Int) -> (String, String) {
        let minutes = milliseconds / 1000 / 60
        if minutes >= 60 {
            let hours = Double(minutes) / 60
            let value = hours >= 100 ? String(Int(hours.rounded())) : String(format: "%.1f", hours)
            return (value, "小时")
        }
        return (String(minutes), "分钟")
    }

    static func formatDuration(_ milliseconds: Int) -> String {
        let seconds = milliseconds / 1000
        let minutes = seconds / 60
        let hours = minutes / 60
        let remain = minutes % 60
        if hours > 0 { return "\(hours)小时\(remain)分钟" }
        if minutes > 0 { return "\(minutes)分钟" }
        return "\(seconds)秒"
    }

    /// Study time/lessons only: cheap enough to re-run whenever the Home tab is shown or playback pauses.
    static func loadStudy(unionid: String, library: LibraryClient) async -> Study {
        guard !unionid.isEmpty else { return study(durations: [:], completed: 0) }
        let record = (try? await library.studyRecord(unionid)) ?? StudyRecord()
        // Same rule as Android: per day, trust the larger of this device's tally and the server's,
        // so time just listened shows up before (or without) a successful upload.
        let durations = record.durations.merging(StudyTimeTracker.shared.totals()) { max($0, $1) }
        return study(durations: durations, completed: record.completedLessons)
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
