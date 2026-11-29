import ComposableArchitecture
import XCTest
import NetworkKit
@testable import QuickNotes

/// 把善本的同步直接打到真实的 sutra 后端上，验证 Swift 这边发的请求、读的响应和 Go 那边对得上。
///
/// 默认跳过（CI 里没有后端）。本机跑法：先启动 sutra 的 api-server，再
///   TEST_RUNNER_SHANBEN_LOCAL_API=http://127.0.0.1:9100 \
///   TEST_RUNNER_SHANBEN_LOCAL_TOKEN=<学员 token> TEST_RUNNER_SHANBEN_OTHER_TOKEN=<另一个学员 token> \
///   xcodebuild test … -only-testing:QuickNotesTests/DeedSyncContractTests
/// 用的是一次性的用户和数据，不碰线上。
final class DeedSyncContractTests: XCTestCase {
    private var base: URL!
    private var token = ""
    private var otherToken = ""

    override func setUpWithError() throws {
        let env = ProcessInfo.processInfo.environment
        guard let api = env["SHANBEN_LOCAL_API"], let url = URL(string: api),
              let mine = env["SHANBEN_LOCAL_TOKEN"], let other = env["SHANBEN_OTHER_TOKEN"]
        else { throw XCTSkip("没有设置 SHANBEN_LOCAL_API / SHANBEN_LOCAL_TOKEN / SHANBEN_OTHER_TOKEN，跳过真实后端的契约测试") }
        base = url
        token = mine
        otherToken = other
    }

    // MARK: 真实的传输层：和 App 里一样的路径和参数，只是换成本机地址

    private func transport(token: String) -> ShanbenService.Transport {
        let base = base!
        return { target in
            var request = URLRequest(url: base.appendingPathComponent(target.path))
            request.httpMethod = "POST"
            request.setValue(token, forHTTPHeaderField: "token")
            switch target {
            case let .shanben(_, parameters):
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: parameters)
            case let .shanbenUpload(data):
                let boundary = "Boundary-\(UUID().uuidString)"
                request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
                var body = Data()
                body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"photo.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8))
                body.append(data)
                body.append(Data("\r\n--\(boundary)--\r\n".utf8))
                request.httpBody = body
            default:
                XCTFail("不是善本请求")
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
        }
    }

    private func client(token: String? = nil) -> ShanbenClient {
        let service = ShanbenService(transport: transport(token: token ?? self.token))
        return ShanbenClient(
            categories: { try await service.categories() },
            tags: { try await service.tags() },
            createDeed: { try await service.createDeed($0) },
            importDeeds: { try await service.importDeeds($0) },
            updateDeed: { try await service.updateDeed(id: $0, $1) },
            deleteDeed: { try await service.deleteDeed(id: $0) },
            myDeeds: { try await service.myDeeds(pageIndex: $0, pageSize: $1) },
            uploadPhoto: { try await service.uploadPhoto($0) },
            photoURLs: { try await service.photoURLs($0) }
        )
    }

    private func engine(_ store: DeedStoreClient, token: String? = nil) -> DeedSyncEngine {
        DeedSyncEngine(store: store, shanben: client(token: token))
    }

    /// 一个不会和别的测试撞的 UUID，内容里带上它，方便在服务端上认出来。
    private func entry(_ content: String, at: Date = Date(), sync: DeedSyncState = .pendingCreate,
                       visibility: DeedVisibility = .shared, kind: DeedKind? = nil, source: DeedSource = .app) -> DeedEntry {
        DeedEntry(id: UUID(), content: content, kind: kind, occurredAt: at, createdAt: at, updatedAt: at,
                  visibility: visibility, sync: sync, source: source)
    }

