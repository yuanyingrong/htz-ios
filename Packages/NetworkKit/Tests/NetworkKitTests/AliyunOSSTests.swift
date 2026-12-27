import XCTest
@testable import NetworkKit

final class AliyunOSSTests: XCTestCase {
    func testPutObjectRequestBuildsSignedOSSHeaders() throws {
        let body = Data([0xFF, 0xD8, 0xFF])
        let date = "Sun, 20 Dec 2026 09:35:00 GMT"
        let request = try AliyunOSS.putObjectRequest(
            objectKey: "headimages/u123.jpg",
            contentType: "image/jpeg",
            date: date,
            accessKey: "ak_test",
            secret: "sk_test",
            body: body
        )

        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url?.absoluteString, "https://htz-storage.oss-cn-shanghai.aliyuncs.com/headimages/u123.jpg")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "image/jpeg")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Date"), date)
        XCTAssertEqual(request.httpBody, body)

        let expectedSig = AliyunOSS.sign(
            method: "PUT",
            contentType: "image/jpeg",
            date: date,
            canonicalizedResource: "/htz-storage/headimages/u123.jpg",
            secret: "sk_test"
        )
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "OSS ak_test:\(expectedSig)")
    }
}
