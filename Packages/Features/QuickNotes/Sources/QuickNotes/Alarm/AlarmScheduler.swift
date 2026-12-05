import Foundation

/// 把所有开着的闹铃排成「接下来要响的时刻」。
///
/// iOS 一个 App 最多同时挂 64 条通知。日课提醒里善本、观察表、养气功课各 1 条，宽两秒的归零提醒最多
/// `WaitReminderPlanner.maxPending` 条（12），再加「续排」提示 1 条，共 16 条，留 4 条余量，所以闹钟最多排 `pendingBudget` 条，
/// 取最近的。排不完时返回 `truncatedAfter`（最后一条已排的时刻），由调用方在那里放一条
/// 「打开 App 续排」的提示。每次打开 App、改闹铃、收到通知时重排，所以平时不会用完。
public enum AlarmScheduler {
    public static let pendingBudget = 44
    /// 最多往后看多少天。
    public static let lookAheadDays = 14

    public struct Fire: Equatable, Sendable {
        public var alarm: Alarm
        public var date: Date
    }

    public struct Plan: Equatable, Sendable {
        public var fires: [Fire]
        /// 还有更多没排进去时，等于最后一条已排的时刻；排完了就是 nil。
        public var truncatedAfter: Date?
    }

    /// 一个闹铃从 `now` 之后的响铃时刻，最多 `limit` 个，按时间升序。
    public static func fires(
        for alarm: Alarm,
        after now: Date,
        limit: Int = .max,
        calendar: Calendar = .current
    ) -> [Date] {
        guard alarm.isOn, alarm.isValid else { return [] }
        let times = alarm.dailyMinutes
        let startOfToday = calendar.startOfDay(for: now)
        var result: [Date] = []
        for offset in 0..<lookAheadDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: startOfToday) else { continue }
            guard alarm.weekdays.contains(calendar.component(.weekday, from: day)) else { continue }
            for minutes in times {
                guard let date = calendar.date(byAdding: .minute, value: minutes, to: day), date > now else { continue }
                result.append(date)
                if result.count >= limit { return result }
            }
        }
        return result
    }

    public static func plan(
        alarms: [Alarm],
        now: Date,
        budget: Int = pendingBudget,
        calendar: Calendar = .current
    ) -> Plan {
        var all: [Fire] = []
        for alarm in alarms {
            // budget + 1 per alarm is enough to know whether anything is left over.
            all += fires(for: alarm, after: now, limit: budget + 1, calendar: calendar)
                .map { Fire(alarm: alarm, date: $0) }
        }
        all.sort { $0.date < $1.date }
        guard all.count > budget else { return Plan(fires: all, truncatedAfter: nil) }
        let kept = Array(all.prefix(budget))
        return Plan(fires: kept, truncatedAfter: kept.last?.date)
    }

    /// 创建 / 编辑时的提示：这个闹铃每天响几次。
    public static func timesPerDay(_ alarm: Alarm) -> Int { alarm.dailyMinutes.count }
}
