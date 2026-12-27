import Foundation
import NetworkKit
import QuickNotesCore
import UserNotifications

/// 只持久化截止时间或暂停时剩余的秒数。界面刷新不参与计时和响铃。
struct PracticeTimer: Codable, Equatable, Sendable {
    struct Sound: Codable, Equatable, Sendable {
        var tone: AlarmTone
        var count: Int
        var volume: Double

        init(tone: AlarmTone, count: Int, volume: Double = 0.6) {
            self.tone = tone
            self.count = count
            self.volume = volume
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(tone: try c.decode(AlarmTone.self, forKey: .tone),
                      count: try c.decode(Int.self, forKey: .count),
                      volume: try c.decodeIfPresent(Double.self, forKey: .volume) ?? 0.6)
        }

        var isValid: Bool {
            AlarmLimits.counts.contains(count) && AlarmLimits.volumeRange.contains(volume)
        }
    }

    var minutes = 30
    var interval = 10 // 0 表示关闭
    var middle = Sound(tone: .dew, count: 1)
    var finish = Sound(tone: .gong, count: 3)
    private(set) var end: Date?
    private(set) var paused: TimeInterval?
    private(set) var id = UUID()

    var duration: TimeInterval { Double(minutes) * 60 }
    var reminderCount: Int { interval > 0 ? (minutes - 1) / interval + 1 : 1 }
    /// 间隔不短于时长时本次不提醒，但设置保留，换回长时长照旧。
    var reminds: Bool { interval > 0 && interval < minutes }
    // 计时的提醒和闹钟共用系统的通知名额，一次排完，所以上限要给闹钟留够。
    static let maxReminders = 20
    /// 还没收尾：在走、暂停着，或者结束了还没点完成 / 记入。
    var isPending: Bool { end != nil || paused != nil }
    var valid: Bool {
        AlarmLimits.minuteRange.contains(minutes) && (0...AlarmLimits.minuteRange.upperBound).contains(interval)
            && middle.isValid && finish.isValid
            && reminderCount <= Self.maxReminders
    }

    func remaining(at now: Date) -> TimeInterval {
        if let end { return max(0, end.timeIntervalSince(now)) }
        return paused ?? duration
    }

    func isActive(at now: Date) -> Bool {
        paused != nil || (end.map { $0 > now } ?? false)
    }

    mutating func start(at now: Date) {
        guard valid, end == nil else { return }
        end = now.addingTimeInterval(paused ?? duration)
        paused = nil
        id = UUID()
    }

    mutating func pause(at now: Date) {
        guard let end, end > now else { return }
        paused = end.timeIntervalSince(now)
        self.end = nil
        id = UUID()
    }

    /// 计时结束后，把这次静坐记进结束那天的养气功课。
    func recordSitting(in store: PracticeStoreClient) {
        guard let end else { return }
        let key = NoteCalendar.dayKey(end)
        var day = store.all().first { $0.id == key } ?? PracticeDay(dayStart: end)
        day.addSitting(minutes: minutes)
        store.upsert(day)
    }

    mutating func reset() {
        end = nil
        paused = nil
        id = UUID()
    }

    struct Cue: Equatable {
        let date: Date
        let elapsed: Int
        let sound: Sound
        let final: Bool
    }

    func cues(after now: Date) -> [Cue] {
        guard valid, let end, end > now else { return [] }
        let start = end.addingTimeInterval(-duration)
        var cues = [Cue]()
        if interval > 0 {
            for minute in stride(from: interval, to: minutes, by: interval) {
                let date = start.addingTimeInterval(Double(minute * 60))
                if date > now { cues.append(Cue(date: date, elapsed: minute, sound: middle, final: false)) }
            }
        }
        cues.append(Cue(date: end, elapsed: minutes, sound: finish, final: true))
        return cues
    }

    static let prefix = "htz.timer."
    private var sessionPrefix: String { "\(Self.prefix)\(id.uuidString)." }

    // 仅撤销已暂停、已结束或其他账号的旧计划。临近触发时，系统仍可能在投递本轮通知。
    func obsoleteIDs(in pending: Set<String>) -> [String] {
        pending.filter {
            $0.hasPrefix(Self.prefix) && (end == nil || !$0.hasPrefix(sessionPrefix))
        }
    }

    func request(_ cue: Cue, now: Date) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        let sound = cue.sound
        content.title = cue.final ? "计时结束" : "已练习 \(cue.elapsed) 分钟"
        content.body = cue.final ? "本次计时 \(minutes) 分钟" : "还有 \(minutes - cue.elapsed) 分钟"
        let file = sound.tone.fileName(AlarmLoudness(volume: sound.volume), count: sound.count)
        content.sound = UNNotificationSound(named: .init(rawValue: file))
        content.userInfo = [
            "alarmID": id.uuidString, "timerID": id.uuidString, "name": content.title,
            "tone": sound.tone.rawValue, "volume": sound.volume, "vibrates": false, "count": sound.count,
            "seconds": sound.tone.duration(count: sound.count),
            "link": QuickNotesLink.timer.url.absoluteString
        ]
        return UNNotificationRequest(
            identifier: "\(sessionPrefix)\(cue.elapsed)", content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, cue.date.timeIntervalSince(now)), repeats: false)
        )
    }

    static var account: String { AuthManager.shared.unionid ?? "" }
    private static func key(_ account: String) -> String { "quicknotes.timer.v1." + account }

    static var current: PracticeTimer {
        guard let data = UserDefaults.standard.data(forKey: key(account)),
              let value = try? JSONDecoder().decode(Self.self, from: data), value.valid else { return Self() }
        return value
    }

    func save(for owner: String) {
        guard Self.account == owner, valid else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key(owner))
    }
}
