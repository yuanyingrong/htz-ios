import Foundation
import Moya
import XCTest
@testable import NetworkKit

/// 善本接口：请求发对了没有、失败怎么分类、读不全的数据会不会崩。不碰真实网络。
final class ShanbenServiceTests: XCTestCase {
    /// 记下发出去的请求，按预设返回。
    private final class Recorder: @unchecked Sendable {
        var targets: [HTZAPI] = []
        var responses: [(status: Int, body: String)] = []
        var failure: Error?

        func service() -> ShanbenService {
            ShanbenService(transport: { [self] target in
                targets.append(target)
                if let failure { throw failure }
                let next = responses.isEmpty ? (200, #"{"code":200,"data":null}"#) : responses.removeFirst()
                return (next.0, Data(next.1.utf8))
            })
        }
    }

    private func ok(_ data: String) -> (Int, String) { (200, #"{"code":200,"data":\#(data)}"#) }

    private func params(_ target: HTZAPI) -> [String: Any] {
        guard case let .shanben(_, parameters) = target else { return [:] }
        return parameters
    }

    private func path(_ target: HTZAPI) -> String { target.path }

    // MARK: 请求

    func testCreateDeedSendsEverythingTheServerNeeds() async throws {
        let r = Recorder()
        r.responses = [ok(#"{"id":"s1","client_id":"c1","content":"扶人过马路","occurred_date":"2026-11-25","visibility":"shared","created_at":1,"updated_at":2}"#)]
        let deed = try await r.service().createDeed(ShanbenDeedDraft(
            clientId: "c1", content: "扶人过马路", categoryIds: ["cat_convenient"], tagIds: ["tag_scene_travel"],
            occurredDate: "2026-11-25", visibility: "shared", photos: ["production/a"]
        ))

        XCTAssertEqual(deed.id, "s1")
        XCTAssertEqual(deed.clientId, "c1")
        let t = try XCTUnwrap(r.targets.first)
        XCTAssertEqual(path(t), "post/shanben/deed")
        XCTAssertEqual(t.method, .post)
        let p = params(t)
        XCTAssertEqual(p["client_id"] as? String, "c1")
        XCTAssertEqual(p["category_ids"] as? [String], ["cat_convenient"])
        XCTAssertEqual(p["tag_ids"] as? [String], ["tag_scene_travel"])
        XCTAssertEqual(p["occurred_date"] as? String, "2026-11-25")
        XCTAssertEqual(p["visibility"] as? String, "shared")
        XCTAssertEqual(p["photos"] as? [String], ["production/a"])
        XCTAssertEqual(p["source"] as? String, "app")
    }

    func testUpdateAndDeleteUseTheServerID() async throws {
        let r = Recorder()
        r.responses = [ok(#"{"id":"s1","content":"改过","occurred_date":"2026-11-25"}"#), ok("null")]
        let service = r.service()
        let draft = ShanbenDeedDraft(clientId: "c1", content: "改过", occurredDate: "2026-11-25", visibility: "private")
        _ = try await service.updateDeed(id: "s1", draft)
        try await service.deleteDeed(id: "s1")

        XCTAssertEqual(path(r.targets[0]), "put/shanben/deed")
        XCTAssertEqual(params(r.targets[0])["id"] as? String, "s1")
        XCTAssertEqual(params(r.targets[0])["visibility"] as? String, "private")
        XCTAssertEqual(path(r.targets[1]), "delete/shanben/deed")
        XCTAssertEqual(params(r.targets[1])["id"] as? String, "s1")
    }

    func testImportSendsABatchAndReadsPerItemResults() async throws {
        let r = Recorder()
        r.responses = [ok(#"[{"client_id":"a","id":"s1","created":true},{"client_id":"b","error":"content is empty or too long","created":false}]"#)]
        let drafts = [
            ShanbenDeedDraft(clientId: "a", content: "一", occurredDate: "2026-10-01", visibility: "private", source: "import"),
            ShanbenDeedDraft(clientId: "b", content: "", occurredDate: "2026-10-02", visibility: "private", source: "import"),
        ]
        let results = try await r.service().importDeeds(drafts)

        XCTAssertEqual(path(r.targets[0]), "post/shanben/deed/batch")
        let sent = try XCTUnwrap(params(r.targets[0])["deeds"] as? [[String: Any]])
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(sent[0]["source"] as? String, "import")
        XCTAssertEqual(results.map(\.clientId), ["a", "b"])
        XCTAssertTrue(results[0].succeeded)
        XCTAssertFalse(results[1].succeeded)
        XCTAssertEqual(results[1].error, "content is empty or too long")
    }

    func testMyDeedsAsksForOnePage() async throws {
        let r = Recorder()
        r.responses = [ok("[]")]
        let list = try await r.service().myDeeds(pageIndex: 2, pageSize: 100)
        XCTAssertEqual(list, [])
        XCTAssertEqual(path(r.targets[0]), "get/shanben/deeds")
        XCTAssertEqual(params(r.targets[0])["page_index"] as? Int, 2)
        XCTAssertEqual(params(r.targets[0])["page_size"] as? Int, 100)
    }

    func testUploadIsMultipartAndReturnsTheFileID() async throws {
        let r = Recorder()
        r.responses = [ok(#"{"file_id":"production/abc"}"#)]
        let id = try await r.service().uploadPhoto(Data([0xFF, 0xD8, 0xFF]))
        XCTAssertEqual(id, "production/abc")
        let t = try XCTUnwrap(r.targets.first)
        XCTAssertEqual(path(t), "post/shanben/photo/upload")
        guard case .uploadMultipart = t.task else { return XCTFail("上传必须是 multipart") }
        // multipart 由 Moya 自己带边界，不能强加 JSON 的 Content-Type
        XCTAssertNil(t.headers?["Content-Type"])
    }

    func testPhotoURLsOnlyAsksWhenThereIsSomethingToAskAbout() async throws {
        let r = Recorder()
        r.responses = [ok(#"{"urls":{"a":"https://oss/a","b":"https://oss/b"}}"#)]
        let service = r.service()
        let empty = try await service.photoURLs([])
        XCTAssertEqual(empty, [:])
        XCTAssertTrue(r.targets.isEmpty, "没有图片就不用发请求")

        let urls = try await service.photoURLs(["a", "b", "c"])
        XCTAssertEqual(urls, ["a": "https://oss/a", "b": "https://oss/b"], "看不见的 c 不在结果里，不是错误")
        XCTAssertEqual(params(r.targets[0])["file_ids"] as? [String], ["a", "b", "c"])
    }

    func testJSONRequestsKeepTheJSONContentTypeAndTheToken() {
        let target = HTZAPI.shanben(path: "get/shanben/tags", parameters: [:])
        XCTAssertEqual(target.headers?["Content-Type"], "application/json")
        XCTAssertEqual(target.baseURL, APIHost.main)
    }

    // MARK: 失败怎么分类

    func testNoNetworkMeansOfflineAndWorthRetrying() async {
        let r = Recorder()
        r.failure = URLError(.notConnectedToInternet)
        await assertThrows(ShanbenError.offline) { _ = try await r.service().categories() }
        XCTAssertTrue(ShanbenError.offline.isRetryable)

        r.failure = MoyaError.underlying(URLError(.timedOut), nil)
        await assertThrows(ShanbenError.offline) { _ = try await r.service().tags() }
    }

    func testExpiredLoginIsUnauthorizedAndNotRejected() async {
        let r = Recorder()
        r.responses = [(401, #"{"code":20100,"data":"token invalid"}"#)]
        await assertThrows(ShanbenError.unauthorized) { _ = try await r.service().categories() }
        // 即使状态码是 200，只要业务码是 token 无效也一样
        r.responses = [(200, #"{"code":20100,"data":"token invalid"}"#)]
        await assertThrows(ShanbenError.unauthorized) { _ = try await r.service().categories() }
        XCTAssertTrue(ShanbenError.unauthorized.isRetryable, "重新登录之后还应该能把没发出去的发出去")
    }

    func testServerErrorsAreRetryable() async {
        let r = Recorder()
        for status in [500, 502, 503] {
            r.responses = [(status, "<html>oops</html>")]
            await assertThrows(ShanbenError.server(status: status)) { _ = try await r.service().categories() }
        }
        XCTAssertTrue(ShanbenError.server(status: 502).isRetryable)
    }

    /// 服务端明确说「不行」（内容、日期、分类不合要求）：重试没有用，不能死循环。
    func testExplicitRejectionIsNotRetryable() async {
        let r = Recorder()
        r.responses = [(400, #"{"code":30001,"data":"content is empty or too long"}"#)]
        await assertThrows(ShanbenError.rejected(code: 30001)) {
            _ = try await r.service().createDeed(ShanbenDeedDraft(clientId: "c", content: "", occurredDate: "2026-11-25", visibility: "shared"))
        }
        r.responses = [(404, #"{"code":30404,"data":"deed not found"}"#)]
        await assertThrows(ShanbenError.rejected(code: 30404)) { try await r.service().deleteDeed(id: "gone") }

        XCTAssertFalse(ShanbenError.rejected(code: 30001).isRetryable)
        XCTAssertFalse(ShanbenError.malformed.isRetryable)
    }

    /// App 比后端先上线时，旧服务器对不认识的路径回纯文本的 404：不是服务端在拒绝，稍后再试。
    func testA4xxWithoutOurBusinessCodeIsNotARejection() async {
        let r = Recorder()
        for (status, body) in [(404, "404 page not found"), (400, "not even json"), (405, ""), (403, "<html>forbidden by proxy</html>"), (404, #"{"msg":"no route"}"#)] {
            r.responses = [(status, body)]
            await assertThrows(ShanbenError.server(status: status)) {
                _ = try await r.service().createDeed(ShanbenDeedDraft(clientId: "c", content: "x", occurredDate: "2026-11-25", visibility: "shared"))
            }
        }
        XCTAssertTrue(ShanbenError.server(status: 404).isRetryable, "稍后还会再试，学员的记录不会被标成被拒绝")
    }

    func testSuccessStatusWithAFailureCodeIsRejected() async {
        let r = Recorder()
        r.responses = [(200, #"{"code":30005,"data":"photos is invalid"}"#)]
        await assertThrows(ShanbenError.rejected(code: 30005)) { _ = try await r.service().categories() }
    }

    func testGarbageFromAnOKResponseIsMalformed() async {
        let r = Recorder()
        r.responses = [(200, "<html>captive portal</html>")]
        await assertThrows(ShanbenError.malformed) { _ = try await r.service().categories() }
        r.responses = [ok(#"{"not":"an array"}"#)]
        await assertThrows(ShanbenError.malformed) { _ = try await r.service().categories() }
        r.responses = [ok(#"{"file_id":""}"#)]
        await assertThrows(ShanbenError.malformed) { _ = try await r.service().uploadPhoto(Data([1])) }
    }

    // MARK: 解码

    func testCategoryTreeDecodesWithChildrenAndMissingFields() async throws {
        let r = Recorder()
        r.responses = [ok(#"""
        [{"id":"cat_wealth","parent_id":"","name":"财物帮助","description":"给人钱财","examples":["捐款","送礼"],"sort":10,
          "children":[{"id":"c1","parent_id":"cat_wealth","name":"捐款","examples":null,"sort":1,"children":[]}]},
         {"id":"cat_amends","name":"改过"}]
        """#)]
        let tree = try await r.service().categories()
        XCTAssertEqual(tree.map(\.name), ["财物帮助", "改过"])
        XCTAssertEqual(tree[0].examples, ["捐款", "送礼"])
        XCTAssertEqual(tree[0].children.first?.parentId, "cat_wealth")
        XCTAssertEqual(tree[0].children.first?.examples, [], "null 当成空")
        XCTAssertEqual(tree[1].children, [])
        XCTAssertEqual(tree[1].sort, 0)
    }

    func testNullListsDecodeAsEmpty() async throws {
        let r = Recorder()
        r.responses = [ok("null"), ok("null")]
        let tags = try await r.service().tags()
        XCTAssertEqual(tags, [])
        let deeds = try await r.service().myDeeds(pageIndex: 0)
        XCTAssertEqual(deeds, [])
    }

    func testRemoteDeedToleratesMissingArrays() async throws {
        let r = Recorder()
        r.responses = [ok(#"[{"id":"s1","content":"x","occurred_date":"2026-11-25","category_ids":null,"photos":null}]"#)]
        let deeds = try await r.service().myDeeds(pageIndex: 0)
        XCTAssertEqual(deeds[0].categoryIds, [])
        XCTAssertEqual(deeds[0].tagIds, [])
        XCTAssertEqual(deeds[0].photos, [])
        XCTAssertEqual(deeds[0].visibility, "shared")
    }

    // MARK: helper

    private func assertThrows(_ expected: ShanbenError, file: StaticString = #filePath, line: UInt = #line, _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("应该抛出 \(expected)", file: file, line: line)
        } catch let error as ShanbenError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("抛出了别的错误：\(error)", file: file, line: line)
        }
    }
}
