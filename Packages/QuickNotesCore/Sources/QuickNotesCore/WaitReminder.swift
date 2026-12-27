import Foundation
#if canImport(UserNotifications)
import UserNotifications
#endif

/// 宽两秒的提醒文案。和页面上的字一起被测试检查：不说情绪管理，不倒数，不说「还差」，
/// 也不在文案里写今天已经点了几次（点按可能发生在小组件里，通知早就排好了，写了就会过时）。
public enum WaitReminderCopy {
    public static let title = "宽两秒"

    /// 中午。
    public static let daily = "心情来的时候，宽两秒。"

    /// 累计刚断掉的第二天中午：不追究昨天，只说新的一天。
    public static let fresh = "新的一天。心情来的时候，宽两秒。"

    /// 傍晚：有累计就把规则说清楚，让人知道有什么在；没有累计就只说今天的目标。
    public static func evening(carried: Int, goal: Int) -> String {
        carried > 0
            ? "已累计 \(carried) 次。今天练到 \(goal) 次，累计就接着算。"
            : "今天的目标是 \(goal) 次，练到就算达标。"
    }

    /// 睡前最后一次：有累计就把结果也说明白。
    public static func bedtime(carried: Int, goal: Int) -> String {
        carried > 0
            ? "今天练到 \(goal) 次，\(carried) 次的累计才会延续；不到，明天从头算起。"
            : "快到睡觉的时候了。今天练到 \(goal) 次，才算达标。"
    }

    /// 宽两秒页上的小字，累计还在、今天还没到目标时显示。
    public static func carryHint(carried: Int, goal: Int) -> String {
        "累计 \(carried) 次，今天练到 \(goal) 次就接着算。"
    }

    /// 提醒开关下面的说明：带上当前三档时间。
    /// 开关下面那行说明。三个钟点在下面直接能看到，这里不再重复。
    public static let explanation = "练到目标就不再提醒"

    public static func body(_ kind: WaitReminderKind, carried: Int, goal: Int) -> String {
        switch kind {
        case .daily: return daily
        case .fresh: return fresh
        case .evening: return evening(carried: carried, goal: goal)
        case .bedtime: return bedtime(carried: carried, goal: goal)
        }
    }

    /// 学员能读到的全部提醒文字，供测试检查用词。
    public static var allText: [String] {
        [title, daily, fresh, explanation, carryHint(carried: 148, goal: 20)]
            + [0, 148].flatMap { [evening(carried: $0, goal: 20), bedtime(carried: $0, goal: 20)] }
    }
}

public enum WaitReminderKind: String, Equatable, Sendable {
    /// 第一档，默认 12:00。
    case daily
    /// 累计刚断掉的第二天第一档。
    case fresh
    /// 第二档，默认 17:30。
    case evening
    /// 第三档，默认 20:30，必须早于 21 点早睡。
    case bedtime
}

/// 一条要排进系统的提醒。
public struct WaitReminderItem: Equatable, Sendable {
    public var date: Date
    public var kind: WaitReminderKind
    /// 到这一天为止已经累计的次数；0 表示没有累计。
    public var carried: Int
    public var goal: Int

    public init(date: Date, kind: WaitReminderKind, carried: Int, goal: Int) {
        self.date = date
        self.kind = kind
        self.carried = carried
        self.goal = goal
    }

    /// 同一天同一种只会有一条，所以重复排同一条只是覆盖，不会叠起来。
    public var id: String { "\(WaitReminderPlanner.idPrefix).\(NoteCalendar.dayKey(date)).\(kind.rawValue)" }

    public var body: String { WaitReminderCopy.body(kind, carried: carried, goal: goal) }
}

/// 归零提醒：宽两秒当天没练到阶段目标，累计就归零。要让提醒真的有用，有三条：
///
/// 1. **有条件才发**：今天已经练到目标，今天剩下的提醒一条都不排。
/// 2. **分三档**：默认 12:00 → 17:30 → 20:30，学员可以改钟点，但要按先后排，第三次早于 21:00。
///    有累计时，第二档和第三档会说累计有多少、不到会怎样；没有累计就只说今天的目标。
/// 3. **不过期**：通知文案写进去的只有「昨天为止的累计」和目标，这两个当天不会变。
///    往后的日子按「什么都不做」推：今天达标，明天带累计；今天没达标，明天起累计是 0。
///    每次点按、回到前台、通知响了之后都会重排。
///
/// 纯函数，不碰通知中心，方便测试。
public enum WaitReminderPlanner {
    public static let idPrefix = "htz.quicknotes.wait"
    public static let dailyMinutes = 12 * 60
    public static let eveningMinutes = 17 * 60 + 30
    public static let bedtimeMinutes = 20 * 60 + 30
    /// 从今天起往后排几天。
    public static let horizonDays = 4
    /// 最多会同时挂几条（每天 3 条）。闹钟的名额按这个让出来。
    public static let maxPending = 3 * horizonDays

    public static func plan(
        entries: [WaitEntry],
        stage: WaitStage,
        now: Date = Date(),
        times: WaitReminderTimes = .standard
    ) -> [WaitReminderItem] {
        let times = times.normalized()
        let calendar = NoteCalendar.calendar
        let today = NoteCalendar.startOfDay(now)
        let goal = stage.dailyGoal
        let todayCount = entries.filter { NoteCalendar.isSameDay($0.occurredAt, now) }.count
        let doneToday = todayCount >= goal
        let carriedToday = WaitLogic.carriedTotal(entries, stage: stage, now: now)

        var items: [WaitReminderItem] = []
        for offset in 0..<horizonDays {
            if offset == 0, doneToday { continue }
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }

            let carried: Int
            switch offset {
            case 0: carried = carriedToday
            case 1: carried = doneToday ? carriedToday + todayCount : 0
            default: carried = 0
            }
            let noonKind: WaitReminderKind = (offset == 1 && !doneToday && carriedToday > 0) ? .fresh : .daily

            let slots: [(WaitReminderKind, Int)] = [
                (noonKind, times.daily),
                (.evening, times.evening),
                (.bedtime, times.bedtime),
            ]
            for (kind, minutes) in slots {
                guard let date = calendar.date(byAdding: .minute, value: minutes, to: day), date > now else { continue }
                items.append(WaitReminderItem(date: date, kind: kind, carried: carried, goal: goal))
            }
        }
        return items
    }
}

#if canImport(UserNotifications)
/// 小组件 / 控制中心点按后用：今天练到目标了，就把今天还没响的提醒撤掉，已经在通知中心里的也收走。
/// 扩展里能不能撤到 App 排的通知，要真机确认；撤不到时，下次打开 App 重排会补上。
public enum WaitReminderCenter {
    public static func clearToday(now: Date = Date()) async {
        let center = UNUserNotificationCenter.current()
        let prefix = "\(WaitReminderPlanner.idPrefix).\(NoteCalendar.dayKey(now))."
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(
            withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
        )
        let delivered = await center.deliveredNotifications()
        center.removeDeliveredNotifications(
            withIdentifiers: delivered.map { $0.request.identifier }.filter { $0.hasPrefix(prefix) }
        )
    }
}
#endif
