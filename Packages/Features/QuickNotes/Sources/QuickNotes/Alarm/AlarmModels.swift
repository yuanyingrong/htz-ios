import ComposableArchitecture
import Foundation
import NetworkKit
import QuickNotesCore

/// 闹钟的限制，写在一处，界面、校验、测试都用它。
public enum AlarmLimits {
    public static let maxAlarms = 9
    public static let maxWindows = 5
    public static let intervals = [5, 10, 30, 60, 120]
    /// 每次响铃默认 2 秒；内置铃声本身就是 2 秒，响铃时长不会超过铃声长度。
    public static let defaultRingSeconds = 2.0
    public static let toneSeconds = 2.0
    public static let volumeRange = 0.1...1.0
}

/// 内置短铃声（2 秒），每个有轻 / 中 / 响三档文件：后台由系统播放通知铃声，
/// 音量只能靠文件本身的响度来分档。
public enum AlarmTone: String, Codable, CaseIterable, Equatable, Sendable {
    case bell, chime, bowl, wood, drop

    public var title: String {
        switch self {
        case .bell: return "钟声"
        case .chime: return "清铃"
        case .bowl: return "磬"
        case .wood: return "木鱼"
        case .drop: return "滴水"
        }
    }

    public func fileName(_ loudness: AlarmLoudness) -> String {
        "alarm_\(rawValue)_\(loudness.rawValue).caf"
    }
}

public enum AlarmLoudness: String, Codable, CaseIterable, Equatable, Sendable {
    case soft, medium, loud

    /// 后台响铃用哪一档文件：把连续的音量分成三档。
    public init(volume: Double) {
        switch volume {
        case ..<0.4: self = .soft
        case ..<0.75: self = .medium
        default: self = .loud
        }
    }
}

/// 一天里的一个时间段，用距零点的分钟数表示，不跨天（开始不晚于结束）。
public struct AlarmWindow: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var startMinutes: Int
    public var endMinutes: Int

    public init(id: UUID = UUID(), startMinutes: Int, endMinutes: Int) {
        self.id = id
        self.startMinutes = startMinutes
        self.endMinutes = endMinutes
    }

    public var isValid: Bool {
        (0...1439).contains(startMinutes) && (0...1439).contains(endMinutes) && startMinutes <= endMinutes
    }

    public static func text(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    public var text: String {
        startMinutes == endMinutes ? Self.text(startMinutes) : "\(Self.text(startMinutes))–\(Self.text(endMinutes))"
    }
}

/// 闹钟关联的专辑单集音频：到点时（前台响铃或点开通知）自动播放。
public struct AlarmAudio: Codable, Equatable, Sendable {
    public var albumId: String
    public var albumTitle: String
    public var itemId: String
    public var itemTitle: String

    public init(albumId: String, albumTitle: String, itemId: String, itemTitle: String) {
        self.albumId = albumId
        self.albumTitle = albumTitle
        self.itemId = itemId
        self.itemTitle = itemTitle
    }
}

