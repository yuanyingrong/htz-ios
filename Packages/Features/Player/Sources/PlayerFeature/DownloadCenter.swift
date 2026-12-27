import Foundation
import NetworkKit

public struct DownloadRecord: Equatable, Identifiable, Sendable {
    public enum State: Equatable, Sendable {
        case queued
        case downloading(Double)
        case paused
        case finished
        case failed(String)
    }

    public var id: String
    public var title: String
    public var sutraId: String
    public var albumName: String
    public var imageURL: String?
    public var lesson: Int
    public var remoteURL: URL?
    public var state: State
    /// Last known fraction (0...1); kept while paused or queued so the list can still show it.
    public var progress: Double = 0

    public init(
        id: String,
        title: String,
        sutraId: String = "",
        albumName: String = "",
        imageURL: String? = nil,
        lesson: Int = 0,
        remoteURL: URL? = nil,
        state: State
    ) {
        self.id = id
        self.title = title
        self.sutraId = sutraId
        self.albumName = albumName
        self.imageURL = imageURL
        self.lesson = lesson
        self.remoteURL = remoteURL
        self.state = state
    }

    public var itemId: String { id }
    public var isFinished: Bool { state == .finished }
}

/// What the caller knows about an episode when it asks for a download.
public struct DownloadRequest: Equatable, Sendable {
    public var itemId: String
    public var title: String
    public var sutraId: String
    public var albumName: String
    public var imageURL: String?
    public var lesson: Int
    public var remoteURL: URL
    public var originalLyricURL: URL?
    public var explanationLyricURL: URL?

    public init(
        itemId: String,
        title: String,
        sutraId: String,
        albumName: String,
        imageURL: String?,
        lesson: Int,
        remoteURL: URL,
        originalLyricURL: URL? = nil,
        explanationLyricURL: URL? = nil
    ) {
        self.originalLyricURL = originalLyricURL
        self.explanationLyricURL = explanationLyricURL
        self.itemId = itemId
        self.title = title
        self.sutraId = sutraId
        self.albumName = albumName
        self.imageURL = imageURL
        self.lesson = lesson
        self.remoteURL = remoteURL
    }
}

