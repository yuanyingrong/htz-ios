import ComposableArchitecture
import NetworkKit
import UIKit
import XCTest
@testable import QuickNotes

private extension ShanbenClient {
    /// 只关心图片的两个接口，其余随便。
    static func stub(
        uploadPhoto: @escaping @Sendable (Data) async throws -> String = { _ in "production/x" },
        photoURLs: @escaping @Sendable ([String]) async throws -> [String: String] = { _ in [:] }
    ) -> ShanbenClient {
        ShanbenClient(
            categories: { [] }, tags: { [] },
            createDeed: { _ in throw ShanbenError.offline },
            importDeeds: { _ in [] },
            updateDeed: { _, _ in throw ShanbenError.offline },
            deleteDeed: { _ in },
            myDeeds: { _, _ in [] },
            uploadPhoto: uploadPhoto,
            photoURLs: photoURLs
        )
    }
}

@MainActor
final class DeedEditorTests: XCTestCase {
    private var wednesday: Date { NoteCalendar.date(year: 2026, month: 11, day: 25, hour: 12) }

    private func editor(
        _ state: DeedEditorFeature.State = .init(),
        store seeded: DeedStoreClient = .testValue,
        configure: (inout DependencyValues) -> Void = { _ in }
    ) -> TestStoreOf<DeedEditorFeature> {
        let store = TestStore(initialState: state) {
            DeedEditorFeature()
        } withDependencies: {
            $0.date.now = wednesday
            $0.uuid = .incrementing
            $0.deedStore = seeded
            configure(&$0)
        }
        store.exhaustivity = .off
        return store
    }

    private func entry(
        sync: DeedSyncState, serverID: String? = nil, visibility: DeedVisibility = .shared,
        photos: [String] = [], categories: [String] = [], kind: DeedKind? = nil
    ) -> DeedEntry {
        DeedEntry(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, content: "原文", kind: kind,
            occurredAt: wednesday, createdAt: wednesday, updatedAt: wednesday, visibility: visibility,
            categoryIDs: categories, photos: photos, serverID: serverID, sync: sync
        )
    }

    // MARK: 新建

    func testSavingKeepsEverythingTheStudentChose() async {
        let seeded = DeedStoreClient.testValue
        let store = editor(store: seeded)
        await store.send(.binding(.set(\.content, "和同事分享了一本书")))
        await store.send(.categoryTapped("cat_dharma"))
        await store.send(.categoryTapped("custom-from-admin"))
        await store.send(.tagTapped("tag_scene_work"))
        await store.send(.saveTapped)
        await store.receive(\.delegate)

        let saved = try! XCTUnwrap(seeded.all().first)
        XCTAssertEqual(saved.categoryIDs, ["cat_dharma", "custom-from-admin"])
        XCTAssertEqual(saved.tagIDs, ["tag_scene_work"])
        XCTAssertEqual(saved.kind, .dharma, "周小结按四施统计：取第一个对得上的")
        XCTAssertEqual(saved.sync, .pendingCreate)
        XCTAssertEqual(saved.source, .app)
        XCTAssertNil(saved.serverID)
        // 保存后表单清空，下一条重新开始
        XCTAssertTrue(store.state.categoryIDs.isEmpty)
        XCTAssertTrue(store.state.tagIDs.isEmpty)
    }

    func testPrivateChoiceIsKept() async {
        let seeded = DeedStoreClient.testValue
        let store = editor(store: seeded)
        XCTAssertEqual(store.state.visibility, .shared)
        await store.send(.binding(.set(\.content, "只给自己看")))
        await store.send(.binding(.set(\.visibility, .private)))
        await store.send(.saveTapped)
        XCTAssertEqual(seeded.all().first?.visibility, .private)
    }

    func testCategoryTapsToggleAndAreCapped() async {
        let store = editor()
        for i in 0..<7 { await store.send(.categoryTapped("c\(i)")) }
        XCTAssertEqual(store.state.categoryIDs.count, 5, "最多 5 个")
        await store.send(.categoryTapped("c0"))
        XCTAssertEqual(store.state.categoryIDs, ["c1", "c2", "c3", "c4"], "再点一次取消")
        await store.send(.categoryTapped("c9"))
        XCTAssertEqual(store.state.categoryIDs.last, "c9")

        for i in 0..<12 { await store.send(.tagTapped("t\(i)")) }
        XCTAssertEqual(store.state.tagIDs.count, 10, "标签最多 10 个")
    }

