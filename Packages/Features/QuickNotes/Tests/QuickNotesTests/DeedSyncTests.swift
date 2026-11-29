import ComposableArchitecture
import XCTest
import NetworkKit
@testable import QuickNotes

/// 内存里的假服务端：按 client_id 幂等，能让下一次请求失败，能在请求「飞行中」插入学员的改动。
private final class FakeServer: @unchecked Sendable {
    private let lock = NSLock()
    var deeds: [ShanbenRemoteDeed] = []
    var nextID = 1
    var clock = 1_000

    // 下一次对应请求要失败成什么样（用一次就清掉）
    var failNextCreate: ShanbenError?
    var failNextUpdate: ShanbenError?
    var failNextDelete: ShanbenError?
    var failNextImport: ShanbenError?
    var failPages: Set<Int> = []
    /// 创建成功、但回执丢了（客户端以为失败）：服务端有，客户端不知道。
    var loseNextCreateAck = false
    /// 请求飞行中，学员改了东西。
    var duringUpdate: (() -> Void)?
    /// 这些 client_id 的创建会被拒绝（内容不合要求）。
    var rejectCreate: Set<String> = []

    var calls: [String] = []

    func client() -> ShanbenClient {
        ShanbenClient(
            categories: { [] },
            tags: { [] },
            createDeed: { [self] draft in
                lock.lock(); defer { lock.unlock() }
                calls.append("create:\(draft.clientId)")
                if let e = failNextCreate { failNextCreate = nil; throw e }
                if rejectCreate.contains(draft.clientId) { throw ShanbenError.rejected(code: 30001) }
                let deed = upsert(draft)
                if loseNextCreateAck { loseNextCreateAck = false; throw ShanbenError.offline }
                return deed
            },
            importDeeds: { [self] drafts in
                lock.lock(); defer { lock.unlock() }
                calls.append("import:\(drafts.count)")
                if let e = failNextImport { failNextImport = nil; throw e }
                return drafts.map { draft in
                    if draft.content.isEmpty { return ShanbenImportResult(clientId: draft.clientId, created: false, error: "content is empty or too long") }
                    let had = deeds.contains { $0.clientId.lowercased() == draft.clientId.lowercased() }
                    let deed = upsert(draft)
                    return ShanbenImportResult(clientId: draft.clientId, id: deed.id, created: !had)
                }
            },
            updateDeed: { [self] id, draft in
                calls.append("update:\(id)")
                let hook = duringUpdate
                duringUpdate = nil
                hook?()
                lock.lock(); defer { lock.unlock() }
                if let e = failNextUpdate { failNextUpdate = nil; throw e }
                guard let index = deeds.firstIndex(where: { $0.id == id }) else { throw ShanbenError.rejected(code: 30404) }
                clock += 1
                deeds[index].content = draft.content
                deeds[index].visibility = draft.visibility
                deeds[index].categoryIds = draft.categoryIds
                deeds[index].tagIds = draft.tagIds
                deeds[index].photos = draft.photos
                deeds[index].occurredDate = draft.occurredDate
                deeds[index].updatedAt = clock
                return deeds[index]
            },
            deleteDeed: { [self] id in
                lock.lock(); defer { lock.unlock() }
                calls.append("delete:\(id)")
                if let e = failNextDelete { failNextDelete = nil; throw e }
                guard let index = deeds.firstIndex(where: { $0.id == id }) else { throw ShanbenError.rejected(code: 30404) }
                deeds.remove(at: index)
            },
            myDeeds: { [self] page, size in
                lock.lock(); defer { lock.unlock() }
                calls.append("list:\(page)")
                if failPages.contains(page) { throw ShanbenError.offline }
                let sorted = deeds.sorted { $0.createdAt > $1.createdAt }
                let start = page * size
                guard start < sorted.count else { return [] }
                return Array(sorted[start..<min(start + size, sorted.count)])
            },
            uploadPhoto: { _ in "production/x" },
            photoURLs: { _ in [:] }
        )
    }

