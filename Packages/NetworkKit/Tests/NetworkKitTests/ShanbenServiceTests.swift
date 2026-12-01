import XCTest
@testable import NetworkKit

final class ShanbenServiceTests: XCTestCase {
    private func service(status: Int = 200, body: String, record: LockBox? = nil) -> ShanbenService {
        ShanbenService { target in
            record?.set(target)
            return (status, Data(body.utf8))
        }
    }

    final class LockBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: HTZAPI?
        func set(_ v: HTZAPI) { lock.lock(); value = v; lock.unlock() }
        func get() -> HTZAPI? { lock.lock(); defer { lock.unlock() }; return value }
    }

    func testStatsReadsTodayAndTotal() async throws {
        let s = service(body: #"{"code":200,"data":{"today":3,"total":120,"by_category":{"cat_wealth":2}}}"#)
        let stats = try await s.stats()
        XCTAssertEqual(stats, ShanbenStats(today: 3, total: 120))
    }

    func testDayCountsCountsTotalAndTags() async throws {
        let body = """
        {"code":200,"data":[
          {"id":"1","tag_ids":["tag_scene_housework"]},
          {"id":"2","tag_ids":["tag_scene_housework","tag_scene_family_time"]},
          {"id":"3","tag_ids":[]},
          {"id":"4"}
        ]}
        """
        let box = LockBox()
        let counts = try await service(body: body, record: box)
            .dayCounts(on: "2026-12-02", tagIDs: ["tag_scene_housework", "tag_scene_family_time"])
        XCTAssertEqual(counts.total, 4)
        XCTAssertEqual(counts.byTag["tag_scene_housework"], 2)
        XCTAssertEqual(counts.byTag["tag_scene_family_time"], 1)

        // 只问这一天
        guard case let .shanben(path, parameters)? = box.get() else { return XCTFail("no request") }
        XCTAssertEqual(path, "get/shanben/deeds")
        XCTAssertEqual(parameters["from"] as? String, "2026-12-02")
        XCTAssertEqual(parameters["to"] as? String, "2026-12-02")
    }

    func testDayCountsTreatsNullAsEmpty() async throws {
        let counts = try await service(body: #"{"code":200,"data":null}"#).dayCounts(on: "2026-12-02", tagIDs: ["t"])
        XCTAssertEqual(counts, ShanbenDayCounts(total: 0, byTag: ["t": 0]))
    }

    func testFailuresAreSplitIntoRetryableAndNot() async {
        func failure(_ svc: ShanbenService) async -> ShanbenError? {
            do { _ = try await svc.stats(); return nil } catch { return error as? ShanbenError }
        }
        let unauthorized = await failure(service(status: 401, body: "{}"))
        XCTAssertEqual(unauthorized, .unauthorized)
        let tokenInvalid = await failure(service(status: 200, body: #"{"code":20100}"#))
        XCTAssertEqual(tokenInvalid, .unauthorized)
        let server = await failure(service(status: 502, body: "bad gateway"))
        XCTAssertEqual(server, .server(status: 502))
        // 没有业务码的 4xx（后端还没上线新接口、网关错误页）按稍后重试，不当成「被拒绝」
        let plain404 = await failure(service(status: 404, body: "404 page not found"))
        XCTAssertEqual(plain404, .server(status: 404))
        XCTAssertEqual(plain404?.isRetryable, true)
        let rejected = await failure(service(status: 400, body: #"{"code":30011}"#))
        XCTAssertEqual(rejected, .rejected(code: 30011))
        XCTAssertEqual(rejected?.isRetryable, false)
        let garbage = await failure(service(status: 200, body: "not json"))
        XCTAssertEqual(garbage, .malformed)
        let offline = await failure(ShanbenService { _ in throw URLError(.notConnectedToInternet) })
        XCTAssertEqual(offline, .offline)
    }
}
