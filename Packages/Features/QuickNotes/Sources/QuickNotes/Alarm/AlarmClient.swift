import ComposableArchitecture
import Foundation
import UserNotifications

public struct AlarmScheduleReport: Equatable, Sendable {
    /// 已经交给系统的通知条数。
    public var scheduled: Int
    /// 还有更多没排进去时，等于最后一条已排的时刻；排完了就是 nil。
    public var truncatedAfter: Date?
    /// 通知权限是否开着。没开时什么都不排。
    public var isAuthorized: Bool

    public init(scheduled: Int = 0, truncatedAfter: Date? = nil, isAuthorized: Bool = true) {
        self.scheduled = scheduled
        self.truncatedAfter = truncatedAfter
        self.isAuthorized = isAuthorized
    }
}

/// Puts the alarms' coming rings into the system as local notifications.
///
/// In the background the system plays the notification's sound, so each ring uses the tone file of
/// the alarm's loudness level (the app cannot set volume or vibration for a notification).
public struct AlarmClient: Sendable {
    public var reschedule: @Sendable () async -> AlarmScheduleReport

    public init(reschedule: @escaping @Sendable () async -> AlarmScheduleReport) {
        self.reschedule = reschedule
    }

    /// Notification ids start with this, so rescheduling never touches the 日课 reminders.
    public static let idPrefix = "htz.alarm."
    public static let sentinelID = "htz.alarm.sentinel"
}

extension AlarmClient: DependencyKey {
    public static let liveValue = AlarmClient(reschedule: { await AlarmNotifier.reschedule() })

    public static var testValue: AlarmClient {
        AlarmClient(reschedule: { AlarmScheduleReport() })
    }
}

extension DependencyValues {
    public var alarmClient: AlarmClient {
        get { self[AlarmClient.self] }
        set { self[AlarmClient.self] = newValue }
    }
}

enum AlarmNotifier {
    static func reschedule() async -> AlarmScheduleReport {
        let center = UNUserNotificationCenter.current()

        // Drop every alarm notification first; the plan below is the whole truth.
        let pending = await center.pendingNotificationRequests()
        let ours = pending.map(\.identifier).filter { $0.hasPrefix(AlarmClient.idPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: ours)

        let settings = await center.notificationSettings()
        let allowed: Bool
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: allowed = true
        default: allowed = false
        }
        guard allowed else { return AlarmScheduleReport(isAuthorized: false) }

        AlarmTones.installIfNeeded()

        let alarms = AlarmStoreClient.liveValue.all()
        let plan = AlarmScheduler.plan(alarms: alarms, now: Date())
        var scheduled = 0
        for fire in plan.fires {
            let request = makeRequest(for: fire)
            if (try? await center.add(request)) != nil { scheduled += 1 }
        }

        if let last = plan.truncatedAfter {
            // Out of room: remind the user (one second after the last ring) to open the app so it can refill.
            let content = UNMutableNotificationContent()
            content.title = "闹钟"
            content.body = "已排到这里，打开黄庭书院继续排后面的闹铃。"
            content.sound = .default
            let when = last.addingTimeInterval(1)
            let request = UNNotificationRequest(
                identifier: AlarmClient.sentinelID,
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components(when), repeats: false)
            )
            if (try? await center.add(request)) != nil { scheduled += 1 }
        }
        return AlarmScheduleReport(scheduled: scheduled, truncatedAfter: plan.truncatedAfter, isAuthorized: true)
    }

    static func makeRequest(for fire: AlarmScheduler.Fire) -> UNNotificationRequest {
        let alarm = fire.alarm
        let content = UNMutableNotificationContent()
        content.title = alarm.trimmedName
        if let audio = alarm.audio {
            content.body = "\(AlarmWindow.text(minutesOfDay(fire.date))) 到点了 · 点击播放「\(audio.itemTitle)」"
        } else {
            content.body = "\(AlarmWindow.text(minutesOfDay(fire.date))) 到点了"
        }
        if let tone = alarm.tone {
            let loudness = AlarmLoudness(volume: alarm.volume)
            content.sound = UNNotificationSound(named: UNNotificationSoundName(rawValue: tone.fileName(loudness)))
        } else {
            // 不选铃声：静音通知，仍可点开播专辑。
            content.sound = nil
        }
        var info: [AnyHashable: Any] = [
            "alarmID": alarm.id.uuidString,
            "name": alarm.trimmedName,
            "tone": alarm.tone?.rawValue ?? "",
            "volume": alarm.volume,
            "vibrates": alarm.vibrates,
            "seconds": alarm.effectiveRingSeconds,
        ]
        if let audio = alarm.audio {
            info["albumId"] = audio.albumId
            info["albumTitle"] = audio.albumTitle
            info["itemId"] = audio.itemId
            info["itemTitle"] = audio.itemTitle
        }
        content.userInfo = info
        let id = "\(AlarmClient.idPrefix)\(alarm.id.uuidString).\(Int(fire.date.timeIntervalSince1970))"
        return UNNotificationRequest(
            identifier: id,
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components(fire.date), repeats: false)
        )
    }

    private static func components(_ date: Date) -> DateComponents {
        Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
    }

    private static func minutesOfDay(_ date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

/// 通知铃声只能从 App 主包或沙盒的 `Library/Sounds` 里找，所以把随包的铃声拷过去。
enum AlarmTones {
    static func installIfNeeded() {
        let fileManager = FileManager.default
        guard let library = fileManager.urls(for: .libraryDirectory, in: .userDomainMask).first else { return }
        let sounds = library.appendingPathComponent("Sounds", isDirectory: true)
        try? fileManager.createDirectory(at: sounds, withIntermediateDirectories: true)
        for url in bundledFiles() {
            let target = sounds.appendingPathComponent(url.lastPathComponent)
            let sourceSize = (try? fileManager.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            let targetSize = (try? fileManager.attributesOfItem(atPath: target.path)[.size] as? Int) ?? -1
            if sourceSize != targetSize {
                try? fileManager.removeItem(at: target)
                try? fileManager.copyItem(at: url, to: target)
            }
        }
    }

    static func bundledFiles() -> [URL] {
        var urls = Bundle.module.urls(forResourcesWithExtension: "caf", subdirectory: nil) ?? []
        urls += Bundle.module.urls(forResourcesWithExtension: "caf", subdirectory: "Tones") ?? []
        return urls.filter { $0.lastPathComponent.hasPrefix("alarm_") }
    }

    /// The full-scale file of a tone, used for foreground rings (volume is set on the player).
    static func url(for tone: AlarmTone) -> URL? {
        let name = tone.fileName(.loud)
        return bundledFiles().first { $0.lastPathComponent == name }
    }
}
