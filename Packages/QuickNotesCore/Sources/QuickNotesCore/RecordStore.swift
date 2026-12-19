import Foundation

/// Device-side JSON store for one quick-note module, one file per account.
///
/// Everything stays on the phone and is private to the account (`visibility` rules live in the
/// models, not here). The file is shared with the widget extension, so every call reads the file
/// again and writes go through `NSFileCoordinator`; writes are atomic and the file carries a schema
/// version so a later server sync can migrate it. `directory == nil` keeps the records in memory
/// (tests).
public final class RecordStore<Record: Codable & Identifiable & Sendable>: @unchecked Sendable where Record.ID: Sendable {
    private struct Envelope: Codable {
        var version: Int
        var records: [Record]
    }

    public static var schemaVersion: Int { 1 }

    private let lock = NSLock()
    private let directory: URL?
    private let name: String
    private let account: @Sendable () -> String?
    private var memory: [String: [Record]] = [:]

    public init(
        name: String,
        directory: URL? = QuickNotesShared.recordsDirectory(),
        account: @escaping @Sendable () -> String?
    ) {
        self.name = name
        self.directory = directory
        self.account = account
    }

    // MARK: Reading & writing

    public func all() -> [Record] {
        lock.lock()
        defer { lock.unlock() }
        return read(key: accountKey)
    }

    public func add(_ record: Record) {
        mutate { $0.append(record) }
    }

    public func replace(_ record: Record) {
        mutate { records in
            if let index = records.firstIndex(where: { $0.id == record.id }) {
                records[index] = record
            }
        }
    }

    public func remove(id: Record.ID) {
        mutate { $0.removeAll { $0.id == id } }
    }

    // MARK: Storage

    private var accountKey: String {
        let id = account() ?? ""
        return id.isEmpty ? "guest" : id
    }

    private func fileURL(for key: String) -> URL? {
        let safe = key.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? String($0) : "_" }.joined()
        return directory?
            .appendingPathComponent(safe, isDirectory: true)
            .appendingPathComponent("\(name).json")
    }

    private func read(key: String) -> [Record] {
        guard let url = fileURL(for: key) else { return memory[key] ?? [] }
        var result: [Record] = []
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            result = Self.decode(at: readURL) ?? []
        }
        return result
    }

    func mutate(_ change: (inout [Record]) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        let key = accountKey
        guard let url = fileURL(for: key) else {
            var records = memory[key] ?? []
            change(&records)
            memory[key] = records
            return
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordinationError) { writeURL in
            // 仅新文件可以从空数组开始，读取失败时保留原件。
            guard var records = Self.decode(at: writeURL) else { return }
            change(&records)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            if let data = try? encoder.encode(Envelope(version: Self.schemaVersion, records: records)) {
                try? data.write(to: writeURL, options: .atomic)
            }
        }
    }

    private static func decode(at url: URL) -> [Record]? {
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch CocoaError.fileReadNoSuchFile { return [] }
        catch { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let envelope = try? decoder.decode(Envelope.self, from: data),
              envelope.version <= schemaVersion else { return nil }
        return envelope.records
    }
}