    private func upsert(_ draft: ShanbenDeedDraft) -> ShanbenRemoteDeed {
        if let existing = deeds.first(where: { $0.clientId.lowercased() == draft.clientId.lowercased() }) { return existing }
        clock += 1
        let deed = ShanbenRemoteDeed(
            id: "s\(nextID)", clientId: draft.clientId, content: draft.content, categoryIds: draft.categoryIds,
            tagIds: draft.tagIds, occurredDate: draft.occurredDate, occurredAt: clock, visibility: draft.visibility,
            photos: draft.photos, source: draft.source, createdAt: clock, updatedAt: clock
        )
        nextID += 1
        deeds.append(deed)
        return deed
    }

    /// 服务端上直接放一条（模拟在别的手机上记的）。
    @discardableResult
    func add(_ content: String, clientId: String = "", date: String = "2026-11-20", updatedAt: Int? = nil, categories: [String] = []) -> ShanbenRemoteDeed {
        clock += 1
        let deed = ShanbenRemoteDeed(
            id: "s\(nextID)", clientId: clientId, content: content, categoryIds: categories, occurredDate: date,
            occurredAt: clock, createdAt: clock, updatedAt: updatedAt ?? clock
        )
        nextID += 1
        deeds.append(deed)
        return deed
    }
}

final class DeedSyncTests: XCTestCase {
    private var noon: Date { NoteCalendar.date(year: 2026, month: 11, day: 25, hour: 12) }

    private func entry(
        _ n: Int, _ content: String = "善行", sync: DeedSyncState, serverID: String? = nil,
        visibility: DeedVisibility = .shared, source: DeedSource = .app, at: Date? = nil, kind: DeedKind? = nil
    ) -> DeedEntry {
        let date = at ?? noon
        return DeedEntry(
            id: UUID(uuidString: "00000000-0000-0000-0000-0000000000\(String(format: "%02d", n))")!,
            content: content, kind: kind, occurredAt: date, createdAt: date, updatedAt: date,
            visibility: visibility, serverID: serverID, sync: sync, source: source
        )
    }

    private func make(_ server: FakeServer, canSync: Bool = true, store: DeedStoreClient = .testValue) -> (DeedSyncEngine, DeedStoreClient) {
        (DeedSyncEngine(store: store, shanben: server.client(), now: { self.noon }, canSync: { canSync }), store)
    }

    private func raw(_ store: DeedStoreClient, _ n: Int) -> DeedEntry? {
        store.allIncludingDeleted().first { $0.id.uuidString.hasSuffix(String(format: "%02d", n)) }
    }

    // MARK: 发出去

    func testNewEntryIsSentAndMarkedSynced() async {
        let server = FakeServer()
        let (engine, store) = make(server)
        store.add(entry(1, "扶人过马路", sync: .pendingCreate, visibility: .shared, kind: .convenience))

        let report = await engine.run()

        XCTAssertEqual(report.pushed, 1)
        XCTAssertNil(report.stoppedBy)
        XCTAssertEqual(report.pending, 0)
        let local = raw(store, 1)
        XCTAssertEqual(local?.sync, .synced)
        XCTAssertEqual(local?.serverID, "s1")
        // 服务端收到的：client_id 是本机的 UUID，分类由四施标签对上，日期按东八区，默认公开
        let remote = server.deeds[0]
        XCTAssertEqual(remote.clientId.lowercased(), "00000000-0000-0000-0000-000000000001")
        XCTAssertEqual(remote.categoryIds, ["cat_convenient"])
        XCTAssertEqual(remote.occurredDate, "2026-11-25")
        XCTAssertEqual(remote.visibility, "shared")
        XCTAssertEqual(remote.source, "app")
    }

    func testOfflineKeepsTheEntryAndSendsItOnceWhenBack() async {
        let server = FakeServer()
        let (engine, store) = make(server)
        store.add(entry(1, "断网时记的", sync: .pendingCreate))

        server.failNextCreate = .offline
        let first = await engine.run()
        XCTAssertEqual(first.stoppedBy, .offline)
        XCTAssertEqual(first.pending, 1)
        XCTAssertEqual(raw(store, 1)?.content, "断网时记的", "断网不丢字")
        XCTAssertEqual(raw(store, 1)?.sync, .pendingCreate)
        XCTAssertFalse(server.calls.contains { $0.hasPrefix("list") }, "网络不通就不去拉")

        _ = await engine.run()
        _ = await engine.run() // 再跑多少次，服务端也只有一条
        XCTAssertEqual(server.deeds.count, 1)
        XCTAssertEqual(raw(store, 1)?.sync, .synced)
    }

