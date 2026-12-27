import ComposableArchitecture
import Foundation
import NetworkKit
import QuickNotesCore

/// 闹钟的限制，写在一处，界面、校验、测试都用它。
public enum AlarmLimits {
    public static let maxAlarms = 9
    public static let maxWindows = 5
    public static let intervals = [5, 10, 30, 60, 120]
    public static let minuteRange = 1...1440
    public static let counts = 1...3
    /// 兼容旧版闹钟。
    public static let defaultRingSeconds = 2.0
    public static let toneSeconds = 2.0
    public static let volumeRange = 0.1...1.0
}

/// 内置铃声，每个有轻 / 中 / 响三档文件：后台由系统播放通知铃声，
/// 音量只能靠文件本身的响度来分档。
public enum AlarmTone: String, Codable, CaseIterable, Equatable, Sendable {
    case bell, chime, bowl, wood, drop, dew, gong

    public var title: String {
        switch self {
        case .bell: return "钟声"
        case .chime: return "清铃"
        case .bowl: return "磬"
        case .wood: return "木鱼"
        case .drop: return "滴水"
        case .dew: return "短铃"
        case .gong: return "长磬"
        }
    }

    func duration(count: Int) -> Double {
        let extra = Double(count - 1)
        switch self {
        case .dew: return 0.7 + extra * 0.85
        case .gong: return 4.6 + extra * 1.8
        default: return 2 + extra * 2.2
        }
    }

