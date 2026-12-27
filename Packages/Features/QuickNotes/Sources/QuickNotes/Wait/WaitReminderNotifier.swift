import Foundation
import UserNotifications
import QuickNotesCore

/// 把宽两秒的提醒（见 `WaitReminderPlanner`）排进系统。
///
/// 每次都是「全部撤掉再按当前的记录重排」，id 里带日期和种类，所以多处同时叫也不会叠出重复的。
/// 用 actor 排队，保证最后一次总是按最新的记录算。
/// 这些通知以前是一条每天重复的，现在是往后几天的一次性通知；撤的时候把旧的重复那条（id 就是前缀本身）也一起撤掉。
actor WaitReminderNotifier {
    static let shared = WaitReminderNotifier()

    func reschedule(now: Date = Date()) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(
            withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(WaitReminderPlanner.idPrefix) }
        )

        let setting = ReminderStorage.load(.wait)
        guard setting.isOn else { return }
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: break
        default: return
        }

        let account = QuickNotesShared.account
        let stage = QuickNotesShared.stage(for: account) ?? .wide
        let entries = WaitCounter.sharedStore().all()

        // 今天已经练到目标：已经响过、还留在通知中心里的也收走，别让「睡前最后一次」在练完之后还挂着。
        if entries.filter({ NoteCalendar.isSameDay($0.occurredAt, now) }).count >= stage.dailyGoal {
            await WaitReminderCenter.clearToday(now: now)
        }

        let items = WaitReminderPlanner.plan(entries: entries, stage: stage, now: now, times: setting.waitTimes)
        for item in items {
            let content = UNMutableNotificationContent()
            content.title = WaitReminderCopy.title
            content.body = item.body
            content.sound = .default
            content.threadIdentifier = WaitReminderPlanner.idPrefix
            content.userInfo = ["link": QuickNotesLink.wait.url.absoluteString]
            let parts = NoteCalendar.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: item.date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: item.id, content: content, trigger: trigger))
        }
    }
}