    /// 创建成功了但回执丢了：下一趟靠 client_id 认出来，不重复发，也不丢。
    func testLostAcknowledgementDoesNotDuplicate() async {
        let server = FakeServer()
        let (engine, store) = make(server)
        store.add(entry(1, "回执丢了", sync: .pendingCreate))

        server.loseNextCreateAck = true
        let first = await engine.run()
        XCTAssertEqual(first.stoppedBy, .offline)
        XCTAssertEqual(server.deeds.count, 1, "服务端其实已经有了")
        XCTAssertNil(raw(store, 1)?.serverID)

        let second = await engine.run()
        XCTAssertEqual(server.deeds.count, 1, "不能重复")
        XCTAssertNil(second.stoppedBy)
        XCTAssertEqual(raw(store, 1)?.serverID, "s1", "认领了服务端上那一条")
        _ = await engine.run()
        XCTAssertEqual(raw(store, 1)?.sync, .synced)
        XCTAssertEqual(server.deeds.count, 1)
    }

    func testEditingASyncedEntryUpdatesTheServer() async {
        let server = FakeServer()
        server.add("原文", clientId: "00000000-0000-0000-0000-000000000001", updatedAt: 5)
        let (engine, store) = make(server)
        store.add(entry(1, "改过的", sync: .pendingUpdate, serverID: "s1", visibility: .private))

        let report = await engine.run()

        XCTAssertEqual(report.pushed, 1)
        XCTAssertEqual(server.deeds[0].content, "改过的")
        XCTAssertEqual(server.deeds[0].visibility, "private")
        XCTAssertEqual(raw(store, 1)?.sync, .synced)
    }

    /// 发的时候学员又改了：发出去的是旧的，新改的不能被盖掉，也不能丢，下一趟接着发。
    func testEditMadeWhileSendingIsNotLost() async {
        let server = FakeServer()
        server.add("原文", clientId: "00000000-0000-0000-0000-000000000001", updatedAt: 5)
        let (engine, store) = make(server)
        store.add(entry(1, "第一次改", sync: .pendingUpdate, serverID: "s1"))

        server.duringUpdate = {
            var edited = self.raw(store, 1)!
            edited.content = "发送过程中又改了"
            edited.updatedAt = self.noon.addingTimeInterval(60)
            edited.sync = .pendingUpdate
            store.replace(edited)
        }
        _ = await engine.run()

        XCTAssertEqual(raw(store, 1)?.content, "发送过程中又改了")
        XCTAssertEqual(raw(store, 1)?.sync, .pendingUpdate, "新改的还没发，不能标成已同步")
        _ = await engine.run()
        XCTAssertEqual(server.deeds[0].content, "发送过程中又改了")
        XCTAssertEqual(raw(store, 1)?.sync, .synced)
    }

    // MARK: 删除

    func testDeletingASyncedEntryHidesItNowAndTellsTheServerLater() async {
        let server = FakeServer()
        server.add("要删的", clientId: "00000000-0000-0000-0000-000000000001")
        let (engine, store) = make(server)
        store.add(entry(1, "要删的", sync: .synced, serverID: "s1"))

        store.remove(entry(1, sync: .synced).id)
        // 马上就看不到了，统计也不算，但记录还在，等着通知服务端
        XCTAssertTrue(store.all().isEmpty)
        XCTAssertEqual(DeedLogic.stats(store.all(), now: noon), NoteStats(today: 0, total: 0))
        XCTAssertEqual(raw(store, 1)?.sync, .pendingDelete)

        let report = await engine.run()
        XCTAssertEqual(report.pushed, 1)
        XCTAssertTrue(server.deeds.isEmpty)
        XCTAssertNil(raw(store, 1), "服务端确认删了，本机才真正删掉")
    }

