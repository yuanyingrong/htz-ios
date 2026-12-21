import Foundation

/// 累乘等级：按「某一年的累乘」给 1–4 级（×2 / ×10 / ×100 / ×1000）；
/// 连续 3 年每年都到 ×1000 为 5 级，连续 10 年为 6 级。和 H5 `checkinStats.js` 的 `levelFor` 同一口径。
///
/// - 等级是历史上达到过的最高级，从全部打卡记录现算，不另存、只升不降（新年累乘从 1 重新算也不掉级）。
/// - 没到 1 级不显示等级（`level == 0`，不设「0 级」）。
/// - 按天数算累乘（`1.02^精进天数 × 1.01^其余长养天数`），不依赖遍历顺序，两端结果一致。
/// - 文案只往上说，不写「还差 / 倒数」。只放在自己的打卡页。
public enum CheckInLevel {
    public static let thresholds: [Double] = [2, 10, 100, 1000]
    /// 5 级 / 6 级要连续多少年每年都到 ×1000。
    public static let topYears: [Int] = [3, 10]
    public static let names = ["LV1", "LV2", "LV3", "LV4", "LV5", "LV6"]

    public struct Info: Equatable {
        /// 0 = 还没到 1 级；1–6。
        public var level = 0
        /// 历史上最高的年度等级（0–4）。
        public var yearLevel = 0
        /// 连续 ×1000 的最长年数。
        public var runYears = 0
        public var thisYearFactor = 1.0
        public var thisYearLevel = 0

        public init() {}
    }

    public struct Rule: Equatable, Identifiable {
        public var level: Int
        public var name: String
        public var rule: String
        public var id: Int { level }
    }

    /// 某一年的累乘和等级，今天之后的日子不算。
    public struct YearGrowth: Equatable {
        public var checked = 0
        public var advanceDays = 0
        public var growthDays = 0
        public var lowDays = 0
        public var factor = 1.0
        public var level = 0
    }

    public static func levelOfFactor(_ factor: Double) -> Int {
        var level = 0
        for (index, threshold) in thresholds.enumerated() where factor >= threshold - 1e-9 {
            level = index + 1
        }
        return level
    }

    public static func yearGrowthByYear(
        dates: Set<String>,
        states: [String: String],
        now: Date,
        calendar: Calendar = .current
    ) -> [Int: YearGrowth] {
        let today = dayKey(now, calendar: calendar)
        var years: [Int: YearGrowth] = [:]
        for date in dates where date <= today {
            guard let year = Int(date.prefix(4)) else { continue }
            var item = years[year] ?? YearGrowth()
            item.checked += 1
            switch CheckInGrowth.tier(state: states[date]) {
            case .advance: item.advanceDays += 1
            case .growth: item.growthDays += 1
            case .low: item.lowDays += 1
            }
            years[year] = item
        }
        for (year, var item) in years {
            item.factor = pow(CheckInGrowth.advanceFactor, Double(item.advanceDays))
                * pow(CheckInGrowth.growthFactor, Double(item.growthDays))
            item.level = levelOfFactor(item.factor)
            years[year] = item
        }
        return years
    }

    public static func info(
        dates: Set<String>,
        states: [String: String],
        now: Date,
        calendar: Calendar = .current
    ) -> Info {
        let years = yearGrowthByYear(dates: dates, states: states, now: now, calendar: calendar)
        let top = thresholds.count
        var info = Info()
        var topSet = Set<Int>()
        for (year, item) in years {
            info.yearLevel = max(info.yearLevel, item.level)
            if item.level == top { topSet.insert(year) }
        }
        for year in topSet where !topSet.contains(year - 1) {
            var length = 0
            while topSet.contains(year + length) { length += 1 }
            info.runYears = max(info.runYears, length)
        }
        info.level = info.yearLevel
        if info.runYears >= topYears[0] { info.level = top + 1 }
        if info.runYears >= topYears[1] { info.level = top + 2 }
        let currentYear = calendar.component(.year, from: now)
        if let current = years[currentYear] {
            info.thisYearFactor = current.factor
            info.thisYearLevel = current.level
        }
        return info
    }

    public static func name(for level: Int) -> String {
        level >= 1 && level <= names.count ? names[level - 1] : ""
    }

    /// 每一级的说明，给说明弹层用；6 级只写一句话，不写进度。
    public static func rules() -> [Rule] {
        let texts = [
            "一年的长养累乘到 ×2",
            "一年的长养累乘到 ×10",
            "一年的长养累乘到 ×100",
            "一年的长养累乘到 ×1000",
            "连续 3 年，每年的累乘都到 ×1000",
            "连续 10 年，每年都到 ×1000。古来修行者，常以十年为一程"
        ]
        return texts.enumerated().map { Rule(level: $0.offset + 1, name: names[$0.offset], rule: $0.element) }
    }

    /// 徽章上的一句话；没到 1 级返回空串（不显示）。只说已经做到的。
    public static func line(_ info: Info) -> String {
        guard info.level >= 1 else { return "" }
        return name(for: info.level)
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
