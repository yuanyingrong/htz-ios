import ComposableArchitecture
import NetworkKit
import PlayerFeature
import XCTest
@testable import Home

final class SharedAlbumLinkTests: XCTestCase {
    private let id = "68522e90bfd2bf2593d6fa63"
    private let landing = "https://htzclass.com/resources/apk/redirect.html"

    func testExistingSharedCardAndBrowserEntryPoints() throws {
        let url = ShareContent.album(id: id, title: "甲", description: nil, imageURL: nil).url
        XCTAssertEqual(url.absoluteString, "\(landing)?id=album\(id)")
        for store in [false, true] {
            let scheme = store ? "htzstore" : "htznext"
            let browser = try XCTUnwrap(URL(string: "\(scheme)://album?id=\(id)"))
            XCTAssertEqual(SharedAlbumLink(url: url, isStore: store)?.id, id)
            XCTAssertEqual(SharedAlbumLink(url: browser, isStore: store)?.id, id)
            XCTAssertNil(SharedAlbumLink(url: browser, isStore: !store))
            let withTracking = try XCTUnwrap(URL(string: "\(landing)?from=wx&id=album\(id)&channel=1"))
            XCTAssertEqual(SharedAlbumLink(url: withTracking, isStore: store)?.id, id)
        }
    }

    func testRejectsEpisodesCallbacksWidgetsAndMalformedLinks() throws {
        let episode = ShareContent.episode(id: id, title: "甲", album: nil, imageURL: nil)
        XCTAssertNil(SharedAlbumLink(url: episode.url))
        for raw in [
            "\(landing)?id=album", "\(landing)?id=album1&id=album2",
            "\(landing)?id=album%2Fetc", "\(landing)?id=album%26url%3Devil",
            "https://htzclass.com.evil.test/resources/apk/redirect.html?id=album1",
            "https://htzclass.com/next/?id=album1", "https://htzclass.com/store/?id=album1",
            "htznext://quicknotes/practice", "htznext://album?id=1&id=2",
            "htznext://album/other?id=1", "htznext://album?id=" + String(repeating: "x", count: 129)
        ] {
            XCTAssertNil(SharedAlbumLink(url: try XCTUnwrap(URL(string: raw)), isStore: false), raw)
        }
    }

    @MainActor
    func testSharedAlbumReplacesNavigationOnceAndKeepsTrialPermissions() async throws {
        let link = try XCTUnwrap(SharedAlbumLink(url: URL(string: "\(landing)?id=album\(id)")!))
        let locked = Album(id: id, name: "甲", imageUrl: nil, isPaid: true, isPurchased: false)
        let trial = Album(id: id, name: "甲", imageUrl: nil, isPaid: true, isPurchased: false, hasTrial: true)
        let other = Album(id: "b", name: "乙", imageUrl: nil)
        XCTAssertNil(link.visibleAlbum(in: [other, locked]))
        XCTAssertEqual(link.visibleAlbum(in: [other, trial]), trial)
        let store = TestStore(initialState: AlbumsFeature.State()) { AlbumsFeature() }
        store.exhaustivity = .off
        await store.send(.albumTapped(other))
        await store.send(.openSharedAlbum(locked))
        guard case let .albumDetail(original)? = store.state.path.last else { return XCTFail() }
        XCTAssertEqual(original.album.id, other.id)
        await store.send(.openSharedAlbum(trial))
        let firstPath = store.state.path
        await store.send(.openSharedAlbum(trial))
        XCTAssertEqual(store.state.path, firstPath)
        XCTAssertEqual(store.state.path.count, 1)
        guard case let .albumDetail(detail)? = store.state.path.last else { return XCTFail() }
        XCTAssertEqual(detail.album.id, id)
        XCTAssertTrue(detail.needsPurchase)
    }
}
