import ComposableArchitecture
import XCTest
@testable import QuickNotes

/// 养气功课 / 宽两秒小组件（以及旧的善本链接）在 App 这一侧要保证的几件事。小组件自己的逻辑在 QuickNotesCoreTests。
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

    func testOpeningTheDeedLinkShowsTheShanbenWebPage() async {
        let store = hub()
        await store.send(.open(.deed))
        XCTAssertEqual(store.state.path.count, 1)
        guard case let .shanbenWeb(web) = store.state.path.first else { return XCTFail("应该是善本（H5）页") }
        XCTAssertEqual(web.page, .home)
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

    func testHomeShortcutOpensTheMatchingDailyPage() async {
        var state = QuickNotesFeature.State()
        state.showsNotes = true
        state.showsCheckIn = true
        let store = TestStore(initialState: state) {
            QuickNotesFeature()
        } withDependencies: {
            $0.date.now = noon
        }
        store.exhaustivity = .off

        await store.send(.openShortcut(.checkIn))
        guard case .checkIn = store.state.path.first else { return XCTFail("应该是每日打卡页") }

        await store.send(.openShortcut(.deed))
        await store.skipReceivedActions()
        XCTAssertEqual(store.state.path.count, 1)
        guard case .shanbenWeb = store.state.path.first else { return XCTFail("应该是善本页") }

        await store.send(.openShortcut(.wait))
        await store.skipReceivedActions()
        guard case .wait = store.state.path.first else { return XCTFail("应该是宽两秒页") }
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
        guard case .shanbenWeb = store.state.path.first else { return XCTFail("应该是善本页") }
    }

    /// 第一次点桌面小组件进入，退回桌面后第二次再点：必须保留并刷新数据，不能落成空的初始 State。
    func testReopeningSameWidgetLinkKeepsDataLoaded() async {
        let practice = PracticeStoreClient.testValue
        var day = PracticeDay(dayStart: noon)
        day.zhanFirstMinutes = 60
        practice.upsert(day)

        let store = TestStore(initialState: QuickNotesFeature.State()) {
            QuickNotesFeature()
        } withDependencies: {
            $0.practiceStore = practice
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

    // MARK: 善本卡片的条数取自服务端

    func testTheHubShowsTheDeedCountsFromTheServerAndKeepsThemWhenItCannotLoad() async {
        let answers = LockIsolated<[NoteStats?]>([NoteStats(today: 2, total: 31), nil])
        let store = TestStore(initialState: QuickNotesFeature.State()) {
            QuickNotesFeature()
        } withDependencies: {
            $0.shanbenStats = ShanbenStatsClient { answers.withValue { $0.removeFirst() } }
            $0.date.now = noon
        }
        store.exhaustivity = .off

        await store.send(.onAppear)
        await store.receive(\.deedStatsLoaded)
        XCTAssertEqual(store.state.deedStats, NoteStats(today: 2, total: 31))

        // 没网 / 没登录：卡片保持原来的数，不归零
        await store.send(.onAppear)
        await store.skipReceivedActions()
        XCTAssertEqual(store.state.deedStats, NoteStats(today: 2, total: 31))
    }
}