    func testDeletingSomethingNeverSentJustDisappears() async {
        let server = FakeServer()
        let (engine, store) = make(server)
        store.add(entry(1, "没发出去过", sync: .pendingCreate))
        store.add(entry(2, "只在本机", sync: .localOnly))
        store.remove(entry(1, sync: .pendingCreate).id)
        store.remove(entry(2, sync: .localOnly).id)

        XCTAssertNil(raw(store, 1))
        XCTAssertNil(raw(store, 2))
        let report = await engine.run()
        XCTAssertEqual(report.pushed, 0)
        XCTAssertTrue(server.calls.filter { !$0.hasPrefix("list") }.isEmpty, "没发出去过的，服务端什么都不用知道")
    }

    func testDeleteFailureIsRetriedAndAlreadyGoneCountsAsDone() async {
        let server = FakeServer()
        server.add("a", clientId: "00000000-0000-0000-0000-000000000001")
        let (engine, store) = make(server)
        store.add(entry(1, "a", sync: .pendingDelete, serverID: "s1"))
        store.add(entry(2, "b", sync: .pendingDelete, serverID: "gone-on-server"))

        server.failNextDelete = .server(status: 503)
        let first = await engine.run()
        XCTAssertEqual(first.stoppedBy, .server(status: 503))
        XCTAssertNotNil(raw(store, 1), "没删成功就继续留着标记")

        let second = await engine.run()
        XCTAssertNil(second.stoppedBy)
        XCTAssertNil(raw(store, 1))
        XCTAssertNil(raw(store, 2), "服务端早就没有了，也算删完")
    }

    // MARK: 被拒绝 / 登录过期 / 没登录

    func testRejectedEntryDoesNotBlockOthersAndIsNotRetried() async {
        let server = FakeServer()
        let bad = entry(1, "不合要求", sync: .pendingCreate)
        server.rejectCreate = [bad.id.uuidString]
        let (engine, store) = make(server)
        store.add(bad)
        store.add(entry(2, "正常的", sync: .pendingCreate, at: noon.addingTimeInterval(1)))

        let first = await engine.run()
        XCTAssertEqual(first.rejected, 1)
        XCTAssertEqual(first.pushed, 1)
        XCTAssertNil(first.stoppedBy, "一条被拒绝不算中断")
        XCTAssertEqual(raw(store, 1)?.sync, .rejected)
        XCTAssertEqual(raw(store, 2)?.sync, .synced)
        XCTAssertEqual(raw(store, 1)?.content, "不合要求", "被拒绝的内容还在，没丢")

        server.calls.removeAll()
        _ = await engine.run()
        XCTAssertFalse(server.calls.contains("create:\(bad.id.uuidString)"), "被拒绝的不会每次都重发")
    }

    /// App 比后端先上线：服务器还没有这些接口，回的是没有业务码的 404。记录必须一直保持「待同步」，
    /// 等后端上线之后自然发出去，而不是被标成「没能同步」后就卡死。
    func testBackendNotDeployedYetKeepsEverythingWaiting() async {
        let server = FakeServer()
        let (engine, store) = make(server)
        store.add(entry(1, "先记着", sync: .pendingCreate))
        store.add(entry(2, "也先记着", sync: .pendingCreate, at: noon.addingTimeInterval(1)))

        server.failNextCreate = .server(status: 404)
        let first = await engine.run()
        XCTAssertEqual(first.stoppedBy, .server(status: 404))
        XCTAssertEqual(first.rejected, 0)
        XCTAssertEqual(raw(store, 1)?.sync, .pendingCreate)
        XCTAssertEqual(raw(store, 2)?.sync, .pendingCreate)

        // 后端上线了
        let second = await engine.run()
        XCTAssertNil(second.stoppedBy)
        XCTAssertEqual(second.pushed, 2)
        XCTAssertEqual(server.deeds.count, 2)
    }

    func testExpiredLoginStopsAndKeepsEverything() async {
        let server = FakeServer()
        let (engine, store) = make(server)
        store.add(entry(1, sync: .pendingCreate))
        server.failNextCreate = .unauthorized

        let report = await engine.run()
        XCTAssertEqual(report.stoppedBy, .unauthorized)
        XCTAssertEqual(raw(store, 1)?.sync, .pendingCreate, "重新登录以后还能发")
    }