    func testOldKindButtonStillWorksAndTogglesOff() async {
        let store = editor()
        await store.send(.kindTapped(.dharma))
        XCTAssertEqual(store.state.kind, .dharma)
        XCTAssertEqual(store.state.categoryIDs, ["cat_dharma"])
        await store.send(.kindTapped(.dharma))
        XCTAssertNil(store.state.kind)
    }

    // MARK: 编辑

    func testEditingKeepsServerIdentityAndQueuesAnUpdate() async {
        let seeded = DeedStoreClient.testValue
        let original = entry(sync: .synced, serverID: "s1", photos: ["production/a"], categories: ["cat_wealth"], kind: .wealth)
        seeded.add(original)
        let store = editor(.init(editing: original), store: seeded)
        await store.send(.binding(.set(\.content, "改了")))
        await store.send(.saveTapped)

        let saved = try! XCTUnwrap(seeded.all().first)
        XCTAssertEqual(saved.id, original.id)
        XCTAssertEqual(saved.serverID, "s1")
        XCTAssertEqual(saved.sync, .pendingUpdate, "要把修改发给服务端")
        XCTAssertEqual(saved.photos, ["production/a"])
        XCTAssertEqual(saved.categoryIDs, ["cat_wealth"])
    }

    func testEditingARejectedEntryResendsIt() async {
        let seeded = DeedStoreClient.testValue
        let neverSent = entry(sync: .rejected)
        seeded.add(neverSent)
        var store = editor(.init(editing: neverSent), store: seeded)
        await store.send(.saveTapped)
        XCTAssertEqual(seeded.all().first?.sync, .pendingCreate, "从没发成过的，重新发新建")

        let seeded2 = DeedStoreClient.testValue
        let sentBefore = entry(sync: .rejected, serverID: "s7")
        seeded2.add(sentBefore)
        store = editor(.init(editing: sentBefore), store: seeded2)
        await store.send(.saveTapped)
        XCTAssertEqual(seeded2.all().first?.sync, .pendingUpdate, "发成过的，发修改")
    }

    /// 旧版记的、还没同意放到云端的：编辑之后仍然只在本机，不会因为改了一下就被上传或公开。
    func testEditingAnOldLocalEntryNeverLeavesThePhone() async {
        let seeded = DeedStoreClient.testValue
        let old = entry(sync: .localOnly, visibility: .private)
        seeded.add(old)
        let store = editor(.init(editing: old), store: seeded)
        XCTAssertFalse(store.state.canShare)
        await store.send(.binding(.set(\.visibility, .shared))) // 界面上没有这个开关，但就算被设成了
        await store.send(.binding(.set(\.photos, ["production/sneaky"])))
        await store.send(.saveTapped)

        let saved = try! XCTUnwrap(seeded.all().first)
        XCTAssertEqual(saved.sync, .localOnly)
        XCTAssertEqual(saved.visibility, .private)
        XCTAssertTrue(saved.photos.isEmpty)
    }

    func testEditingFillsTheFormFromTheEntry() {
        let e = entry(sync: .synced, serverID: "s1", visibility: .private, photos: ["p"], categories: [], kind: .amends)
        let state = DeedEditorFeature.State(editing: e)
        XCTAssertEqual(state.categoryIDs, ["cat_amends"], "老记录只有四施标签时，也能在分类里显示成选中")
        XCTAssertEqual(state.visibility, .private)
        XCTAssertEqual(state.photos, ["p"])
        XCTAssertEqual(state.content, "原文")
    }

    // MARK: 图片

    func testPhotoUploadFlow() async {
        let store = editor { $0.shanben = ShanbenClient.stub(
            uploadPhoto: { _ in "production/new" },
            photoURLs: { ids in Dictionary(uniqueKeysWithValues: ids.map { ($0, "https://oss/\($0)") }) }
        ) }
        // 图片还在传的时候不能保存，免得存下一条少了图的
        var uploading = DeedEditorFeature.State()
        uploading.content = "带图"
        uploading.uploading = 1
        XCTAssertFalse(uploading.canSave)
        uploading.uploading = 0
        XCTAssertTrue(uploading.canSave)

        await store.send(.photoPicked(Data([1, 2, 3])))
        XCTAssertEqual(store.state.uploading, 1)
        await store.receive(\.photoUploaded)
        XCTAssertEqual(store.state.photos, ["production/new"])
        XCTAssertEqual(store.state.uploading, 0)
        await store.receive(\.photoURLsLoaded)
        XCTAssertEqual(store.state.photoURLs["production/new"], "https://oss/production/new")

        await store.send(.photoRemoved("production/new"))
        XCTAssertTrue(store.state.photos.isEmpty)
    }

