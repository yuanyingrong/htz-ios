import XCTest
@testable import NetworkKit

final class HistoryPagingTests: XCTestCase {
    private struct Row: Sendable, Equatable { var id: String }

    private struct Boom: Error {}

    /// A server with `total` rows (ids "0"..."total-1"), 5 per page; pages past the end are empty.
    private func pager(total: Int, pageSize: Int = 5, requested: LockedPages? = nil) -> @Sendable (Int) async throws -> [Row] {
        { page in
            requested?.add(page)
            let lower = page * pageSize
            guard lower < total else { return [] }
            return (lower..<min(lower + pageSize, total)).map { Row(id: "\($0)") }
        }
    }

    final class LockedPages: @unchecked Sendable {
        private let lock = NSLock()
        private var pages: [Int] = []
        func add(_ page: Int) { lock.lock(); pages.append(page); lock.unlock() }
        var all: [Int] { lock.lock(); defer { lock.unlock() }; return pages.sorted() }
    }

    func testReturnsEveryRowInPageOrderAcrossBatches() async throws {
        let rows = try await HistoryPaging.fetchAll(pageSize: 5, batch: 2, id: { (r: Row) in r.id }, fetch: pager(total: 23))
        XCTAssertEqual(rows.map(\.id), (0..<23).map(String.init))
    }

    func testStopsAfterTheBatchHoldingTheShortPage() async throws {
        let requested = LockedPages()
        _ = try await HistoryPaging.fetchAll(pageSize: 5, batch: 4, id: { (r: Row) in r.id }, fetch: pager(total: 7, requested: requested))
        XCTAssertEqual(requested.all, [0, 1, 2, 3])
    }

    func testExactMultipleOfPageSizeEndsOnEmptyPage() async throws {
        let rows = try await HistoryPaging.fetchAll(pageSize: 5, batch: 3, id: { (r: Row) in r.id }, fetch: pager(total: 10))
        XCTAssertEqual(rows.count, 10)
    }

    func testRepeatedLastPageIsDropped() async throws {
        let rows = try await HistoryPaging.fetchAll(pageSize: 2, batch: 3, id: { (r: Row) in r.id }) { page in
            page == 0 ? [Row(id: "a"), Row(id: "b")] : [Row(id: "c"), Row(id: "d")]
        }
        // Pages 1, 2, ... all return the same rows: the repeat is treated as the end.
        XCTAssertEqual(rows.map(\.id), ["a", "b", "c", "d"])
    }

    func testFailureAfterTheEndIsIgnoredButEarlierFailureThrows() async throws {
        let rows = try await HistoryPaging.fetchAll(pageSize: 5, batch: 4, id: { (r: Row) in r.id }) { page in
            if page >= 2 { throw Boom() }
            return page == 0 ? (0..<5).map { Row(id: "\($0)") } : [Row(id: "5")]
        }
        XCTAssertEqual(rows.count, 6)

        do {
            _ = try await HistoryPaging.fetchAll(pageSize: 5, batch: 4, id: { (r: Row) in r.id }) { page in
                if page == 1 { throw Boom() }
                return (0..<5).map { Row(id: "\(page)-\($0)") }
            }
            XCTFail("a failing page inside the list must fail the load")
        } catch is Boom {}
    }

    func testFillingGapsUsesWhatTheDeviceAlreadyKnows() {
        let store = LocalHistory(fileURL: nil)
        store.storeServerRows([
            ListenHistoryItem(id: "1", sutraItemId: "a", sutraId: "s", title: "甲", sutraName: "专辑", cover: "c.png", lastPosition: 1, createdAt: 10)
        ])
        let bare = ListenHistoryItem(id: "9", sutraItemId: "a", sutraId: "", title: "", sutraName: "", cover: "", lastPosition: 5, createdAt: 20)
        let unknown = ListenHistoryItem(id: "8", sutraItemId: "z", sutraId: "", title: "", sutraName: "", cover: "", lastPosition: 5, createdAt: 20)
        let filled = store.fillingGaps(in: [bare, unknown])
        XCTAssertEqual(filled[0].title, "甲")
        XCTAssertEqual(filled[0].sutraName, "专辑")
        XCTAssertEqual(filled[0].sutraId, "s")
        XCTAssertEqual(filled[0].cover, "c.png")
        XCTAssertEqual(filled[0].lastPosition, 5)
        XCTAssertEqual(filled[1].title, "")
    }
}