public struct Alarm: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var isOn: Bool
    public var tone: AlarmTone
    public var vibrates: Bool
    /// 0.1…1。前台按这个值精确调节；后台只能用最接近的一档。
    public var volume: Double
    /// 5 / 10 / 30 / 60 / 120 分钟。
    public var intervalMinutes: Int
    public var windows: [AlarmWindow]
    /// 1 = 周日 … 7 = 周六（和 `Calendar` 一致）。
    public var weekdays: Set<Int>
    public var ringSeconds: Double
    /// 可选：关联的专辑音频，到点时在 App 内播放。
    public var audio: AlarmAudio?

    public init(
        id: UUID = UUID(),
        name: String,
        isOn: Bool = true,
        tone: AlarmTone = .bell,
        vibrates: Bool = true,
        volume: Double = 0.6,
        intervalMinutes: Int = 60,
        windows: [AlarmWindow] = [AlarmWindow(startMinutes: 9 * 60, endMinutes: 18 * 60)],
        weekdays: Set<Int> = Set(1...7),
        ringSeconds: Double = AlarmLimits.defaultRingSeconds,
        audio: AlarmAudio? = nil
    ) {
        self.id = id
        self.name = name
        self.isOn = isOn
        self.tone = tone
        self.vibrates = vibrates
        self.volume = volume
        self.intervalMinutes = intervalMinutes
        self.windows = windows
        self.weekdays = weekdays
        self.ringSeconds = ringSeconds
        self.audio = audio
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        isOn = try c.decodeIfPresent(Bool.self, forKey: .isOn) ?? true
        tone = (try? c.decodeIfPresent(AlarmTone.self, forKey: .tone)) ?? .bell
        vibrates = try c.decodeIfPresent(Bool.self, forKey: .vibrates) ?? true
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 0.6
        intervalMinutes = try c.decodeIfPresent(Int.self, forKey: .intervalMinutes) ?? 60
        windows = try c.decodeIfPresent([AlarmWindow].self, forKey: .windows) ?? []
        weekdays = try c.decodeIfPresent(Set<Int>.self, forKey: .weekdays) ?? Set(1...7)
        ringSeconds = try c.decodeIfPresent(Double.self, forKey: .ringSeconds) ?? AlarmLimits.defaultRingSeconds
        audio = try c.decodeIfPresent(AlarmAudio.self, forKey: .audio)
    }

    public var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 实际响铃秒数：不超过铃声本身的长度。
    public var effectiveRingSeconds: Double {
        min(max(ringSeconds, 0.5), AlarmLimits.toneSeconds)
    }

    public var isValid: Bool {
        !trimmedName.isEmpty
            && AlarmLimits.intervals.contains(intervalMinutes)
            && !windows.isEmpty
            && windows.count <= AlarmLimits.maxWindows
            && windows.allSatisfy(\.isValid)
            && !weekdays.isEmpty
            && weekdays.allSatisfy { (1...7).contains($0) }
            && AlarmLimits.volumeRange.contains(volume)
    }

    /// 一天里响铃的时刻（距零点分钟数），各时间段按间隔从开始算起，到结束为止，去重后排序。
    public var dailyMinutes: [Int] {
        var minutes = Set<Int>()
        for window in windows where window.isValid {
            var m = window.startMinutes
            while m <= window.endMinutes {
                minutes.insert(m)
                m += intervalMinutes
            }
        }
        return minutes.sorted()
    }

    public var weekdaysText: String {
        if weekdays.count == 7 { return "每天" }
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        return "周" + weekdays.sorted().map { names[$0 - 1] }.joined(separator: "、")
    }

    public var intervalText: String {
        intervalMinutes >= 60 ? "每 \(intervalMinutes / 60) 小时" : "每 \(intervalMinutes) 分钟"
    }

    public var windowsText: String { windows.map(\.text).joined(separator: "、") }
}

public struct AlarmStoreClient: Sendable {
    public var all: @Sendable () -> [Alarm]
    public var add: @Sendable (Alarm) -> Void
    public var replace: @Sendable (Alarm) -> Void
    public var remove: @Sendable (UUID) -> Void

    public init(
        all: @escaping @Sendable () -> [Alarm],
        add: @escaping @Sendable (Alarm) -> Void,
        replace: @escaping @Sendable (Alarm) -> Void,
        remove: @escaping @Sendable (UUID) -> Void
    ) {
        self.all = all
        self.add = add
        self.replace = replace
        self.remove = remove
    }

    static func make(_ store: RecordStore<Alarm>) -> AlarmStoreClient {
        AlarmStoreClient(
            all: { store.all() },
            add: { store.add($0) },
            replace: { store.replace($0) },
            remove: { store.remove(id: $0) }
        )
    }
}

extension AlarmStoreClient: DependencyKey {
    public static let liveValue = make(RecordStore<Alarm>(name: "alarms", account: { AuthManager.shared.unionid }))

    /// A fresh in-memory store per test.
    public static var testValue: AlarmStoreClient {
        make(RecordStore<Alarm>(name: "alarms", directory: nil, account: { "test" }))
    }
}

extension DependencyValues {
    public var alarmStore: AlarmStoreClient {
        get { self[AlarmStoreClient.self] }
        set { self[AlarmStoreClient.self] = newValue }
    }
}