public final class DownloadCenter: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    public static let shared = DownloadCenter()

    private var backgroundCompletion: (() -> Void)?
    // 操作与系统回调串行提交，异步刷新地址不持锁。
    private let operations = NSLock()
    private var refreshing: [String: UUID] = [:]
    /// Signed audio URLs expire, so restarting a task asks for a fresh one first.
    public var urlRefresher: (@Sendable (DownloadRecord) async -> URL?)?
    private let lock = NSLock()
    private var records: [String: DownloadRecord] = [:]
    private var taskIDs: [Int: String] = [:]
    private var tasks: [String: URLSessionDownloadTask] = [:]
    private var continuations: [UUID: AsyncStream<[DownloadRecord]>.Continuation] = [:]
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: "cn.org.htz.next.downloads")
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = true
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    private var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HTZDownloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    private var metaURL: URL {
        folder.appendingPathComponent("meta.json")
    }

    private override init() {
        super.init()
        loadPersisted()
        session.getAllTasks { [weak self] pending in
            self?.restore(pending)
        }
        urlRefresher = { record in
            guard !record.sutraId.isEmpty else { return nil }
            return try? await LibraryAPI.fileURL(sutraId: record.sutraId, itemId: record.id).audioURL
        }
        backfillMissingLyrics()
    }

    public func reconnect(completion: @escaping () -> Void) {
        lock.lock()
        backgroundCompletion = completion
        lock.unlock()
        _ = session
    }

    private func restore(_ pending: [URLSessionTask]) {
        operations.lock()
        defer { operations.unlock() }
        for case let task as URLSessionDownloadTask in pending {
            guard let id = itemId(for: task), tasks[id] == nil,
                  task.state == .running || task.state == .suspended else { continue }
            tasks[id] = task
            if task.state == .running { transition(id, to: .downloading(0)) }
        }
    }

    public func recordsSnapshot() -> [DownloadRecord] {
        lock.lock()
        defer { lock.unlock() }
        return sortedRecords()
    }

    public func updates() -> AsyncStream<[DownloadRecord]> {
        AsyncStream { continuation in
            let id = UUID()
            lock.lock()
            continuations[id] = continuation
            let snapshot = sortedRecords()
            lock.unlock()
            continuation.yield(snapshot)
            continuation.onTermination = { [weak self] _ in
                self?.lock.lock()
                self?.continuations[id] = nil
                self?.lock.unlock()
            }
        }
    }

    private static let audioExtensions = ["mp3", "m4a", "aac", "mp4", "wav", "flac"]
    private static let minimumValidAudioBytes: Int64 = 1024

    public func localFile(for itemId: String) -> URL? {
        for ext in Self.audioExtensions {
            let url = fileURL(itemId, ext: ext)
            if Self.isValidAudioFile(at: url) {
                return url
            }
        }
        return nil
    }

    public func removeCorruptedAudio(for itemId: String) {
        for ext in Self.audioExtensions {
            try? FileManager.default.removeItem(at: fileURL(itemId, ext: ext))
        }
        lock.lock()
        let exists = records[itemId] != nil
        lock.unlock()
        if exists {
            transition(itemId, to: .failed("本地音频已损坏，请重新下载"))
            persist()
        }
    }

    /// Lyrics saved next to the audio so a downloaded episode still has subtitles offline.
    public func localLyric(for itemId: String, kind: LyricKind) -> URL? {
        let url = lyricFileURL(itemId, kind)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func saveLyric(_ data: Data, for itemId: String, kind: LyricKind) {
        try? data.write(to: lyricFileURL(itemId, kind), options: .atomic)
    }

    private func lyricFileURL(_ itemId: String, _ kind: LyricKind) -> URL {
        folder.appendingPathComponent("\(itemId).\(kind.rawValue).lrc")
    }

    /// 下载音频时同步落字幕；地址失效或缺失时再签发一次。已有字幕文件的种类会跳过。
    private func ensureLyrics(
        itemId: String,
        sutraId: String,
        original: URL?,
        explanation: URL?
    ) {
        Task {
            await self.storeLyrics(itemId: itemId, sutraId: sutraId, original: original, explanation: explanation)
        }
    }

    private func storeLyrics(
        itemId: String,
        sutraId: String,
        original: URL?,
        explanation: URL?
    ) async {
        await saveAvailableLyrics(itemId: itemId, original: original, explanation: explanation)
        guard ownsDownload(itemId), missingLyricFiles(itemId, original: original, explanation: explanation) else { return }
        guard !sutraId.isEmpty,
              let urls = try? await LibraryAPI.fileURL(sutraId: sutraId, itemId: itemId) else { return }
        await saveAvailableLyrics(
            itemId: itemId,
            original: urls.originalLyricURL,
            explanation: urls.explanationLyricURL
        )
    }

    private func saveAvailableLyrics(itemId: String, original: URL?, explanation: URL?) async {
        let pairs: [(LyricKind, URL?)] = [(.original, original), (.explanation, explanation)]
        for case let (kind, url?) in pairs where localLyric(for: itemId, kind: kind) == nil {
            guard ownsDownload(itemId) else { return }
            guard let data = await LyricFetcher.data(from: url), LyricFetcher.isUsableLyric(data) else { continue }
            guard ownsDownload(itemId) else { return }
            saveLyric(data, for: itemId, kind: kind)
        }
    }

    private func missingLyricFiles(_ itemId: String, original: URL?, explanation: URL?) -> Bool {
        if original != nil, localLyric(for: itemId, kind: .original) == nil { return true }
        if explanation != nil, localLyric(for: itemId, kind: .explanation) == nil { return true }
        return original == nil
            && explanation == nil
            && localLyric(for: itemId, kind: .original) == nil
            && localLyric(for: itemId, kind: .explanation) == nil
    }

    private func ownsDownload(_ itemId: String) -> Bool {
        lock.lock()
        let recorded = records[itemId] != nil
        lock.unlock()
        return recorded || localFile(for: itemId) != nil
    }

    private func backfillMissingLyrics() {
        let pending = recordsSnapshot().filter { record in
            record.isFinished
                && localLyric(for: record.id, kind: .original) == nil
                && localLyric(for: record.id, kind: .explanation) == nil
        }
        guard !pending.isEmpty else { return }
        Task {
            for record in pending {
                await self.storeLyrics(itemId: record.id, sutraId: record.sutraId, original: nil, explanation: nil)
            }
        }
    }

    public func download(_ request: DownloadRequest) {
        operations.lock()
        defer { operations.unlock() }
        refreshing[request.itemId] = nil
        let record = DownloadRecord(
            id: request.itemId,
            title: request.title,
            sutraId: request.sutraId,
            albumName: request.albumName,
            imageURL: request.imageURL,
            lesson: request.lesson,
            remoteURL: request.remoteURL,
            state: .queued
        )
        if localFile(for: request.itemId) != nil {
            set(record, state: .finished)
            persist()
            ensureLyrics(
                itemId: request.itemId,
                sutraId: request.sutraId,
                original: request.originalLyricURL,
                explanation: request.explanationLyricURL
            )
            return
        }
        lock.lock()
        let existing = tasks[request.itemId]
        lock.unlock()
        if let existing {
            existing.resume()
            set(record, state: .downloading(0))
            ensureLyrics(
                itemId: request.itemId,
                sutraId: request.sutraId,
                original: request.originalLyricURL,
                explanation: request.explanationLyricURL
            )
            return
        }
        set(record, state: .queued)
        ensureLyrics(
            itemId: request.itemId,
            sutraId: request.sutraId,
            original: request.originalLyricURL,
            explanation: request.explanationLyricURL
        )
        start(itemId: request.itemId, url: request.remoteURL)
    }

    public func pause(itemId: String) {
        operations.lock()
        defer { operations.unlock() }
        refreshing[itemId] = nil
        lock.lock()
        let task = tasks[itemId]
        lock.unlock()
        task?.suspend()
        transition(itemId, to: .paused)
        persist()
    }

    public func resume(itemId: String) {
        operations.lock()
        defer { operations.unlock() }
        guard refreshing[itemId] == nil else { return }
        lock.lock()
        let task = tasks[itemId]
        let record = records[itemId]
        lock.unlock()
        if let task {
            task.resume()
            transition(itemId, to: .downloading(0))
            return
        }
        guard let record else { return }
        ensureLyrics(itemId: itemId, sutraId: record.sutraId, original: nil, explanation: nil)
        transition(itemId, to: .queued)
        let requestID = UUID()
        refreshing[itemId] = requestID
        let refresh = urlRefresher
        Task {
            let fresh = await refresh?(record)
            self.finishRefresh(itemId, requestID: requestID, url: fresh ?? record.remoteURL)
        }
    }

    private func finishRefresh(_ id: String, requestID: UUID, url: URL?) {
        operations.lock()
        defer { operations.unlock() }
        guard refreshing[id] == requestID else { return }
        refreshing[id] = nil
        guard let url else {
            transition(id, to: .failed("获取下载地址失败"))
            return
        }
        lock.lock()
        guard records[id]?.state == .queued, tasks[id] == nil else { lock.unlock(); return }
        records[id]?.remoteURL = url
        lock.unlock()
        start(itemId: id, url: url)
    }

    public func cancel(itemId: String) {
        operations.lock()
        defer { operations.unlock() }
        refreshing[itemId] = nil
        lock.lock()
        taskIDs = taskIDs.filter { $0.value != itemId }
        let task = tasks[itemId]
        tasks[itemId] = nil
        lock.unlock()
        task?.cancel()
        transition(itemId, to: .failed("已取消"))
        persist()
    }

    public func delete(itemId: String) {
        delete(itemIds: [itemId])
    }

    public func delete(itemIds: [String]) {
        operations.lock()
        defer { operations.unlock() }
        let ids = Set(itemIds)
        refreshing = refreshing.filter { !ids.contains($0.key) }
        lock.lock()
        taskIDs = taskIDs.filter { !ids.contains($0.value) }
        let removed = itemIds.compactMap { tasks.removeValue(forKey: $0) }
        itemIds.forEach { records[$0] = nil }
        let snapshot = sortedRecords()
        let continuations = continuations.values
        lock.unlock()
        removed.forEach { $0.cancel() }
        itemIds.forEach { id in
            for ext in Self.audioExtensions {
                try? FileManager.default.removeItem(at: fileURL(id, ext: ext))
            }
            try? FileManager.default.removeItem(at: lyricFileURL(id, .original))
            try? FileManager.default.removeItem(at: lyricFileURL(id, .explanation))
        }
        continuations.forEach { $0.yield(snapshot) }
        persist()
    }

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        operations.lock()
        defer { operations.unlock() }
        guard let itemId = itemId(for: downloadTask), downloadTask.state != .suspended else { return }
        let fraction = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        transition(itemId, to: .downloading(fraction))
    }

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        operations.lock()
        defer { operations.unlock() }
        guard let itemId = itemId(for: downloadTask) else { return }
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            try? FileManager.default.removeItem(at: location)
            transition(itemId, to: .failed("下载失败（HTTP \(http.statusCode)）"))
            cleanupFinishedTask(itemId)
            return
        }
        if let mime = downloadTask.response?.mimeType?.lowercased(),
           mime.hasPrefix("text/") || mime.contains("json") || mime.contains("xml") || mime.contains("html") {
            try? FileManager.default.removeItem(at: location)
            transition(itemId, to: .failed("下载失败，返回内容不是音频"))
            cleanupFinishedTask(itemId)
            return
        }
        guard Self.isValidAudioFile(at: location) else {
            try? FileManager.default.removeItem(at: location)
            transition(itemId, to: .failed("下载文件无效，请重试"))
            cleanupFinishedTask(itemId)
            return
        }
        let ext = Self.resolvedExtension(for: downloadTask)
        let destination = fileURL(itemId, ext: ext)
        for oldExt in Self.audioExtensions {
            try? FileManager.default.removeItem(at: fileURL(itemId, ext: oldExt))
        }
        do {
            try FileManager.default.moveItem(at: location, to: destination)
            transition(itemId, to: .finished)
            lock.lock()
            let sutraId = records[itemId]?.sutraId ?? ""
            lock.unlock()
            ensureLyrics(itemId: itemId, sutraId: sutraId, original: nil, explanation: nil)
        } catch {
            transition(itemId, to: .failed(error.localizedDescription))
        }
        cleanupFinishedTask(itemId)
    }

    private func cleanupFinishedTask(_ itemId: String) {
        lock.lock()
        tasks[itemId] = nil
        taskIDs = taskIDs.filter { $0.value != itemId }
        lock.unlock()
        persist()
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        operations.lock()
        defer { operations.unlock() }
        // 用户主动删除/取消的任务已解除映射。系统取消也要清掉映射，允许再次重试。
        guard let error, let itemId = itemId(for: task) else { return }
        transition(itemId, to: .failed(error.localizedDescription))
        cleanupFinishedTask(itemId)
    }

    public func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            self.lock.lock()
            let completion = self.backgroundCompletion
            self.backgroundCompletion = nil
            self.lock.unlock()
            completion?()
        }
    }

    private func start(itemId: String, url: URL) {
        let task = session.downloadTask(with: url)
        lock.lock()
        taskIDs = taskIDs.filter { $0.value != itemId }
        taskIDs[task.taskIdentifier] = itemId
        tasks[itemId] = task
        lock.unlock()
        // 先保存系统任务编号，再放行下载，供进程被回收后重新关联。
        persist()
        task.resume()
    }

    private func fileURL(_ itemId: String, ext: String = "mp3") -> URL {
        folder.appendingPathComponent("\(itemId).\(ext)")
    }

    private static func resolvedExtension(for task: URLSessionDownloadTask) -> String {
        let candidates = [
            task.response?.suggestedFilename.map { ($0 as NSString).pathExtension },
            task.originalRequest?.url?.pathExtension
        ]
        for candidate in candidates {
            if let ext = candidate?.lowercased(), audioExtensions.contains(ext) {
                return ext
            }
        }
        return "mp3"
    }

    private static func isValidAudioFile(at url: URL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int64 else { return false }
        return size >= minimumValidAudioBytes
    }

    private func itemId(for task: URLSessionTask) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return taskIDs[task.taskIdentifier]
    }

    /// Caller must hold `lock`.
    private func sortedRecords() -> [DownloadRecord] {
        records.values.sorted {
            if $0.albumName != $1.albumName { return $0.albumName < $1.albumName }
            if $0.lesson != $1.lesson { return $0.lesson < $1.lesson }
            return $0.title < $1.title
        }
    }

    private func set(_ record: DownloadRecord, state: DownloadRecord.State) {
        var record = record
        record.state = state
        mutate(record.id) { _ in record }
    }

    private func transition(_ itemId: String, to state: DownloadRecord.State) {
        mutate(itemId) { existing in
            guard var record = existing else { return nil }
            record.state = state
            return record
        }
    }

    private func mutate(_ itemId: String, _ change: (DownloadRecord?) -> DownloadRecord?) {
        lock.lock()
        guard var updated = change(records[itemId]) else { lock.unlock(); return }
        switch updated.state {
        case let .downloading(fraction) where fraction > 0: updated.progress = fraction
        case .finished: updated.progress = 1
        default: break
        }
        records[itemId] = updated
        let snapshot = sortedRecords()
        let continuations = continuations.values
        lock.unlock()
        continuations.forEach { $0.yield(snapshot) }
    }

    private func loadPersisted() {
        if let data = try? Data(contentsOf: metaURL),
           let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            for row in rows {
                guard let id = row["id"] as? String else { continue }
                if let taskID = row["taskID"] as? Int { taskIDs[taskID] = id }
                let remote = (row["remoteURL"] as? String).flatMap(URL.init)
                let finished = localFile(for: id) != nil
                guard finished || remote != nil else { continue }
                records[id] = DownloadRecord(
                    id: id,
                    title: row["title"] as? String ?? id,
                    sutraId: row["sutraId"] as? String ?? "",
                    albumName: row["albumName"] as? String ?? "",
                    imageURL: row["imageURL"] as? String,
                    lesson: row["lesson"] as? Int ?? 0,
                    remoteURL: remote,
                    state: finished ? .finished : .paused
                )
            }
        }
        if let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            for file in files where Self.audioExtensions.contains(file.pathExtension.lowercased()) && Self.isValidAudioFile(at: file) {
                let id = file.deletingPathExtension().lastPathComponent
                if records[id] == nil {
                    records[id] = DownloadRecord(id: id, title: id, state: .finished)
                }
            }
        }
    }

    private func persist() {
        lock.lock()
        let identifiers = Dictionary(taskIDs.map { ($0.value, $0.key) }, uniquingKeysWith: max)
        let rows: [[String: Any]] = records.values.map { record in
            var row: [String: Any] = [
                "id": record.id,
                "title": record.title,
                "sutraId": record.sutraId,
                "albumName": record.albumName,
                "lesson": record.lesson
            ]
            if let taskID = identifiers[record.id] { row["taskID"] = taskID }
            if let image = record.imageURL { row["imageURL"] = image }
            if let remote = record.remoteURL?.absoluteString { row["remoteURL"] = remote }
            return row
        }
        lock.unlock()
        guard let data = try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]) else { return }
        try? data.write(to: metaURL, options: .atomic)
    }
}

enum LyricFetcher {
    static func data(from url: URL) async -> Data? {
        var request = URLRequest(url: MediaTime.ossURL(url.absoluteString) ?? url)
        request.timeoutInterval = 20
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              !data.isEmpty else { return nil }
        return data
    }

    static func decode(_ data: Data) -> String {
        if let text = String(data: data, encoding: .utf8), !text.contains("\u{FFFD}") {
            return text
        }
        let gbk = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        return String(data: data, encoding: gbk) ?? String(decoding: data, as: UTF8.self)
    }

    static func isUsableLyric(_ data: Data) -> Bool {
        !LyricParser.lines(from: decode(data)).isEmpty
    }
}
