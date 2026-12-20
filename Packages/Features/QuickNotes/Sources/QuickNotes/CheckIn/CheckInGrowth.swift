import Foundation

/// 长养 / 精进累乘：每天按「精气神」状态乘一个系数，和 H5 `checkinStats.js` 的 `growthSummary` 同一口径。
/// 精进（`state = "2"`，养气功课 ≥80 分）×1.02，长养（≥50 分，或没有 state 的老记录 / 纯 H5 记录）×1.01，
/// 打了卡但没长养（`"0"`）×0.99；**没打卡的日子不乘**（保持不变）。文案只往上说，累乘低于 1 不报跌幅。
public enum CheckInGrowth {
    public static let advanceFactor = 1.02
    public static let growthFactor = 1.01
    public static let lowFactor = 0.99

    public enum Tier: Equatable {
        case advance, growth, low
    }

    public struct Period: Equatable {
        /// 打了卡的天数。
        public var checked = 0
        /// 长养天数（含精进）。
        public var growthDays = 0
        public var advanceDays = 0
        public var lowDays = 0
        public var factor = 1.0

        public init() {}
    }

    /// 空 / 未知按长养算，不让老记录一上线就被拉低。
    public static func tier(state: String?) -> Tier {
        switch (state ?? "").trimmingCharacters(in: .whitespaces) {
        case "2": return .advance
        case "0": return .low
        default: return .growth
        }
    }

    /// - Parameters:
    ///   - dates: 打了卡的日子（`yyyy-MM-dd`）。
    ///   - states: 日期 → 精气神状态；没有的日子按长养算。
    ///   - year: `true` 统计本年，否则统计本月。
    public static func period(
        dates: Set<String>,
        states: [String: String],
        now: Date,
        year: Bool,
        calendar: Calendar = .current
    ) -> Period {
        let today = dayKey(now, calendar: calendar)
        let prefix = year ? String(today.prefix(5)) : String(today.prefix(8))
        var result = Period()
        for date in dates where date.hasPrefix(prefix) && date <= today {
            switch tier(state: states[date]) {
            case .advance:
                result.advanceDays += 1
                result.factor *= advanceFactor
            case .growth:
                result.factor *= growthFactor
            case .low:
                result.lowDays += 1
                result.factor *= lowFactor
            }
            result.checked += 1
        }
        result.growthDays = result.checked - result.lowDays
        return result
    }

    /// 1.3478 → "1.35"；10 以上一位小数；100 以上取整并加千位分隔。
    public static func factorText(_ factor: Double) -> String {
        let value = factor.isFinite && factor > 0 ? factor : 1
        if value >= 100 {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.locale = Locale(identifier: "en_US")
            formatter.usesGroupingSeparator = true
            formatter.groupingSeparator = ","
            formatter.groupingSize = 3
            formatter.maximumFractionDigits = 0
            return formatter.string(from: NSNumber(value: value.rounded())) ?? String(Int(value.rounded()))
        }
        if value >= 10 { return String(format: "%.1f", value) }
        return String(format: "%.2f", value)
    }

    /// 一句话：只说已经做到的。累乘还没到 1 时只鼓励继续长养，不报数字的跌幅。
    public static func line(_ period: Period, label: String) -> String {
        if period.checked == 0 { return "\(label)还没有打卡，今天走出第一步。" }
        var head = "\(label)长养 \(period.growthDays) 天"
        if period.advanceDays > 0 { head += "，其中精进 \(period.advanceDays) 天" }
        if period.factor >= 1 { return head + "，累乘 ×" + factorText(period.factor) }
        return head + "，继续长养，数字就会往上走"
    }

    private static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