    func testPhotoFailuresSayWhatToDoAndNeverBlockSaving() async {
        for (error, expected) in [
            (ShanbenError.offline, "连不上网"),
            (ShanbenError.unauthorized, "重新登录"),
            (ShanbenError.rejected(code: 30009), "换一张"),
        ] {
            let store = editor { $0.shanben = ShanbenClient.stub(uploadPhoto: { _ in throw error }) }
            await store.send(.photoPicked(Data([1])))
            await store.receive(\.photoFailed)
            XCTAssertEqual(store.state.uploading, 0, "失败后不能一直卡在上传中")
            XCTAssertTrue(store.state.toast?.contains(expected) ?? false, "\(error): \(store.state.toast ?? "")")
            await store.send(.binding(.set(\.content, "文字照样能记")))
            XCTAssertTrue(store.state.canSave)
        }
    }

    func testAtMostNinePhotos() async {
        var state = DeedEditorFeature.State()
        state.photos = (0..<9).map { "p\($0)" }
        let store = editor(state) { $0.shanben = ShanbenClient.stub(uploadPhoto: { _ in XCTFail("不该再传"); return "x" }) }
        await store.send(.photoPicked(Data([1])))
        XCTAssertEqual(store.state.uploading, 0)
    }

    func testOpeningUsesTheSavedCatalogAtOnceAndThenRefreshes() async {
        let saved = DeedCatalog(categories: [ShanbenCategory(id: "cat_old", name: "旧的")])
        let fresh = DeedCatalog(categories: [ShanbenCategory(id: "cat_new", name: "新的", children: [ShanbenCategory(id: "kid", parentId: "cat_new", name: "细化")])],
                                tags: [ShanbenTag(id: "t", group: "scene", name: "家庭")])
        let store = editor { $0.deedCatalog = DeedCatalogClient(cached: { saved }, refresh: { fresh }) }
        await store.send(.onAppear)
        XCTAssertEqual(store.state.catalog, saved, "不等网络，马上能选")
        await store.receive(\.catalogRefreshed)
        XCTAssertEqual(store.state.catalog, fresh)

        let offline = editor { $0.deedCatalog = DeedCatalogClient(cached: { .builtIn }, refresh: { nil }) }
        await offline.send(.onAppear)
        XCTAssertEqual(offline.state.catalog, .builtIn, "没网也能记：用内置的")
    }

    // MARK: 分类

    func testBuiltInCategoriesMatchTheServerDefaults() {
        let builtIn = DeedCatalog.builtIn
        XCTAssertEqual(builtIn.topLevel.map(\.id), DeedKind.allCases.map(\.categoryID))
        XCTAssertEqual(builtIn.topLevel.map(\.name), DeedKind.allCases.map(\.title))
        XCTAssertTrue(builtIn.tags.isEmpty)
    }

    func testCatalogNamesChildrenAndTagGroups() {
        let catalog = DeedCatalog(
            categories: [
                ShanbenCategory(id: "b", name: "B", sort: 20),
                ShanbenCategory(id: "a", name: "A", sort: 10, children: [
                    ShanbenCategory(id: "a2", parentId: "a", name: "A2", sort: 2),
                    ShanbenCategory(id: "a1", parentId: "a", name: "A1", sort: 1),
                ]),
            ],
            tags: [
                ShanbenTag(id: "r1", group: "relation", name: "家人", sort: 1),
                ShanbenTag(id: "s2", group: "scene", name: "职场", sort: 2),
                ShanbenTag(id: "s1", group: "scene", name: "家庭", sort: 1),
            ]
        )
        XCTAssertEqual(catalog.topLevel.map(\.id), ["a", "b"])
        XCTAssertEqual(catalog.children(of: "a").map(\.id), ["a1", "a2"])
        XCTAssertEqual(catalog.children(of: "b"), [])
        XCTAssertEqual(catalog.names["a1"], "A1", "细化方向的名字也查得到")
        XCTAssertEqual(catalog.names["s1"], "家庭", "标签的名字也查得到")
        XCTAssertEqual(catalog.tagGroups.map(\.key), ["scene", "relation"], "没有标签的分组不显示")
        XCTAssertEqual(catalog.tagGroups[0].tags.map(\.id), ["s1", "s2"])
    }