    func testNothingHappensWhenSignedOut() async {
        let server = FakeServer()
        let (engine, store) = make(server, canSync: false)
        store.add(entry(1, sync: .pendingCreate))
        let report = await engine.run()
        XCTAssertTrue(report.skipped)
        XCTAssertTrue(server.calls.isEmpty)
        XCTAssertEqual(raw(store, 1)?.sync, .pendingCreate)
    }

    // MARK: 旧记录导入

    func testOldLocalEntriesAreNotUploadedUntilTheStudentAgrees() async {
        let server = FakeServer()
        let (engine, store) = make(server)
        store.add(entry(1, "旧版记的", sync: .localOnly, visibility: .private))

        _ = await engine.run()
        XCTAssertTrue(server.deeds.isEmpty, "没同意之前一个字都不能传")
        XCTAssertEqual(engine.localOnlyCount(), 1)

        XCTAssertEqual(engine.queueLocalForImport(), 1)
        XCTAssertEqual(engine.localOnlyCount(), 0)
        let report = await engine.run()
        XCTAssertEqual(report.pushed, 1)
        XCTAssertEqual(server.deeds.count, 1)
        XCTAssertEqual(server.deeds[0].visibility, "private", "导入的旧记录保持私密，不会被突然公开")
        XCTAssertEqual(server.deeds[0].source, "import")
        XCTAssertEqual(raw(store, 1)?.sync, .synced)
    }

    func testImportKeepsGoingWhenOneEntryIsRejected() async {
        let server = FakeServer()
        let (engine, store) = make(server)
        store.add(entry(1, "好的", sync: .localOnly, visibility: .private))
        store.add(entry(2, "", sync: .localOnly, visibility: .private))
        engine.queueLocalForImport()

        let report = await engine.run()
        XCTAssertEqual(report.pushed, 1)
        XCTAssertEqual(report.rejected, 1)
        XCTAssertEqual(raw(store, 1)?.sync, .synced)
        XCTAssertEqual(raw(store, 2)?.sync, .rejected)
        XCTAssertEqual(server.calls.filter { $0.hasPrefix("import") }, ["import:2"], "同一批发")
    }

    func testImportRetriesAfterOffline() async {
        let server = FakeServer()
        let (engine, store) = make(server)
        store.add(entry(1, "旧", sync: .localOnly, visibility: .private))
        engine.queueLocalForImport()

        server.failNextImport = .offline
        let first = await engine.run()
        XCTAssertEqual(first.stoppedBy, .offline)
        XCTAssertEqual(raw(store, 1)?.sync, .pendingCreate)
        let second = await engine.run()
        XCTAssertNil(second.stoppedBy)
        XCTAssertEqual(server.deeds.count, 1)
    }

    // MARK: 拉回来

    func testNewDeedsFromAnotherPhoneAppearLocally() async {
        let server = FakeServer()
        let id = "AAAAAAAA-0000-0000-0000-000000000001"
        server.add("别的手机上记的", clientId: id, date: "2026-11-20", categories: ["cat_dharma"])
        server.add("没有 client_id 的", clientId: "", date: "2026-11-19")
        let (engine, store) = make(server)

        let report = await engine.run()
        XCTAssertEqual(report.pulled, 2)
        let all = store.all()
        XCTAssertEqual(all.count, 2)
        let one = all.first { $0.content == "别的手机上记的" }
        XCTAssertEqual(one?.id.uuidString, id, "client_id 是 UUID 就沿用，这样两边认得是同一条")
        XCTAssertEqual(one?.kind, .dharma, "分类对得上四施的，周小结照样能统计")
        XCTAssertEqual(one?.sync, .synced)
        XCTAssertEqual(one?.visibility, .shared)
        XCTAssertEqual(ShanbenDay.string(one?.occurredAt ?? Date()), "2026-11-20")

        _ = await engine.run()
        XCTAssertEqual(store.all().count, 2, "再拉一次不会重复")
    }

