import XCTest
@testable import NetworkKit

final class LocalFavoritesTests: XCTestCase {
    func testReplaceCachedAndClear() {
        let store = LocalFavorites(fileURL: nil)
        let item = FavoriteItem(
            id: "a",
            serverId: "srv-a",
            sutraItemId: "a",
            sutraId: "s",
            title: "甲",
            sutraName: "专辑",
            cover: ""
        )
        store.replace([item])
        XCTAssertEqual(store.cached().map(\.id), ["a"])

        store.remove(serverId: "srv-a")
        XCTAssertTrue(store.cached().isEmpty)

        store.replace([item])
        store.removeAll()
        XCTAssertTrue(store.cached().isEmpty)
    }
}
