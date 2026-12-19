import Foundation

/// Last favorites list from the server, kept on device so「我的收藏」can paint immediately
/// (same idea as `LocalHistory.cachedRows`, without the pending-upload path).
public final class LocalFavorites: @unchecked Sendable {
    public static let shared = LocalFavorites()

    private struct Snapshot: Codable {
        var items: [FavoriteItem] = []
    }

    private let lock = NSLock()
    private var snapshot = Snapshot()
    private let fileURL: URL?

    /// `fileURL == nil` keeps everything in memory (tests).
    init(fileURL: URL? = LocalFavorites.defaultFileURL()) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode(Snapshot.self, from: data) {
            snapshot = saved
        }
    }

    private static func defaultFileURL() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("HTZFavorites.json")
    }

    public func replace(_ items: [FavoriteItem]) {
        lock.lock()
        snapshot.items = items
        let data = encoded()
        lock.unlock()
        write(data)
    }

    public func cached() -> [FavoriteItem] {
        lock.lock()
        defer { lock.unlock() }
        return snapshot.items
    }

    public func remove(serverId: String) {
        guard !serverId.isEmpty else { return }
        lock.lock()
        snapshot.items.removeAll { $0.serverId == serverId || $0.id == serverId }
        let data = encoded()
        lock.unlock()
        write(data)
    }

    public func removeAll() {
        lock.lock()
        snapshot.items = []
        let data = encoded()
        lock.unlock()
        write(data)
    }

    private func encoded() -> Data? {
        try? JSONEncoder().encode(snapshot)
    }

    private func write(_ data: Data?) {
        guard let data, let fileURL else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
