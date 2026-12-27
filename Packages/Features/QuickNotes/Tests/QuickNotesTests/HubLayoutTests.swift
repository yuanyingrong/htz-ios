import ComposableArchitecture
import XCTest
@testable import QuickNotes

@MainActor
final class HubLayoutTests: XCTestCase {
    func testDefaultShowsEverythingInTheUsualOrder() {
        let layout = HubLayout.default
        XCTAssertEqual(layout.order, [.checkIn, .wait, .practice, .deed, .observation, .alarms])
        XCTAssertTrue(layout.hidden.isEmpty)
        XCTAssertEqual(layout.visible(showsNotes: true, showsCheckIn: true), HubItem.allCases)
    }

    func testEachCardIsShownOrHiddenOnItsOwn() {
        var layout = HubLayout.default
        layout.setShown(.deed, false)
        layout.setShown(.alarms, false)
        XCTAssertEqual(layout.visible(showsNotes: true, showsCheckIn: true), [.checkIn, .wait, .practice, .observation])
        XCTAssertFalse(layout.isShown(.deed))
        layout.setShown(.deed, true)
        XCTAssertTrue(layout.isShown(.deed))
        XCTAssertEqual(layout.visible(showsNotes: true, showsCheckIn: true).count, 5)
    }

    func testTheSettingsSwitchesStillDecideWhichPartsExist() {
        let layout = HubLayout.default
        XCTAssertEqual(layout.visible(showsNotes: false, showsCheckIn: true), [.checkIn])
        XCTAssertEqual(layout.visible(showsNotes: true, showsCheckIn: false), [.wait, .practice, .deed, .observation, .alarms])
        XCTAssertTrue(layout.visible(showsNotes: false, showsCheckIn: false).isEmpty)
    }

    func testDraggingReordersTheCards() {
        var layout = HubLayout.default
        // Move 养气功课 (index 2) to the very top.
        layout.move(within: HubItem.allCases, from: IndexSet(integer: 2), to: 0)
        XCTAssertEqual(layout.order, [.practice, .checkIn, .wait, .deed, .observation, .alarms])
        // Move 每日打卡 (index 1) to the end (onMove's destination is past the last row).
        layout.move(within: HubItem.allCases, from: IndexSet(integer: 1), to: 6)
        XCTAssertEqual(layout.order, [.practice, .wait, .deed, .observation, .alarms, .checkIn])
    }

    func testReorderingOnlyTouchesTheCardsTheEditorListed() {
        // 每日打卡 is switched off in 系统设置, so the editor lists five cards and its slot must not shift.
        var layout = HubLayout(order: [.practice, .checkIn, .deed, .wait, .observation, .alarms])
        let listed = layout.available(showsNotes: true, showsCheckIn: false)
        XCTAssertEqual(listed, [.practice, .deed, .wait, .observation, .alarms])
        layout.move(within: listed, from: IndexSet(integer: 4), to: 0)
        XCTAssertEqual(layout.visible(showsNotes: true, showsCheckIn: false), [.alarms, .practice, .deed, .wait, .observation])
        XCTAssertEqual(layout.order.firstIndex(of: .checkIn), 1, "the card that was not listed keeps its place")
        XCTAssertEqual(Set(layout.order), Set(HubItem.allCases))
    }

    func testANewCardGoesAtTheEndAndDuplicatesAreDropped() {
        let old = HubLayout(order: [.deed, .deed, .practice], hidden: [])
        XCTAssertEqual(old.order, [.deed, .practice, .checkIn, .wait, .observation, .alarms])
    }

    func testOldOrUnknownSavedLayoutsStillLoad() throws {
        let json = #"{"order":["wait","somethingNew","practice"],"hidden":["deed","gone"]}"#
        let layout = try JSONDecoder().decode(HubLayout.self, from: Data(json.utf8))
        XCTAssertEqual(layout.order, [.wait, .practice, .checkIn, .deed, .observation, .alarms])
        XCTAssertEqual(layout.hidden, [.deed])
        let empty = try JSONDecoder().decode(HubLayout.self, from: Data("{}".utf8))
        XCTAssertEqual(empty, .default)
    }

    func testLayoutRoundTripsThroughJSON() throws {
        var layout = HubLayout.default
        layout.setShown(.observation, false)
        layout.move(within: HubItem.allCases, from: IndexSet(integer: 4), to: 0)
        let data = try JSONEncoder().encode(layout)
        XCTAssertEqual(try JSONDecoder().decode(HubLayout.self, from: data), layout)
    }

    // MARK: editor

    func testEditorSavesEveryChange() async {
        let client = HubLayoutClient.testValue
        let store = TestStore(initialState: HubLayoutFeature.State(showsNotes: true, showsCheckIn: true)) {
            HubLayoutFeature()
        } withDependencies: {
            $0.hubLayout = client
        }
        store.exhaustivity = .off
        await store.send(.toggled(.deed, false))
        XCTAssertEqual(client.load().hidden, [.deed])
        await store.send(.moved(IndexSet(integer: 4), 0))
        XCTAssertEqual(client.load().order.first, .observation)
        await store.send(.resetTapped)
        XCTAssertEqual(client.load(), .default)
    }

    func testEditorListsOnlyWhatIsSwitchedOn() {
        XCTAssertEqual(HubLayoutFeature.State(showsNotes: true, showsCheckIn: false).items.contains(.checkIn), false)
        XCTAssertEqual(HubLayoutFeature.State(showsNotes: false, showsCheckIn: true).items, [.checkIn])
    }

    func testHubPicksUpTheSavedLayout() async {
        let client = HubLayoutClient.testValue
        var layout = HubLayout.default
        layout.setShown(.practice, false)
        client.save(layout)
        let store = TestStore(initialState: QuickNotesFeature.State()) {
            QuickNotesFeature()
        } withDependencies: {
            $0.hubLayout = client
            $0.date.now = Date(timeIntervalSince1970: 1_800_000_000)
        }
        store.exhaustivity = .off
        await store.send(.onAppear)
        await store.receive(\.layoutLoaded)
        XCTAssertFalse(store.state.layout.isShown(.practice))
        await store.send(.customizeTapped)
        XCTAssertEqual(store.state.path.count, 1)
    }

    func testHidingACardNeverTouchesItsData() {
        // The layout is only a list of names: nothing about alarms, records or reminders lives in it.
        var layout = HubLayout.default
        layout.setShown(.alarms, false)
        layout.setShown(.wait, false)
        let alarms = AlarmStoreClient.testValue
        alarms.add(Alarm(name: "打坐结束"))
        XCTAssertEqual(alarms.all().count, 1)
        XCTAssertEqual(layout.hidden, [.alarms, .wait])
    }
}
