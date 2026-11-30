import ComposableArchitecture
import XCTest
@testable import QuickNotes

/// 善本 / 养气功课小组件在 App 这一侧要保证的几件事。小组件自己的逻辑在 QuickNotesCoreTests。
@MainActor
final class WidgetSupportTests: XCTestCase {
    private var noon: Date { NoteCalendar.date(year: 2026, month: 11, day: 11, hour: 12) }

    private func hub() -> TestStoreOf<QuickNotesFeature> {
        let store = TestStore(initialState: QuickNotesFeature.State()) {
            QuickNotesFeature()
        } withDependencies: {
            $0.date.now = noon
        }
        store.exhaustivity = .off
        return store
    }

    // MARK: 点小组件打开页面

    func testOpeningTheDeedLinkShowsTheDeedPage() async {
        let store = hub()
        await store.send(.open(.deed))
        XCTAssertEqual(store.state.path.count, 1)
        guard case .deed = store.state.path.first else { return XCTFail("应该是善本页") }
    }

    func testOpeningThePracticeLinkShowsThePracticePage() async {
        let store = hub()
        await store.send(.open(.practice))
        XCTAssertEqual(store.state.path.count, 1)
        guard case .practice = store.state.path.first else { return XCTFail("应该是养气功课页") }
    }

    func testOpeningTheWaitLinkShowsTheWaitPage() async {
        let store = hub()
        await store.send(.open(.wait))
        XCTAssertEqual(store.state.path.count, 1)
        guard case .wait = store.state.path.first else { return XCTFail("应该是宽两秒页") }
    }

    /// 每一个链接都必须能打开一个页面：以后新增链接却忘了在日课里接上，这里会报红。
    func testEveryLinkOpensExactlyOnePage() async {
        for link in QuickNotesLink.allCases {
            let store = hub()
            await store.send(.open(link))
            XCTAssertEqual(store.state.path.count, 1, "\(link)")
        }
    }

    /// 学员正在日课里翻着别的页面时点了小组件：回到日课根再进去，返回键不会落在奇怪的地方。
    func testTheLinkStartsFromTheHubRootWhateverWasOpen() async {
        let store = hub()
        await store.send(.waitTapped)
        await store.send(.alarmsTapped)
        XCTAssertEqual(store.state.path.count, 2)

        await store.send(.open(.practice))
        XCTAssertEqual(store.state.path.count, 1)
        guard case .practice = store.state.path.first else { return XCTFail("应该是养气功课页") }

        await store.send(.open(.deed))
        XCTAssertEqual(store.state.path.count, 1)
        guard case .deed = store.state.path.first else { return XCTFail("应该是善本页") }
    }

    /// 第一次点桌面小组件进入，退回桌面后第二次再点：必须保留并刷新数据，不能落成空的初始 State。
    func testReopeningSameWidgetLinkKeepsDataLoaded() async {
        let practice = PracticeStoreClient.testValue
        var day = PracticeDay(dayStart: noon)
        day.zhanFirstMinutes = 60
        practice.upsert(day)

        let deed = DeedStoreClient.testValue
        deed.add(DeedEntry(
            id: UUID(),
            content: "礼让行人",
            kind: .fearless,
            occurredAt: noon,
            createdAt: noon,
            updatedAt: noon
        ))

        let store = TestStore(initialState: QuickNotesFeature.State()) {
            QuickNotesFeature()
        } withDependencies: {
            $0.practiceStore = practice
            $0.deedStore = deed
            $0.date.now = noon
        }
        store.exhaustivity = .off

        // 第一次点养气功课小组件
        await store.send(.open(.practice))
        await store.skipReceivedActions()
        guard case let .practice(first) = store.state.path.first else { return XCTFail("应该是养气功课页") }
        XCTAssertEqual(first.breakdown.total, 12)

        // 第二次再点养气功课小组件（模拟退回桌面后再次点击）
        await store.send(.open(.practice))
        await store.skipReceivedActions()
        XCTAssertEqual(store.state.path.count, 1)
        guard case let .practice(second) = store.state.path.first else { return XCTFail("应该是养气功课页") }
        XCTAssertEqual(second.breakdown.total, 12)

        // 切换到善本小组件，再点一次善本小组件
        await store.send(.open(.deed))
        await store.skipReceivedActions()
        guard case let .deed(firstDeed) = store.state.path.first else { return XCTFail("应该是善本页") }
        XCTAssertEqual(firstDeed.stats.today, 1)

        await store.send(.open(.deed))
        await store.skipReceivedActions()
        guard case let .deed(secondDeed) = store.state.path.first else { return XCTFail("应该是善本页") }
        XCTAssertEqual(secondDeed.stats.today, 1)
    }