    // MARK: 图片处理

    func testImageScalingNeverEnlargesAndKeepsTheShape() {
        XCTAssertEqual(DeedImage.scaledSize(CGSize(width: 4000, height: 3000)), CGSize(width: 2000, height: 1500))
        XCTAssertEqual(DeedImage.scaledSize(CGSize(width: 1000, height: 800)), CGSize(width: 1000, height: 800))
        XCTAssertEqual(DeedImage.scaledSize(CGSize(width: 0, height: 5)), .zero)
    }

    func testPickedImagesBecomeSmallJPEGsAndGarbageIsRefused() throws {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let big = UIGraphicsImageRenderer(size: CGSize(width: 3600, height: 2400), format: format).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 3600, height: 2400))
        }
        let png = try XCTUnwrap(big.pngData())
        let jpeg = try XCTUnwrap(DeedImage.jpeg(from: png))
        XCTAssertEqual(Array(jpeg.prefix(3)), [0xFF, 0xD8, 0xFF], "是 JPEG")
        XCTAssertLessThanOrEqual(jpeg.count, DeedImage.maxBytes)
        let decoded = try XCTUnwrap(UIImage(data: jpeg))
        XCTAssertEqual(max(decoded.size.width, decoded.size.height), 2000, accuracy: 1)

        XCTAssertNil(DeedImage.jpeg(from: Data("这不是图片".utf8)))
        XCTAssertNil(DeedImage.jpeg(from: Data()))
    }
}

// MARK: - 善本页、列表、入口

@MainActor
final class DeedPageTests: XCTestCase {
    private var now: Date { NoteCalendar.date(year: 2026, month: 11, day: 25, hour: 12) }

    private func entry(_ sync: DeedSyncState, visibility: DeedVisibility = .shared) -> DeedEntry {
        DeedEntry(id: UUID(), content: "x", occurredAt: now, createdAt: now, updatedAt: now, visibility: visibility, sync: sync)
    }

    func testListStatusShowsOnlyTheMostImportantThing() {
        XCTAssertEqual(entry(.rejected, visibility: .private).listStatus?.text, "没能同步", "没发成功最要紧，盖过私密")
        XCTAssertEqual(entry(.rejected).listStatus?.warn, true)
        XCTAssertEqual(entry(.pendingCreate, visibility: .private).listStatus?.text, "待同步")
        XCTAssertEqual(entry(.pendingUpdate).listStatus?.text, "待同步")
        XCTAssertEqual(entry(.localOnly, visibility: .private).listStatus?.text, "仅本机")
        XCTAssertEqual(entry(.synced, visibility: .private).listStatus?.text, "私密")
        XCTAssertNil(entry(.synced).listStatus, "已同步又公开的，没什么好提示的")
        XCTAssertEqual(entry(.pendingUpdate).listStatus?.warn, false, "等着发不是出错，不用红字")
    }

    func testOpeningLoadsNamesAndTheImportOfferThenSyncsAndReloads() async {
        let store = DeedStoreClient.testValue
        store.add(DeedEntry(id: UUID(), content: "今天的", occurredAt: now, createdAt: now, updatedAt: now))
        let syncs = LockIsolated(0)
        let feature = TestStore(initialState: DeedFeature.State()) {
            DeedFeature()
        } withDependencies: {
            $0.date.now = now
            $0.deedStore = store
            $0.deedCatalog = DeedCatalogClient(
                cached: { DeedCatalog(categories: [ShanbenCategory(id: "c", name: "与人方便")], tags: [ShanbenTag(id: "t", group: "scene", name: "家庭")]) },
                refresh: { nil }
            )
            $0.deedSync = DeedSyncClient(
                run: { syncs.withValue { $0 += 1 }; return DeedSyncReport() },
                importOffer: { 3 }, queueLocalForImport: { 0 }, dismissImportOffer: {}
            )
        }
        feature.exhaustivity = .off

        await feature.send(.onAppear)
        XCTAssertEqual(feature.state.importOffer, 3)
        XCTAssertEqual(feature.state.names["c"], "与人方便")
        XCTAssertEqual(feature.state.names["t"], "家庭")
        await feature.receive(\.synced)
        XCTAssertEqual(syncs.value, 1, "进来就和服务端对一下")
        XCTAssertEqual(feature.state.stats.total, 1)
    }

