import XCTest
@testable import NetworkKit

final class SignedMediaResponsesTests: XCTestCase {
    func testSutraCoverURLResponseDecoding() throws {
        let json = """
        {
            "sutra_id": "68522e90bfd2bf2593d6fa63",
            "cover_id": "production/68ff7068bfd2bf16f3f1288e",
            "signed_url": "https://htz-sutra.oss-cn-shanghai.aliyuncs.com/production/test.jpg?x-oss-signature=123",
            "expire_seconds": 3600
        }
        """.data(using: .utf8)!
        
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let resp = try decoder.decode(SutraCoverURLResponse.self, from: json)
        
        XCTAssertEqual(resp.sutraId, "68522e90bfd2bf2593d6fa63")
        XCTAssertEqual(resp.coverId, "production/68ff7068bfd2bf16f3f1288e")
        XCTAssertTrue(resp.signedUrl?.contains("signature=123") == true)
        XCTAssertEqual(resp.expireSeconds, 3600)
    }
    
    func testSutraItemFileURLResponseDecoding() throws {
        let json = """
        {
            "sutra_id": "69faa6f8bfd2bf74f285808c",
            "sutra_item_id": "6a296007bfd2bf208ba0807d",
            "is_paid": 1,
            "is_trial": 1,
            "expire_seconds": 3600,
            "signed_urls": {
                "audio": "https://htz-sutra.oss-cn-shanghai.aliyuncs.com/audio.mp3?x-oss-signature=abc",
                "explanation_lyric": "https://htz-sutra.oss-cn-shanghai.aliyuncs.com/lyric.lrc?x-oss-signature=def"
            }
        }
        """.data(using: .utf8)!
        
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let resp = try decoder.decode(SutraItemFileURLResponse.self, from: json)
        
        XCTAssertEqual(resp.sutraId, "69faa6f8bfd2bf74f285808c")
        XCTAssertEqual(resp.sutraItemId, "6a296007bfd2bf208ba0807d")
        XCTAssertEqual(resp.isPaid, 1)
        XCTAssertEqual(resp.isTrial, 1)
        XCTAssertEqual(LibraryAPI.mediaSignatureLifetime, 14_400)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let media = LibraryAPI.mediaURLs(resp, requestedAt: start)
        XCTAssertEqual(media.expiresAt, start.addingTimeInterval(3600), "以服务端实际签发时长为准")
        XCTAssertEqual(resp.signedUrls?.audio, "https://htz-sutra.oss-cn-shanghai.aliyuncs.com/audio.mp3?x-oss-signature=abc")
        XCTAssertEqual(resp.signedUrls?.explanationLyric, "https://htz-sutra.oss-cn-shanghai.aliyuncs.com/lyric.lrc?x-oss-signature=def")
    }

    func testHTTPSignedMediaURLsUpgradeToHTTPS() {
        XCTAssertEqual(
            MediaTime.ossURL("http://htz-sutra.oss-cn-shanghai.aliyuncs.com/cover.jpg?x-oss-signature=abc")?.absoluteString,
            "https://htz-sutra.oss-cn-shanghai.aliyuncs.com/cover.jpg?x-oss-signature=abc"
        )
        XCTAssertEqual(
            MediaTime.httpsMediaURL("http://htz-sutra.oss-cn-shanghai.aliyuncs.com/lyric.lrc?x-oss-signature=def"),
            "https://htz-sutra.oss-cn-shanghai.aliyuncs.com/lyric.lrc?x-oss-signature=def"
        )
        XCTAssertEqual(
            MediaTime.httpsMediaURL("https://htz-sutra.oss-cn-shanghai.aliyuncs.com/audio.mp3"),
            "https://htz-sutra.oss-cn-shanghai.aliyuncs.com/audio.mp3"
        )
        XCTAssertEqual(
            MediaTime.httpsMediaURL("http://example.com/cover.jpg"),
            "http://example.com/cover.jpg"
        )

        let data = SutraItemFileURLResponse(
            sutraId: "s",
            sutraItemId: "i",
            isPaid: 0,
            isTrial: 1,
            expireSeconds: 3600,
            signedUrls: .init(
                audio: "http://htz-sutra.oss-cn-shanghai.aliyuncs.com/audio.mp3?x-oss-signature=abc",
                originalLyric: "http://htz-sutra.oss-cn-shanghai.aliyuncs.com/original.lrc?x-oss-signature=ghi",
                explanationLyric: "http://htz-sutra.oss-cn-shanghai.aliyuncs.com/lyric.lrc?x-oss-signature=def"
            )
        )
        let media = LibraryAPI.mediaURLs(data, requestedAt: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(media.audioURL?.scheme, "https")
        XCTAssertEqual(media.originalLyricURL?.scheme, "https")
        XCTAssertEqual(media.explanationLyricURL?.scheme, "https")
        XCTAssertEqual(media.audioURL?.host, "htz-sutra.oss-cn-shanghai.aliyuncs.com")
    }
}