    func testPullPagesThroughEverything() async {
        let server = FakeServer()
        for i in 0..<250 { server.add("第 \(i) 条", clientId: UUID().uuidString) }
        let (engine, store) = make(server)

        let report = await engine.run()
        XCTAssertEqual(report.pulled, 250)
        XCTAssertEqual(store.all().count, 250)
        XCTAssertEqual(server.calls.filter { $0.hasPrefix("list") }, ["list:0", "list:1", "list:2"])
    }

    /// 在另一台手机上改过：以服务端为准；同一天里保留本机原来的几点几分；服务端和本机一样就什么都不写。
    func testChangeMadeElsewhereWinsAndIdenticalDataIsNotRewritten() async {
        let server = FakeServer()
        let writes = LockIsolated(0)
        let base = DeedStoreClient.testValue
        var counting = base
        counting.put = { entry in writes.withValue { $0 += 1 }; base.put(entry) }
        let (engine, store) = make(server, store: counting)
        let t = NoteCalendar.date(year: 2026, month: 11, day: 20, hour: 9, minute: 30)
        let local = entry(1, "旧的", sync: .synced, serverID: "s1", at: t)
        store.add(local)

        // 服务端和本机一样：不写（也就不会白白刷新小组件）
        server.deeds = [ShanbenRemoteDeed(id: "s1", clientId: local.id.uuidString, content: "旧的", occurredDate: "2026-11-20", visibility: "shared", createdAt: 1, updatedAt: 50)]
        let same = await engine.run()
        XCTAssertEqual(same.pulled, 0)
        XCTAssertEqual(writes.value, 0)

        // 服务端的内容变了：哪怕时间戳看起来不新（同一秒里改、或手机时钟比服务器快），也要跟上
        server.deeds = [ShanbenRemoteDeed(id: "s1", clientId: local.id.uuidString, content: "另一台手机改的", occurredDate: "2026-11-20", visibility: "private", createdAt: 1, updatedAt: 1)]
        let changed = await engine.run()
        XCTAssertEqual(changed.pulled, 1)
        XCTAssertEqual(raw(store, 1)?.content, "另一台手机改的")
        XCTAssertEqual(raw(store, 1)?.visibility, .private)
        XCTAssertEqual(raw(store, 1)?.occurredAt, t, "同一天，保留几点几分")
        XCTAssertEqual(raw(store, 1)?.sync, .synced)

        // 改了日期：用服务端的日期（正午）
        server.deeds = [ShanbenRemoteDeed(id: "s1", clientId: local.id.uuidString, content: "另一台手机改的", occurredDate: "2026-11-18", visibility: "private", createdAt: 1, updatedAt: 2)]
        _ = await engine.run()
        XCTAssertEqual(ShanbenDay.string(raw(store, 1)?.occurredAt ?? Date()), "2026-11-18")
    }

    func testLocalUnsentChangesAreNeverOverwrittenByThePull() async {
        let server = FakeServer()
        server.add("服务端的旧版本", clientId: "00000000-0000-0000-0000-000000000001", updatedAt: 9_999)
        let (engine, store) = make(server)
        store.add(entry(1, "本机刚改的还没发", sync: .pendingUpdate, serverID: "s1"))
        server.failNextUpdate = .offline // 发不出去，接着拉

        _ = await engine.run()
        XCTAssertEqual(raw(store, 1)?.content, "本机刚改的还没发", "本机还没发出去的改动以本机为准")
    }

    func testDeletedElsewhereIsRemovedLocallyOnlyWhenThePullWasComplete() async {
        let server = FakeServer()
        let (engine, store) = make(server)
        store.add(entry(1, "在别处删了", sync: .synced, serverID: "s-gone"))
        store.add(entry(2, "只在本机", sync: .localOnly))
        store.add(entry(3, "还没发", sync: .pendingCreate))
        server.failNextCreate = .offline // 让「还没发」的留在队列里

        // 拉的时候第 0 页就出错：什么都不能删
        server.failPages = [0]
        _ = await engine.run()
        XCTAssertNotNil(raw(store, 1), "没拉全就不能判断服务端没有")

        server.failPages = []
        server.failNextCreate = .offline
        let report = await engine.run()
        XCTAssertEqual(report.removed, 0, "上一步发送失败时不拉，所以还是没动")
        server.failNextCreate = nil
        let final = await engine.run()
        XCTAssertEqual(final.removed, 1)
        XCTAssertNil(raw(store, 1), "服务端确实没有了，本机才删")
        XCTAssertNotNil(raw(store, 2), "只在本机的永远不动")
        XCTAssertNotNil(raw(store, 3))
    }