    func testImportOfferIsAnsweredOnce() async {
        let queued = LockIsolated(0)
        let dismissed = LockIsolated(0)
        var state = DeedFeature.State()
        state.importOffer = 4
        let feature = TestStore(initialState: state) {
            DeedFeature()
        } withDependencies: {
            $0.deedSync = DeedSyncClient(
                run: { DeedSyncReport() }, importOffer: { 0 },
                queueLocalForImport: { queued.withValue { $0 += 1 }; return 4 },
                dismissImportOffer: { dismissed.withValue { $0 += 1 } }
            )
        }
        feature.exhaustivity = .off

        await feature.send(.importTapped)
        XCTAssertEqual(queued.value, 1)
        XCTAssertEqual(feature.state.importOffer, 0, "同意之后提示就消失")
        XCTAssertEqual(feature.state.toast, "正在把 4 条放到云端")

        await feature.send(.binding(.set(\.importOffer, 4)))
        await feature.send(.importDismissed)
        XCTAssertEqual(dismissed.value, 1)
        XCTAssertEqual(queued.value, 1, "「先不用」不会上传任何东西")
        XCTAssertEqual(feature.state.importOffer, 0)
    }

    func testTheTwoWebPagesOpenFromTheDeedPage() async {
        let hub = TestStore(initialState: QuickNotesFeature.State()) { QuickNotesFeature() } withDependencies: { $0.date.now = now }
        hub.exhaustivity = .off
        await hub.send(.deedTapped)
        let deedID = hub.state.path.ids.first!
        await hub.send(.path(.element(id: deedID, action: .deed(.delegate(.openCircle)))))
        await hub.send(.path(.element(id: deedID, action: .deed(.delegate(.openPaper)))))
        let pages = hub.state.path.compactMap { element -> ShanbenWebPage? in
            if case let .shanbenWeb(state) = element { return state.page }
            return nil
        }
        XCTAssertEqual(pages, [.circle, .paper])
    }

    func testTheWebPagesGetTheLoginTokenUnderTheNameTheH5Reads() {
        XCTAssertEqual(ShanbenWebPage.storage(token: "tok-123"), ["htz_token": "tok-123"])
        XCTAssertEqual(ShanbenWebPage.storage(token: nil), [:], "没登录什么都不写，页面会提示在 App 里打开")
        XCTAssertEqual(ShanbenWebPage.storage(token: ""), [:])
        // 十年持志的 H5 自己占用了 `token` 这个名字，不能写进去
        XCTAssertNil(ShanbenWebPage.storage(token: "x")["token"])
    }

    func testTheWebPagesPointAtTheShanbenRoutesOfTheTenYearsSite() {
        XCTAssertEqual(ShanbenWebPage.circle.url, WebPage.shanbenCircle)
        XCTAssertEqual(ShanbenWebPage.paper.url, WebPage.shanbenPaper)
        for url in [WebPage.shanbenCircle, WebPage.shanbenPaper] {
            XCTAssertEqual(url.host, "app.htzchina.org")
            XCTAssertTrue(url.absoluteString.contains("/tenyears/#/shanben/"))
        }
        XCTAssertTrue(WebPage.shanbenCircle.absoluteString.hasSuffix("/circle"))
        XCTAssertTrue(WebPage.shanbenPaper.absoluteString.hasSuffix("/paper"))
    }

    /// 帮助页的话要和实际行为一致：默认分享、每条可关、存在云端、旧记录要同意才上传，
    /// 而且不能还在说「只存在这台手机上」「默认只有你自己看得到」，也不能催人、比较。
    func testHelpPageMatchesWhatTheAppReallyDoes() {
        let text = (DeedGuide.whoCanSee + DeedGuide.categoriesAndPhotos).joined(separator: "\n")
        for stale in ["存在这台手机上。", "默认只有你自己看得到，存在", "只存在这台手机"] {
            XCTAssertFalse(text.contains(stale), "过时的说法：\(stale)")
        }
        XCTAssertTrue(text.contains("默认分享到「善本圈」"))
        XCTAssertTrue(text.contains("关掉「分享到善本圈」"))
        XCTAssertTrue(text.contains("放到云端"))
        XCTAssertTrue(text.contains("没有连续天数，也不催你"))
        for banned in ["还差", "必须", "错过", "加油", "情绪管理"] {
            XCTAssertFalse(text.contains(banned), "不该出现：\(banned)")
        }
    }
}
