import XCTest
@testable import NetworkKit

final class AlbumTests: XCTestCase {
    func testAlbumDecoding() throws {
        let json = """
        {
            "albumId": "123",
            "albumName": "Test Album",
            "imageUrl": "https://example.com/image.jpg"
        }
        """.data(using: .utf8)!
        
        let decoder = JSONDecoder()
        let album = try decoder.decode(Album.self, from: json)
        
        XCTAssertEqual(album.id, "123")
        XCTAssertEqual(album.name, "Test Album")
        XCTAssertEqual(album.imageUrl, "https://example.com/image.jpg")
    }
    
    func testAlbumListDecoding() throws {
        let json = """
        [
            {
                "albumId": "1",
                "albumName": "Album 1"
            },
            {
                "albumId": "2",
                "albumName": "Album 2",
                "imageUrl": "url2"
            }
        ]
        """.data(using: .utf8)!
        
        let decoder = JSONDecoder()
        let albums = try decoder.decode([Album].self, from: json)
        
        XCTAssertEqual(albums.count, 2)
        XCTAssertEqual(albums[0].id, "1")
        XCTAssertEqual(albums[1].name, "Album 2")
        XCTAssertFalse(albums[0].isPaid)
    }

    func testPaidFieldsDecode() throws {
        let json = """
        {
            "id": "9",
            "name": "付费专辑",
            "cover": "cover.jpg",
            "description": "简介",
            "isPaid": true,
            "price": 9900,
            "isPurchased": false,
            "paidUrl": "https://example.com/pay"
        }
        """.data(using: .utf8)!
        let album = try JSONDecoder().decode(Album.self, from: json)
        XCTAssertTrue(album.isPaid)
        XCTAssertEqual(album.price, 9900)
        XCTAssertEqual(album.priceInYuan, 99)
        XCTAssertFalse(album.isPurchased)
        XCTAssertEqual(album.paidUrl, "https://example.com/pay")
        XCTAssertEqual(album.description, "简介")
        let kept = album.replacingImageUrl("https://signed")
        XCTAssertEqual(kept.imageUrl, "https://signed")
        XCTAssertTrue(kept.isPaid)
        XCTAssertFalse(album.isLibraryVisible)
    }

    func testLibraryVisibleKeepsFreePurchasedAndTeasers() {
        let free = Album(id: "1", name: "免费", imageUrl: nil, isPaid: false)
        let owned = Album(id: "2", name: "已购", imageUrl: nil, isPaid: true, isPurchased: true)
        let locked = Album(id: "3", name: "未购无试听", imageUrl: nil, isPaid: true, isPurchased: false, hasTrial: false)
        let teaser = Album(id: "4", name: "未购有试听", imageUrl: nil, isPaid: true, isPurchased: false, hasTrial: true)
        XCTAssertTrue(free.isLibraryVisible)
        XCTAssertTrue(owned.isLibraryVisible)
        XCTAssertFalse(locked.isLibraryVisible)
        XCTAssertTrue(teaser.isLibraryVisible)
        XCTAssertTrue(teaser.showsAllEpisodes == false)
        XCTAssertTrue(owned.showsAllEpisodes)
        let visible = [free, owned, locked, teaser].libraryVisible
        XCTAssertEqual(visible.map(\.id), ["1", "2", "4"])
        XCTAssertEqual([free, owned, locked, teaser].libraryVisibleIDs, Set(["1", "2", "4"]))
    }

    func testHasTrialDecodesFromSnakeCaseKeyViaExplicitKey() throws {
        let json = """
        {
            "id": "9",
            "name": "付费",
            "isPaid": true,
            "isPurchased": false,
            "hasTrial": true
        }
        """.data(using: .utf8)!
        let album = try JSONDecoder().decode(Album.self, from: json)
        XCTAssertTrue(album.hasTrial)
        XCTAssertTrue(album.isLibraryVisible)
    }

    func testEpisodeGateAllowsTrialsOnlyOnTeasers() {
        let teaser = Album(id: "t", name: "试听专辑", imageUrl: nil, isPaid: true, isPurchased: false, hasTrial: true)
        let owned = Album(id: "o", name: "已购", imageUrl: nil, isPaid: true, isPurchased: true, hasTrial: true)
        let gate = LibraryEpisodeGate(albums: [teaser, owned], trialItemIDs: ["trial-1"])
        XCTAssertTrue(gate.allowsEpisode(sutraId: "t", itemId: "trial-1"))
        XCTAssertFalse(gate.allowsEpisode(sutraId: "t", itemId: "paid-9"))
        XCTAssertTrue(gate.allowsEpisode(sutraId: "o", itemId: "paid-9"))
        XCTAssertFalse(gate.allowsAlbum("missing"))
    }
}
