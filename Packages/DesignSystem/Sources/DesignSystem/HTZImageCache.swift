import CryptoKit
import Foundation
import UIKit

/// Shared cover/thumbnail cache. SwiftUI `AsyncImage` does not share bytes across views, so every
/// album-row cell would re-download the same cover. Covers also come back as short-lived signed
/// OSS URLs; those query strings change, so the cache is keyed by host + path (and path alone as
/// a fallback) and kept in memory plus on disk.
public enum HTZImageCache {
    public static func image(for url: URL) async -> UIImage? {
        await Store.shared.image(for: url)
    }

    /// Memory then disk, so list cells can paint on the first frame after a revisit.
    public static func cachedImage(for url: URL) -> UIImage? {
        Store.shared.cachedImage(for: url)
    }

    public static func prefetch(_ urls: [URL]) {
        let unique = Array(Set(urls))
        Task {
            await withTaskGroup(of: Void.self) { group in
                for url in unique {
                    group.addTask { _ = await image(for: url) }
                }
            }
        }
    }

    public static func remove(for url: URL) {
        Store.shared.remove(for: url)
    }

    public static func store(_ image: UIImage, for url: URL) {
        Store.shared.store(image, for: url)
    }

    public static func resetForTesting() {
        Store.shared.reset()
    }
}

private final class Store: @unchecked Sendable {
    static let shared = Store()

    private let memory = NSCache<NSString, UIImage>()
    private let lock = NSLock()
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private let session: URLSession
    private let directory: URL
    private let fileManager = FileManager.default

    private init() {
        memory.countLimit = 400
        memory.totalCostLimit = 80 * 1024 * 1024

        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        directory = caches.appendingPathComponent("htz.covers", isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config)
    }

    func cachedImage(for url: URL) -> UIImage? {
        let keys = cacheKeys(for: url)
        if let image = memoryImage(keys: keys) { return image }
        guard let data = diskData(keys: keys), let image = UIImage(data: data) else { return nil }
        remember(image, keys: keys, cost: data.count)
        return image
    }

    func image(for url: URL) async -> UIImage? {
        let keys = cacheKeys(for: url)
        if let cached = cachedImage(for: url) { return cached }

        let task = takeOrCreateTask(key: keys.last ?? keys[0], url: url, keys: keys)
        return await task.value
    }

    func remove(for url: URL) {
        let keys = cacheKeys(for: url)
        for key in keys {
            memory.removeObject(forKey: key as NSString)
            let file = directory.appendingPathComponent(filename(key))
            try? fileManager.removeItem(at: file)
        }
    }

    func store(_ image: UIImage, for url: URL) {
        remove(for: url)
        let keys = cacheKeys(for: url)
        let stored = thumbnail(image)
        let bytes = stored.jpegData(compressionQuality: 0.84) ?? Data()
        remember(stored, keys: keys, cost: bytes.count)
        if !bytes.isEmpty {
            writeDisk(bytes, keys: keys)
        }
    }

    func reset() {
        lock.lock()
        inflight.values.forEach { $0.cancel() }
        inflight.removeAll()
        lock.unlock()
        memory.removeAllObjects()
        try? fileManager.removeItem(at: directory)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func memoryImage(keys: [String]) -> UIImage? {
        for key in keys {
            if let image = memory.object(forKey: key as NSString) { return image }
        }
        return nil
    }

    private func remember(_ image: UIImage, keys: [String], cost: Int) {
        for key in keys {
            memory.setObject(image, forKey: key as NSString, cost: cost)
        }
    }

    private func takeOrCreateTask(key: String, url: URL, keys: [String]) -> Task<UIImage?, Never> {
        lock.lock()
        if let existing = inflight[key] {
            lock.unlock()
            return existing
        }
        let created = Task<UIImage?, Never> {
            defer { clearInflight(key) }
            return await download(url, keys: keys)
        }
        inflight[key] = created
        lock.unlock()
        return created
    }

    private func clearInflight(_ key: String) {
        lock.lock()
        inflight[key] = nil
        lock.unlock()
    }

    private func download(_ url: URL, keys: [String]) async -> UIImage? {
        if let cached = cachedImage(for: url) { return cached }
        do {
            let (data, response) = try await session.data(for: URLRequest(url: httpsIfNeeded(url)))
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return nil
            }
            guard let image = UIImage(data: data) else { return nil }
            let stored = thumbnail(image)
            let bytes = stored.jpegData(compressionQuality: 0.84) ?? data
            remember(stored, keys: keys, cost: bytes.count)
            writeDisk(bytes, keys: keys)
            return stored
        } catch {
            return nil
        }
    }

    private func diskData(keys: [String]) -> Data? {
        for key in keys {
            let file = directory.appendingPathComponent(filename(key))
            if let data = try? Data(contentsOf: file), !data.isEmpty { return data }
        }
        return nil
    }

    private func writeDisk(_ data: Data, keys: [String]) {
        guard let key = keys.last else { return }
        let file = directory.appendingPathComponent(filename(key))
        let temp = file.appendingPathExtension("tmp")
        do {
            try data.write(to: temp, options: .atomic)
            if fileManager.fileExists(atPath: file.path) {
                try fileManager.removeItem(at: file)
            }
            try fileManager.moveItem(at: temp, to: file)
        } catch {
            try? fileManager.removeItem(at: temp)
        }
    }

    private func thumbnail(_ image: UIImage) -> UIImage {
        let maxPixel: CGFloat = 600
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxPixel, longest > 0 else { return image }
        let ratio = maxPixel / longest
        let newSize = CGSize(width: (size.width * ratio).rounded(), height: (size.height * ratio).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: newSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}

/// Store builds block cleartext HTTP. OSS signed covers still arrive as `http`;
/// the same signature works over HTTPS.
private func httpsIfNeeded(_ url: URL) -> URL {
    guard url.scheme == "http",
          let host = url.host?.lowercased(),
          host.hasSuffix(".aliyuncs.com"),
          var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
        return url
    }
    parts.scheme = "https"
    return parts.url ?? url
}

/// Signed OSS URLs change their query string every hour; the object path stays the same.
private func cacheKeys(for url: URL) -> [String] {
    let path = url.path.isEmpty ? url.absoluteString : url.path
    let hosted = (url.host ?? "") + path
    if hosted == path { return [path] }
    return [hosted, path]
}

private func filename(_ key: String) -> String {
    SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
}