    private func jpeg() -> Data {
        // 够 http.DetectContentType 认出是 JPEG 的最小内容
        Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00]) + Data(repeating: 1, count: 64)
    }

    // MARK: 测试

    func testCategoriesAndTagsMatchWhatTheEditorExpects() async throws {
        let c = client()
        let tree = try await c.categories()
        let tags = try await c.tags()

        // 四施和改过的 id 必须和 DeedKind 对得上，旧记录靠它找到分类
        for kind in DeedKind.allCases {
            XCTAssertTrue(tree.contains { $0.id == kind.categoryID }, "服务端缺 \(kind.categoryID)")
        }
        XCTAssertTrue(tree.allSatisfy { !$0.name.isEmpty })
        XCTAssertFalse(tree.first(where: { $0.id == "cat_wealth" })?.examples.isEmpty ?? true)
        XCTAssertEqual(Set(tags.map(\.group)), ["scene", "beneficiary", "relation"])
    }

    func testFullRoundTripBetweenTwoPhones() async throws {
        let stamp = String(UUID().uuidString.prefix(8))
        let day = Date()
        let phoneA = DeedStoreClient.testValue
        let phoneB = DeedStoreClient.testValue
        let a = engine(phoneA)
        let b = engine(phoneB)

        // A：记两条（一条公开带四施标签，一条私密），再带一张图
        let photoID = try await client().uploadPhoto(jpeg())
        var shared = entry("契约测试-公开-\(stamp)", at: day, kind: .convenience)
        shared.tagIDs = ["tag_scene_travel"]
        shared.photos = [photoID]
        let secret = entry("契约测试-私密-\(stamp)", at: day, visibility: .private)
        phoneA.add(shared)
        phoneA.add(secret)

        let first = await a.run()
        XCTAssertNil(first.stoppedBy, "\(String(describing: first.stoppedBy))")
        XCTAssertEqual(first.pushed, 2)
        XCTAssertEqual(first.rejected, 0)
        XCTAssertTrue(phoneA.allIncludingDeleted().allSatisfy { $0.sync == .synced && $0.serverID != nil })

        // 再跑一次：不会重复
        let again = await a.run()
        XCTAssertEqual(again.pushed, 0)
        let serverSide = try await client().myDeeds(0, 100).filter { $0.content.contains(stamp) }
        XCTAssertEqual(serverSide.count, 2)
        let remoteShared = try XCTUnwrap(serverSide.first { $0.content.contains("公开") })
        XCTAssertEqual(remoteShared.clientId.lowercased(), shared.id.uuidString.lowercased())
        XCTAssertEqual(remoteShared.categoryIds, ["cat_convenient"], "四施标签变成了服务端分类")
        XCTAssertEqual(remoteShared.tagIds, ["tag_scene_travel"])
        XCTAssertEqual(remoteShared.photos, [photoID])
        XCTAssertEqual(remoteShared.visibility, "shared")
        XCTAssertEqual(serverSide.first { $0.content.contains("私密") }?.visibility, "private")

        // B：一台全新的手机，登录后拉回来
        let pulled = await b.run()
        XCTAssertNil(pulled.stoppedBy)
        let onB = phoneB.all().filter { $0.content.contains(stamp) }
        XCTAssertEqual(onB.count, 2, "换手机，数据还在")
        let sharedOnB = try XCTUnwrap(onB.first { $0.content.contains("公开") })
        XCTAssertEqual(sharedOnB.id, shared.id, "两边认得是同一条")
        XCTAssertEqual(sharedOnB.kind, .convenience)
        XCTAssertEqual(sharedOnB.photos, [photoID])
        XCTAssertEqual(sharedOnB.visibility, .shared)
        XCTAssertEqual(onB.first { $0.content.contains("私密") }?.visibility, .private)

        // 私密的别人看不到，公开的看得到（善本圈）
        let circle = try await circleContents(token: otherToken)
        XCTAssertTrue(circle.contains { $0.contains("公开-\(stamp)") }, "公开的出现在善本圈")
        XCTAssertFalse(circle.contains { $0.contains("私密-\(stamp)") }, "私密的不能出现在善本圈")

        // A 改了公开那条并改成私密 → B 拉到
        var edited = try XCTUnwrap(phoneA.all().first { $0.id == shared.id })
        edited.content = "契约测试-已修改-\(stamp)"
        edited.visibility = .private
        edited.updatedAt = Date().addingTimeInterval(5)
        edited.sync = .pendingUpdate
        phoneA.replace(edited)
        let updated = await a.run()
        XCTAssertEqual(updated.pushed, 1)
        XCTAssertNil(updated.stoppedBy)
        // 服务端 updated_at 是秒，B 上的 updatedAt 比它小才会被覆盖；等一秒再拉
        try await Task.sleep(nanoseconds: 1_200_000_000)
        _ = await b.run()
        let editedOnB = phoneB.all().first { $0.id == shared.id }
        XCTAssertEqual(editedOnB?.content, "契约测试-已修改-\(stamp)")
        XCTAssertEqual(editedOnB?.visibility, .private)
        let circleAfter = try await circleContents(token: otherToken)
        XCTAssertFalse(circleAfter.contains { $0.contains(stamp) }, "改成私密后立刻从善本圈消失")

        // A 删了一条 → 服务端删 → B 拉到后也删
        phoneA.remove(secret.id)
        XCTAssertNil(phoneA.all().first { $0.id == secret.id })
        let deleted = await a.run()
        XCTAssertEqual(deleted.pushed, 1)
        XCTAssertNil(phoneA.allIncludingDeleted().first { $0.id == secret.id })
        _ = await b.run()
        XCTAssertNil(phoneB.all().first { $0.id == secret.id }, "在别的手机上删了，这边也跟着没有")

        // 收尾：把剩下的也删掉，不留测试数据
        phoneA.remove(shared.id)
        _ = await a.run()
        let left = try await client().myDeeds(0, 100).filter { $0.content.contains(stamp) }
        XCTAssertTrue(left.isEmpty)
    }

    func testOldLocalRecordsImportAsPrivateInOneBatch() async throws {
        let stamp = String(UUID().uuidString.prefix(8))
        let store = DeedStoreClient.testValue
        let e = engine(store)
        store.add(entry("契约测试-旧记录一-\(stamp)", sync: .localOnly, visibility: .private, kind: .wealth))
        store.add(entry("契约测试-旧记录二-\(stamp)", sync: .localOnly, visibility: .private))

        _ = await e.run()
        let before = try await client().myDeeds(0, 100).filter { $0.content.contains(stamp) }
        XCTAssertTrue(before.isEmpty, "没同意之前一个字都不能传")

        XCTAssertEqual(e.queueLocalForImport(), 2)
        let report = await e.run()
        XCTAssertNil(report.stoppedBy)
        XCTAssertEqual(report.pushed, 2)
        let after = try await client().myDeeds(0, 100).filter { $0.content.contains(stamp) }
        XCTAssertEqual(after.count, 2)
        XCTAssertTrue(after.allSatisfy { $0.visibility == "private" && $0.source == "import" })
        XCTAssertEqual(after.first { $0.content.contains("一") }?.categoryIds, ["cat_wealth"], "旧记录的四施标签对上了服务端分类")
        let circle = try await circleContents(token: otherToken)
        XCTAssertFalse(circle.contains { $0.contains(stamp) }, "导入的旧记录不会被突然公开")

        // 导入再跑一遍：幂等
        store.allIncludingDeleted().forEach { var x = $0; x.sync = .pendingCreate; store.put(x) }
        _ = await e.run()
        let twice = try await client().myDeeds(0, 100).filter { $0.content.contains(stamp) }
        XCTAssertEqual(twice.count, 2, "重复导入不会重复")

        store.allIncludingDeleted().forEach { store.remove($0.id) }
        _ = await e.run()
    }

    func testServerRejectionsAreClassifiedAsNotRetryable() async throws {
        let store = DeedStoreClient.testValue
        let e = engine(store)
        let tooLong = entry(String(repeating: "善", count: 501))
        let good = entry("契约测试-正常-\(UUID().uuidString.prefix(6))")
        store.add(tooLong)
        store.add(good)

        let report = await e.run()
        XCTAssertEqual(report.rejected, 1, "超过 500 字被服务端拒绝")
        XCTAssertEqual(report.pushed, 1, "不影响别的")
        XCTAssertNil(report.stoppedBy)
        XCTAssertEqual(store.allIncludingDeleted().first { $0.id == tooLong.id }?.sync, .rejected)
        XCTAssertEqual(store.allIncludingDeleted().first { $0.id == tooLong.id }?.content.count, 501, "被拒绝的内容还在")

        store.remove(good.id)
        _ = await e.run()
    }

    func testAnInvalidTokenStopsWithoutLosingAnything() async throws {
        let store = DeedStoreClient.testValue
        let e = engine(store, token: "not-a-real-token")
        let mine = entry("契约测试-登录过期")
        store.add(mine)

        let report = await e.run()
        XCTAssertEqual(report.stoppedBy, .unauthorized)
        XCTAssertEqual(store.allIncludingDeleted().first?.sync, .pendingCreate, "重新登录以后还能发")
        XCTAssertEqual(store.allIncludingDeleted().first?.content, "契约测试-登录过期")
    }

    func testPhotoURLsAreOnlyGivenForPhotosTheStudentMaySee() async throws {
        let mine = client()
        let id = try await mine.uploadPhoto(jpeg())
        let own = try await mine.photoURLs([id])
        XCTAssertNotNil(own[id], "自己传的图能换到地址")
        let stranger = try await client(token: otherToken).photoURLs([id])
        XCTAssertNil(stranger[id], "别人传的、还没出现在公开善本里的图，换不到地址")
    }

    // MARK: helper

    private func circleContents(token: String) async throws -> [String] {
        var request = URLRequest(url: base.appendingPathComponent("get/shanben/circle"))
        request.httpMethod = "POST"
        request.setValue(token, forHTTPHeaderField: "token")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"limit":50}"#.utf8)
        let (data, _) = try await URLSession.shared.data(for: request)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let list = try XCTUnwrap(json["data"] as? [[String: Any]])
        return list.compactMap { $0["content"] as? String }
    }
}
