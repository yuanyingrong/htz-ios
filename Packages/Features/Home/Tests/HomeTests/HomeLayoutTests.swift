import ComposableArchitecture
import XCTest
@testable import Home

@MainActor
final class HomeLayoutTests: XCTestCase {
    func testDefaultShowsEveryCardInTheUsualOrder() {
        let layout = HomeLayout.default
        XCTAssertEqual(layout.order, HomeItem.allCases)
        XCTAssertTrue(layout.hidden.isEmpty)
        XCTAssertEqual(layout.visible(), HomeItem.allCases)
    }

    func testHidingACardDoesNotChangeTheSavedOrder() {
        var layout = HomeLayout.default
        layout.setShown(.study, false)
        XCTAssertEqual(layout.visible(), [.recommendations, .history])
        XCTAssertFalse(layout.isShown(.study))
        XCTAssertEqual(layout.available(), HomeItem.allCases)
    }

    func testDraggingReordersOnlyTheListedCards() {
        var layout = HomeLayout.default
        layout.move(within: layout.available(), from: IndexSet(integer: 2), to: 0)
        XCTAssertEqual(layout.visible().first, .study)
    }

    func testUnknownSavedNamesAreDroppedAndNewCardsGoLast() throws {
        let json = #"{"order":["study","gone","history"],"hidden":["recommendations","missing"]}"#
        let layout = try JSONDecoder().decode(HomeLayout.self, from: Data(json.utf8))
        XCTAssertEqual(layout.order.prefix(2), [.study, .history])
        XCTAssertEqual(Set(layout.order), Set(HomeItem.allCases))
        XCTAssertEqual(layout.hidden, [.recommendations])
    }

    func testEditorSavesEveryChange() async {
        let client = HomeLayoutClient.testValue
        let store = TestStore(initialState: HomeLayoutFeature.State()) {
            HomeLayoutFeature()
        } withDependencies: {
            $0.homeLayout = client
        }
        store.exhaustivity = .off
        await store.send(.toggled(.history, false))
        XCTAssertEqual(client.load().hidden, [.history])
        await store.send(.moved(IndexSet(integer: 2), 0))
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
        await store.send(.customizeTapped)
        XCTAssertEqual(store.state.path.count, 1)
    }
}