    func testHalfFinishedPullNeverDeletesAnything() async {
        let server = FakeServer()
        for i in 0..<150 { server.add("第 \(i) 条", clientId: UUID().uuidString) }
        let (engine, store) = make(server)
        store.add(entry(1, "本机已同步的", sync: .synced, serverID: "s-not-in-first-page"))
        server.failPages = [1] // 第一页拉到了，第二页断网

        let report = await engine.run()
        XCTAssertEqual(report.stoppedBy, .offline)
        XCTAssertEqual(report.removed, 0)
        XCTAssertNotNil(raw(store, 1))
    }

    /// 记录多到翻页上限都拉不完：没看到不等于服务端没有，本机已同步的一条都不能删。
    func testReachingThePageLimitNeverDeletesWhatItDidNotSee() async {
        let server = FakeServer()
        for i in 0..<250 { server.add("第 \(i) 条", clientId: UUID().uuidString) }
        let store = DeedStoreClient.testValue
        let engine = DeedSyncEngine(store: store, shanben: server.client(), maxPages: 2)
        store.add(entry(1, "本机已同步，服务端上在没翻到的那部分", sync: .synced, serverID: "s-in-unseen-part"))
        server.add("占位", clientId: UUID().uuidString) // 让总数超过 200

        let report = await engine.run()
        XCTAssertEqual(report.pulled, 200, "只拉两页")
        XCTAssertEqual(report.removed, 0)
        XCTAssertNotNil(raw(store, 1), "没翻到的部分里可能就有它，不能删")
    }

    // MARK: 存储与模型

    func testOldFilesWithoutTheNewFieldsReadAsLocalOnlyAndPrivate() throws {
        let json = """
        {"id":"00000000-0000-0000-0000-000000000001","content":"旧版记的","kind":"wealth",
         "occurredAt":"2026-11-11T04:00:00Z","createdAt":"2026-11-11T04:00:00Z","updatedAt":"2026-11-11T04:00:00Z"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let old = try decoder.decode(DeedEntry.self, from: Data(json.utf8))
        XCTAssertEqual(old.sync, .localOnly, "旧记录绝不会被悄悄上传")
        XCTAssertEqual(old.visibility, .private, "也绝不会被悄悄公开")
        XCTAssertNil(old.serverID)
        XCTAssertEqual(old.categoryIDs, [])
        XCTAssertEqual(old.effectiveCategoryIDs, ["cat_wealth"], "要导入时，四施标签对上服务端的分类")
        XCTAssertEqual(old.source, .app)
    }

    func testNewFieldsSurviveAWriteAndRead() throws {
        var e = entry(1, "x", sync: .pendingUpdate, serverID: "s9", source: .import)
        e.categoryIDs = ["a", "b"]
        e.tagIDs = ["t"]
        e.photos = ["production/p"]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(DeedEntry.self, from: encoder.encode(e)), e)
    }

    func testDeletedEntriesAreHiddenFromEverythingTheStudentSees() {
        let store = DeedStoreClient.testValue
        store.add(entry(1, sync: .synced, serverID: "s1"))
        store.add(entry(2, sync: .synced, serverID: "s2"))
        store.remove(entry(1, sync: .synced).id)

        XCTAssertEqual(store.all().map(\.content).count, 1)
        XCTAssertEqual(store.allIncludingDeleted().count, 2)
        XCTAssertEqual(DeedLogic.stats(store.all(), now: noon), NoteStats(today: 1, total: 1))
    }

    func testEveryDeedKindMapsToAServerCategoryAndBack() {
        for kind in DeedKind.allCases {
            XCTAssertEqual(DeedKind(categoryID: kind.categoryID), kind)
        }
        XCTAssertEqual(Set(DeedKind.allCases.map(\.categoryID)).count, DeedKind.allCases.count)
        XCTAssertNil(DeedKind(categoryID: "cat_custom"))
    }
}
