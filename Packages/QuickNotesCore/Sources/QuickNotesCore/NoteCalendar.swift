import Foundation

/// Day arithmetic shared by every quick-note module. Weeks start on Sunday to match the
/// standalone Shanben app; `[start, end)` half-open ranges avoid double counting midnight.
public enum NoteCalendar {
    public static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 1
        calendar.locale = Locale(identifier: "zh_CN")
        calendar.timeZone = .current
        return calendar
    }

    public static func startOfDay(_ date: Date) -> Date {
        calendar.startOfDay(for: date)
    }

    public static func endOfDay(_ date: Date) -> Date {
        calendar.date(byAdding: .day, value: 1, to: startOfDay(date)) ?? date
    }

    public static func date(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)) ?? Date()
    }

    public static func isSameDay(_ lhs: Date, _ rhs: Date) -> Bool {
        calendar.isDate(lhs, inSameDayAs: rhs)
    }

    public static func startOfWeek(_ date: Date) -> Date {
        let weekday = calendar.component(.weekday, from: date)
        return calendar.date(byAdding: .day, value: -(weekday - 1), to: startOfDay(date)) ?? date
    }

    public static func endOfWeek(_ date: Date) -> Date {
        calendar.date(byAdding: .day, value: 7, to: startOfWeek(date)) ?? date
    }

    /// `yyyy-MM-dd` in the local time zone, usable as a dictionary / grouping key.
    public static func dayKey(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    public static func dayTitle(_ date: Date, now: Date = Date()) -> String {
        if isSameDay(date, now) { return "今天" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), isSameDay(date, yesterday) {
            return "昨天"
        }
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let nowYear = calendar.component(.year, from: now)
        if parts.year == nowYear {
            return "\(parts.month ?? 0)月\(parts.day ?? 0)日"
        }
        return "\(parts.year ?? 0)年\(parts.month ?? 0)月\(parts.day ?? 0)日"
    }

    public static func timeText(_ date: Date) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}