    public func fileName(_ loudness: AlarmLoudness, count: Int = 1) -> String {
        let suffix = count == 1 ? "" : "_\(count)"
        return "alarm_\(rawValue)\(suffix)_\(loudness.rawValue).caf"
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

/// 响法：循环 = 时间段内按间隔重复；只响一次 = 传统闹钟，到点响一下。
public enum AlarmMode: String, Codable, CaseIterable, Equatable, Sendable {
    case interval
    case once

    public var title: String {
        switch self {
        case .interval: return "循环"
        case .once: return "只响一次"
        }
    }

    /// 编辑页顶部的开关文字，越短越好。
    public var pickerTitle: String {
        switch self {
        case .interval: return "循环"
        case .once: return "定点"
        }
    }
}

public struct Alarm: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var isOn: Bool
    /// `nil` = 不播铃声（可只播关联专辑，或只震动 / 通知）。
    public var tone: AlarmTone?
    public var vibrates: Bool
    /// 0.1…1。前台按这个值精确调节；后台只能用最接近的一档。
    public var volume: Double
    public var mode: AlarmMode
    /// 自定义分钟数；只在循环模式下用。
    public var intervalMinutes: Int
    /// 循环模式：时间段；只响一次：每个窗口的开始时刻就是响铃点（结束会被收成同一分钟）。
    public var windows: [AlarmWindow]
    /// 1 = 周日 … 7 = 周六（和 `Calendar` 一致）。
    public var weekdays: Set<Int>
    public var ringCount: Int
    public var ringSeconds: Double
    /// 可选：关联的专辑音频，到点时在 App 内播放。
    public var audio: AlarmAudio?

    public init(
        id: UUID = UUID(),
        name: String,
        isOn: Bool = true,
        tone: AlarmTone? = .bell,
        vibrates: Bool = true,
        volume: Double = 0.6,
        mode: AlarmMode = .interval,
        intervalMinutes: Int = 60,
        windows: [AlarmWindow] = [AlarmWindow(startMinutes: 9 * 60, endMinutes: 18 * 60)],
        weekdays: Set<Int> = Set(1...7),
        ringCount: Int = 1,
        ringSeconds: Double = AlarmLimits.defaultRingSeconds,
        audio: AlarmAudio? = nil
    ) {
        self.id = id
        self.name = name
        self.isOn = isOn
        self.tone = tone
        self.vibrates = vibrates
        self.volume = volume
        self.mode = mode
        self.intervalMinutes = intervalMinutes
        self.windows = windows
        self.weekdays = weekdays
        self.ringCount = ringCount
        self.ringSeconds = ringSeconds
        self.audio = audio
    }

    enum CodingKeys: String, CodingKey {
        case id, name, isOn, tone, vibrates, volume, mode
        case intervalMinutes, windows, weekdays, ringCount, ringSeconds, audio
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        isOn = try c.decodeIfPresent(Bool.self, forKey: .isOn) ?? true
        // 旧数据没有 tone 键 → 默认钟声；新数据显式存 null 表示不响铃。
        if c.contains(.tone) {
            tone = try c.decodeIfPresent(AlarmTone.self, forKey: .tone)
        } else {
            tone = .bell
        }
        vibrates = try c.decodeIfPresent(Bool.self, forKey: .vibrates) ?? true
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 0.6
        mode = try c.decodeIfPresent(AlarmMode.self, forKey: .mode) ?? .interval
        intervalMinutes = try c.decodeIfPresent(Int.self, forKey: .intervalMinutes) ?? 60
        windows = try c.decodeIfPresent([AlarmWindow].self, forKey: .windows) ?? []
        weekdays = try c.decodeIfPresent(Set<Int>.self, forKey: .weekdays) ?? Set(1...7)
        ringCount = try c.decodeIfPresent(Int.self, forKey: .ringCount) ?? 1
        ringSeconds = try c.decodeIfPresent(Double.self, forKey: .ringSeconds) ?? AlarmLimits.defaultRingSeconds
        audio = try c.decodeIfPresent(AlarmAudio.self, forKey: .audio)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(isOn, forKey: .isOn)
        // 必须用 encode 而不是 encodeIfPresent，否则 nil 会丢键，读回来又变成默认钟声。
        try c.encode(tone, forKey: .tone)
        try c.encode(vibrates, forKey: .vibrates)
        try c.encode(volume, forKey: .volume)
        try c.encode(mode, forKey: .mode)
        try c.encode(intervalMinutes, forKey: .intervalMinutes)
        try c.encode(windows, forKey: .windows)
        try c.encode(weekdays, forKey: .weekdays)
        try c.encode(ringCount, forKey: .ringCount)
        try c.encode(ringSeconds, forKey: .ringSeconds)
        try c.encodeIfPresent(audio, forKey: .audio)
    }

    public var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 实际响铃秒数：不超过铃声本身的长度；没选铃声时只给横幅留一点时间。
    public var effectiveRingSeconds: Double {
        guard let tone else { return 1.5 }
        if ringCount != 1 || tone == .gong || tone == .dew { return tone.duration(count: ringCount) }
        return min(max(ringSeconds, 0.5), AlarmLimits.toneSeconds)
    }

    public var isValid: Bool {
        let intervalOK = mode == .once || AlarmLimits.minuteRange.contains(intervalMinutes)
        return !trimmedName.isEmpty
            && intervalOK
            && AlarmLimits.counts.contains(ringCount)
            && !windows.isEmpty
            && windows.count <= AlarmLimits.maxWindows
            && windows.allSatisfy(\.isValid)
            && !weekdays.isEmpty
            && weekdays.allSatisfy { (1...7).contains($0) }
            && AlarmLimits.volumeRange.contains(volume)
    }

    /// 一天里响铃的时刻（距零点分钟数）。
    public var dailyMinutes: [Int] {
        guard mode == .once || intervalMinutes > 0 else { return [] }
        var minutes = Set<Int>()
        for window in windows where window.isValid {
            if mode == .once {
                minutes.insert(window.startMinutes)
                continue
            }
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
        intervalMinutes % 60 == 0 ? "每 \(intervalMinutes / 60) 小时" : "每 \(intervalMinutes) 分钟"
    }

    public var modeText: String {
        mode == .once ? "只响一次" : intervalText
    }

    public var toneText: String {
        tone?.title ?? "不响铃"
    }

    public var windowsText: String {
        if mode == .once {
            return windows.map { AlarmWindow.text($0.startMinutes) }.joined(separator: "、")
        }
        return windows.map(\.text).joined(separator: "、")
    }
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
