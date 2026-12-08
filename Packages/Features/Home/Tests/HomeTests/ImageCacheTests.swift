import XCTest
import UIKit
@testable import DesignSystem

final class ImageCacheTests: XCTestCase {
    override func setUp() {
        super.setUp()
        HTZImageCache.resetForTesting()
    }

    override func tearDown() {
        HTZImageCache.resetForTesting()
        super.tearDown()
    }

    func testCachedCoverIgnoresSignedQueryString() async throws {
        let url = try writeSamplePNG()
        let loaded = await HTZImageCache.image(for: url)
        XCTAssertNotNil(loaded)
        XCTAssertNotNil(HTZImageCache.cachedImage(for: url))

        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.query = "Expires=1730000000&Signature=abc"
        let signed = try XCTUnwrap(parts?.url)
        XCTAssertNotNil(HTZImageCache.cachedImage(for: signed), "signed OSS URLs must reuse the same cover bytes")
    }

    func testResetDropsMemoryAndDisk() async throws {
        let url = try writeSamplePNG()
        let loaded = await HTZImageCache.image(for: url)
        XCTAssertNotNil(loaded)
        HTZImageCache.resetForTesting()
        XCTAssertNil(HTZImageCache.cachedImage(for: url))
    }

    private func writeSamplePNG() throws -> URL {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4))
        let image = renderer.image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        let data = try XCTUnwrap(image.pngData())
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("htz-cover-\(UUID().uuidString).png")
        try data.write(to: url)
        return url
    }
}