    // MARK: 养气功课页的分和小组件的分来自同一个函数

    func testTheHubScoreIsTheWidgetScore() async {
        let practice = PracticeStoreClient.testValue
        var day = PracticeDay(dayStart: noon)
        day.zhanFirstMinutes = 60
        practice.upsert(day)
        let wait = WaitStoreClient.testValue
        for i in 0..<20 { wait.add(WaitEntry(id: UUID(), occurredAt: noon.addingTimeInterval(Double(i)), stage: .wide)) }

        let store = TestStore(initialState: QuickNotesFeature.State()) {
            QuickNotesFeature()
        } withDependencies: {
            $0.practiceStore = practice
            $0.waitStore = wait
            $0.date.now = noon
        }
        store.exhaustivity = .off
        await store.send(.onAppear)
        await store.receive(\.practiceScoreLoaded)

        let widget = PracticeReader.today(days: practice.all(), waitEntries: wait.all(), stage: wait.stage() ?? .wide, now: noon)
        XCTAssertEqual(store.state.practiceScore, widget.score)
        XCTAssertEqual(store.state.practiceScore, 28) // 站桩 12 + 宽两秒 16
    }

    // MARK: 小组件读的善本文件，就是 App 写的那份

    /// 小组件只认善本文件里的 `id` 和 `occurredAt`。用真实的 `DeedEntry` 写文件再用小组件的计数读回来，
    /// 谁改了文件名或字段名，这条会立刻报红，而不是小组件悄悄一直显示 0。
    func testTheWidgetCountsWhatTheAppWrote() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("deed-widget-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = RecordStore<DeedEntry>(name: DeedCounter.storeName, directory: dir, account: { "alice" })
        func entry(_ n: Int, at date: Date, kind: DeedKind?, visibility: DeedVisibility) -> DeedEntry {
            DeedEntry(
                id: UUID(uuidString: "00000000-0000-0000-0000-00000000000\(n)")!,
                content: "善行 \(n)",
                kind: kind,
                occurredAt: date,
                createdAt: date,
                updatedAt: date,
                visibility: visibility
            )
        }
        var deleted = entry(4, at: noon, kind: nil, visibility: .shared)
        deleted.sync = .pendingDelete // 学员删了，还在等着告诉服务端：文件里还有，但不算数
        var synced = entry(5, at: noon, kind: .dharma, visibility: .shared)
        synced.sync = .synced
        synced.serverID = "s5"
        synced.categoryIDs = ["cat_dharma"]
        let entries = [
            entry(1, at: noon, kind: .wealth, visibility: .private),
            entry(2, at: noon.addingTimeInterval(60), kind: nil, visibility: .shared),
            entry(3, at: noon.addingTimeInterval(-86_400), kind: .amends, visibility: .private),
            deleted,
            synced,
        ]
        entries.forEach { store.add($0) }

        XCTAssertEqual(
            DeedCounter.stats(directory: dir, account: "alice", now: noon),
            DeedLogic.stats(entries.filter(\.isVisible), now: noon),
            "小组件数出来的和善本页显示的必须一致（已删除的不算）"
        )
        XCTAssertEqual(DeedCounter.stats(directory: dir, account: "alice", now: noon), NoteStats(today: 3, total: 4))
        XCTAssertEqual(DeedCounter.storeName, "deeds")
    }

    // MARK: 保存之后刷新小组件

    func testDeedWritesTellTheWidgetToRefresh() {
        let calls = LockIsolated(0)
        let client = DeedStoreClient.make(
            RecordStore<DeedEntry>(name: "deeds", directory: nil, account: { "t" }),
            didChange: { calls.withValue { $0 += 1 } }
        )
        let entry = DeedEntry(id: UUID(), content: "x", occurredAt: noon, createdAt: noon, updatedAt: noon)
        client.add(entry)
        client.replace(entry)
        client.remove(entry.id)
        XCTAssertEqual(calls.value, 3)
        _ = client.all()
        XCTAssertEqual(calls.value, 3, "只读不用刷新")
    }

    func testPracticeWritesTellTheWidgetToRefresh() {
        let calls = LockIsolated(0)
        let client = PracticeStoreClient.make(
            RecordStore<PracticeDay>(name: "practice", directory: nil, account: { "t" }),
            didChange: { calls.withValue { $0 += 1 } }
        )
        let day = PracticeDay(dayStart: noon)
        client.upsert(day) // 新增
        client.upsert(day) // 覆盖
        XCTAssertEqual(calls.value, 2)
        XCTAssertEqual(client.all().count, 1)
    }
}
