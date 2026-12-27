import Foundation

/// 宽两秒三档提醒的钟点。默认仍是 12:00 / 17:30 / 20:30；学员可以改，但三档要按先后排，
/// 第三次必须早于 21:00 早睡。
public struct WaitReminderTimes: Equatable, Sendable {
    public var daily: Int
    public var evening: Int
    public var bedtime: Int

    public static let latestBedtime = 20 * 60 + 59
    public static let standard = WaitReminderTimes(
        daily: WaitReminderPlanner.dailyMinutes,
        evening: WaitReminderPlanner.eveningMinutes,
        bedtime: WaitReminderPlanner.bedtimeMinutes
    )

    public init(daily: Int, evening: Int, bedtime: Int) {
        self.daily = daily
        self.evening = evening
        self.bedtime = bedtime
    }

    public var isValid: Bool {
        daily >= 0 && daily < evening && evening < bedtime && bedtime <= Self.latestBedtime
    }

    /// 坏数据退回默认三档，不猜一个「差不多」的时间。
    public func normalized() -> WaitReminderTimes {
        isValid ? self : .standard
    }

    public func settingDaily(_ minutes: Int) -> WaitReminderTimes {
        var next = normalized()
        next.daily = min(max(minutes, 0), next.evening - 1)
        return next
    }

    public func settingEvening(_ minutes: Int) -> WaitReminderTimes {
        var next = normalized()
        next.evening = min(max(minutes, next.daily + 1), next.bedtime - 1)
        return next
    }

    public func settingBedtime(_ minutes: Int) -> WaitReminderTimes {
        var next = normalized()
        next.bedtime = min(max(minutes, next.evening + 1), Self.latestBedtime)
        return next
    }

    public static func clockText(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }
}
