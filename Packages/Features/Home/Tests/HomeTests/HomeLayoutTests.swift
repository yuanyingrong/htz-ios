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

    func testRegisteredCardsCanBeHiddenAndReordered() throws {
        let previousCards = HomeAcademySlot.cards
        let previousDaily = HomeAcademySlot.showsDailyCourse
        defer {
            HomeAcademySlot.cards = previousCards
            HomeAcademySlot.showsDailyCourse = previousDaily
        }
        HomeAcademySlot.cards = [
            HomeAcademyCard(id: "extraDaily", title: "A", icon: "a", needsDailyCourse: true),
            HomeAcademyCard(id: "extra", title: "B", icon: "b", needsDailyCourse: false)
        ]
        HomeAcademySlot.showsDailyCourse = { true }
        let daily = try XCTUnwrap(HomeItem(rawValue: "extraDaily"))
        let extra = try XCTUnwrap(HomeItem(rawValue: "extra"))

        var layout = HomeLayout.default
        XCTAssertEqual(layout.order, [.recommendations, .history, daily, extra, .study])
        layout.setShown(extra, false)
        layout.move(within: layout.available(), from: IndexSet(integer: 2), to: 0)
        let restored = try JSONDecoder().decode(HomeLayout.self, from: JSONEncoder().encode(layout))
        XCTAssertEqual(restored, layout)
        XCTAssertEqual(restored.visible(), [daily, .recommendations, .history, .study])

        HomeAcademySlot.showsDailyCourse = { false }
        XCTAssertEqual(restored.available(), [.recommendations, .history, extra, .study])
        XCTAssertEqual(restored.visible(), [.recommendations, .history, .study])

        HomeAcademySlot.cards = []
        XCTAssertEqual(HomeLayout.default.available(), [.recommendations, .history, .study])
        XCTAssertNil(HomeItem(rawValue: "extra"))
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
