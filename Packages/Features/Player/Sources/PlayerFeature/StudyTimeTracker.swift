import Foundation
import NetworkKit

/// Accumulates how long audio was actually playing, per day and per account.
///
/// Mirrors the Android `play_duration_ms` bookkeeping: wall-clock time while playing, so
/// background/lock-screen listening counts and playback rate does not inflate it.
/// Totals are cumulative per day, which keeps server uploads idempotent (the server merges with MAX).
public final class StudyTimeTracker: @unchecked Sendable {
    public static let shared = StudyTimeTracker()

    public enum Report: Equatable, Sendable {
        case none
        case due
    }

    private let lock = NSLock()
    private let defaults: UserDefaults
    private let now: @Sendable () -> TimeInterval
    private let userId: @Sendable () -> String?
    private let reportInterval: TimeInterval
    private var lastTick: TimeInterval?
    private var wasPlaying = false
    private var lastReport: TimeInterval = 0
    /// Longest gap between two ticks still counted as continuous playback.
    private let maxGap: TimeInterval = 2

    init(
        defaults: UserDefaults = .standard,
        now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        userId: @escaping @Sendable () -> String? = { AuthManager.shared.unionid },
        reportInterval: TimeInterval = 60
    ) {
        self.defaults = defaults
        self.now = now
        self.userId = userId
        self.reportInterval = reportInterval
    }

    /// Call on every player-state update. Returns `.due` when the totals should be uploaded.
    /// `albumName` is the sutra/album being heard; recorded for the day so 养气功课可同步到「经典学习」名称。
    public func tick(isPlaying: Bool, albumName: String? = nil) -> Report {
        lock.lock()
        defer { lock.unlock() }
        let current = now()
        var report = Report.none
        if isPlaying, wasPlaying, let last = lastTick {
            let delta = current - last
            if delta > 0, delta <= maxGap { add(seconds: delta, albumName: albumName) }
        } else if isPlaying, let name = Self.normalizedAlbumName(albumName),
                  !Self.isExcludedFromClassicStudy(name) {
            // 刚开播还没攒够间隔时也记下专辑，避免只听了几秒就切走导致没有名字。
            rememberAlbum(name)
        }
        if wasPlaying, !isPlaying {
            report = .due
        } else if isPlaying, current - lastReport >= reportInterval {
            report = .due
        }
        if report == .due { lastReport = current }
        wasPlaying = isPlaying
        lastTick = current
        return report
    }

    /// Per-day totals (`yyyy-MM-dd` → ms) for this account.
    public func totals() -> [String: Int] {
        lock.lock()
        defer { lock.unlock() }
        return load()
    }

    /// Album names heard today that count toward 经典学习（助眠专辑已排除；顺序保留、去重）.
    public func albumNames(on day: String? = nil) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        let key = day ?? Self.dayKey(Date())
        return (loadAlbums()[key] ?? []).filter { !Self.isExcludedFromClassicStudy($0) }
    }

    /// Per-day play ms that count toward 养气功课 / 十年持志「经典学习」（不含助眠专辑）.
    public func classicTotals() -> [String: Int] {
        lock.lock()
        defer { lock.unlock() }
        return loadClassic()
    }

    /// The most recent `days` days that have data, used for uploads.
    public func recentTotals(days: Int = 2) -> [String: Int] {
        let all = totals()
        let keys = Self.recentKeys(days: days)
        return all.filter { keys.contains($0.key) && $0.value > 0 }
    }

    // MARK: Storage

    private var storageKey: String? {
        guard let id = userId(), !id.isEmpty else { return nil }
        return "study.playMs.\(id)"
    }

    private var albumsStorageKey: String? {
        guard let id = userId(), !id.isEmpty else { return nil }
        return "study.playAlbums.\(id)"
    }

    private var classicStorageKey: String? {
        guard let id = userId(), !id.isEmpty else { return nil }
        return "study.classicPlayMs.\(id)"
    }

    private func load() -> [String: Int] {
        guard let key = storageKey else { return [:] }
        return (defaults.dictionary(forKey: key) as? [String: Int]) ?? [:]
    }

    private func loadClassic() -> [String: Int] {
        guard let key = classicStorageKey else { return [:] }
        return (defaults.dictionary(forKey: key) as? [String: Int]) ?? [:]
    }

    private func loadAlbums() -> [String: [String]] {
        guard let key = albumsStorageKey else { return [:] }
        return (defaults.dictionary(forKey: key) as? [String: [String]]) ?? [:]
    }

    private func add(seconds: TimeInterval, albumName: String?) {
        guard let key = storageKey else { return }
        // 升级后第一次记账：用当时总时长垫底，避免经典学习分钟突然归零。
        seedClassicFromTotalsIfNeeded()
        var all = (defaults.dictionary(forKey: key) as? [String: Int]) ?? [:]
        let day = Self.dayKey(Date())
        let ms = Int((seconds * 1000).rounded())
        all[day, default: 0] += ms
        defaults.set(all, forKey: key)
        let name = Self.normalizedAlbumName(albumName)
        // 助眠专辑仍计入首页学习统计，但不进「经典学习」分钟和专辑名。
        if let name, Self.isExcludedFromClassicStudy(name) {
            return
        }
        if let classicKey = classicStorageKey {
            var classic = (defaults.dictionary(forKey: classicKey) as? [String: Int]) ?? [:]
            classic[day, default: 0] += ms
            defaults.set(classic, forKey: classicKey)
        }
        if let name {
            rememberAlbum(name, day: day)
        }
    }

    private func seedClassicFromTotalsIfNeeded() {
        guard let key = classicStorageKey, defaults.object(forKey: key) == nil else { return }
        defaults.set(load(), forKey: key)
    }

    private func rememberAlbum(_ name: String, day: String = dayKey(Date())) {
        guard let key = albumsStorageKey else { return }
        if Self.isExcludedFromClassicStudy(name) { return }
        var all = loadAlbums()
        var names = all[day] ?? []
        if !names.contains(name) {
            names.append(name)
            all[day] = names
            defaults.set(all, forKey: key)
        }
    }

    private static func normalizedAlbumName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 「黄庭禅静心助眠养生」及带括号后缀的同名专辑，不算经典学习。
    static func isExcludedFromClassicStudy(_ albumName: String) -> Bool {
        albumName.contains("静心助眠养生")
    }

    static func dayKey(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func recentKeys(days: Int) -> Set<String> {
        let calendar = Calendar.current
        return Set((0..<max(days, 1)).compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: Date()).map(dayKey)
        })
    }
}
