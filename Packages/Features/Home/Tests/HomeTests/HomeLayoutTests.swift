import ComposableArchitecture
import XCTest
@testable import Home

@MainActor
final class HomeLayoutTests: XCTestCase {
    func testDefaultShowsEveryCardInTheUsualOrder() {
        let layout = HomeLayout.default
        XCTAssertEqual(layout.order, HomeItem.allCases)
        XCTAssertTrue(layout.hidden.isEmpty)
        XCTAssertEqual(layout.visible(showsDailyCourse: true), HomeItem.allCases)
    }

    func testDailyCourseSwitchHidesItsCardsWithoutChangingTheSavedLayout() {
        var layout = HomeLayout.default
        layout.setShown(.study, false)
        XCTAssertEqual(
            layout.visible(showsDailyCourse: false),
            [.recommendations, .history, .shanbenCircle]
        )
        XCTAssertFalse(layout.isShown(.study))
        XCTAssertEqual(layout.available(showsDailyCourse: false), [.recommendations, .history, .shanbenCircle, .study])
    }

    func testDraggingReordersOnlyTheListedCards() {
        var layout = HomeLayout.default
        let listed = layout.available(showsDailyCourse: false)
        layout.move(within: listed, from: IndexSet(integer: 3), to: 0)
        XCTAssertEqual(layout.visible(showsDailyCourse: false).first, .study)
        XCTAssertEqual(layout.order.firstIndex(of: .shortcuts), 0, "没出现在编辑列表里的卡片留在原位")
    }

    func testUnknownSavedNamesAreDroppedAndNewCardsGoLast() throws {
        let json = #"{"order":["study","gone","history"],"hidden":["group","missing"]}"#
        let layout = try JSONDecoder().decode(HomeLayout.self, from: Data(json.utf8))
        XCTAssertEqual(layout.order.prefix(2), [.study, .history])
        XCTAssertEqual(Set(layout.order), Set(HomeItem.allCases))
        XCTAssertEqual(layout.hidden, [.group])
    }

    func testEditorSavesEveryChange() async {
        let client = HomeLayoutClient.testValue
        let store = TestStore(initialState: HomeLayoutFeature.State(showsDailyCourse: true)) {
            HomeLayoutFeature()
        } withDependencies: {
            $0.homeLayout = client
        }
        store.exhaustivity = .off
        await store.send(.toggled(.history, false))
        XCTAssertEqual(client.load().hidden, [.history])
        await store.send(.moved(IndexSet(integer: 6), 0))
        XCTAssertEqual(client.load().order.first, .study)
        await store.send(.resetTapped)
        XCTAssertEqual(client.load(), .default)
    }

    func testHomeReloadsTheLayoutWhenItAppears() async {
        let client = HomeLayoutClient.testValue
        var layout = HomeLayout.default
        layout.setShown(.recommendations, false)
        client.save(layout)
        let store = TestStore(initialState: HomeFeature.State()) {
            HomeFeature()
        } withDependencies: {
            $0.homeLayout = client
        }
        store.exhaustivity = .off
        await store.send(.layoutReturned)
        XCTAssertFalse(store.state.layout.isShown(.recommendations))
        await store.send(.customizeTapped(showsDailyCourse: true))
        XCTAssertEqual(store.state.path.count, 1)
    }
}
