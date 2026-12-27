import Security
import XCTest
@testable import NetworkKit

final class PlaybackCredentialTests: XCTestCase {
    private let credential = PlaybackCredential()

    private var lockedToken: String? {
        credential.token { (nil, errSecInteractionNotAllowed) }
    }

    func testLockedReadOnlyUsesActiveQueueCredential() {
        XCTAssertEqual(credential.token { ("a", errSecSuccess) }, "a")
        XCTAssertNil(lockedToken)
        credential.setActive(true) { ("a", errSecSuccess) }
        XCTAssertEqual(lockedToken, "a")
        XCTAssertEqual(lockedToken, "a")
        credential.setActive(false) { XCTFail(); return (nil, errSecItemNotFound) }
        XCTAssertNil(lockedToken)
    }

    func testMissingOrFailedReadDiscardsCredential() {
        for status in [errSecItemNotFound, errSecAuthFailed, errSecNotAvailable] {
            credential.setActive(true) { ("a", errSecSuccess) }
            XCTAssertNil(credential.token { (nil, status) })
            XCTAssertNil(lockedToken)
        }
    }

    func testAccountChangeAndRejectionCannotReusePriorCredential() {
        credential.setActive(true) { ("a", errSecSuccess) }
        credential.replaceToken {}
        XCTAssertNil(lockedToken)
        XCTAssertEqual(credential.token { ("b", errSecSuccess) }, "b")
        credential.reject("a")
        XCTAssertEqual(lockedToken, "b")
        credential.reject("b")
        XCTAssertNil(lockedToken)
    }
}
