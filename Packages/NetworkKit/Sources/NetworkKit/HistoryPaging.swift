import Foundation

/// Walks a paged list whose total size is unknown. Pages are requested in concurrent batches
/// (instead of one after another) and consumed in page order, so the result matches a sequential
/// walk but needs about `pages / batch` round trips.
enum HistoryPaging {
    static func fetchAll<Row: Sendable>(
        pageSize: Int,
        maxPages: Int = 40,
        batch: Int = 4,
        id: (Row) -> String,
        fetch: @escaping @Sendable (Int) async throws -> [Row]
    ) async throws -> [Row] {
        var result: [Row] = []
        var seen = Set<String>()
        var start = 0
        while start < maxPages {
            let pages = Array(start..<min(start + batch, maxPages))
            let outcomes = await withTaskGroup(of: (Int, Result<[Row], Error>).self) { group in
                for page in pages {
                    group.addTask {
                        do { return (page, .success(try await fetch(page))) } catch { return (page, .failure(error)) }
                    }
                }
                var collected: [Int: Result<[Row], Error>] = [:]
                for await (page, outcome) in group { collected[page] = outcome }
                return collected
            }
            for page in pages {
                // A failing page only matters if the list had not ended before it: batches may
                // request a page or two past the end.
                let chunk = try outcomes[page]!.get()
                let fresh = chunk.filter { row in
                    let key = id(row)
                    return key.isEmpty || seen.insert(key).inserted
                }
                if fresh.isEmpty { return result }
                result.append(contentsOf: fresh)
                if chunk.count < pageSize { return result }
            }
            start += batch
        }
        return result
    }
}
