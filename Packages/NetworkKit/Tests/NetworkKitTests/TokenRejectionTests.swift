import XCTest
import Moya
@testable import NetworkKit

final class TokenRejectionTests: XCTestCase {
    private func response(
        url: URL,
        status: Int = 401,
        tokenHeader: String? = "tok",
        body: String = #"{"code":20100,"data":"token invalid"}"#
    ) -> Response {
        var request = URLRequest(url: url)
        if let tokenHeader {
            request.setValue(tokenHeader, forHTTPHeaderField: "token")
        }
        return Response(
            statusCode: status,
            data: Data(body.utf8),
            request: request,
            response: nil
        )
    }

    func testMainAPI401TokenInvalidIsRecognized() {
        let url = APIHost.main.appendingPathComponent("get/sutras")
        // Don't assert Keychain side effects here — package test host often can't write Keychain.
        // Recognition itself must be true so NetworkManager can throw `.unauthorized`.
        XCTAssertTrue(
            NetworkManager<HTZAPI>.consumeMainAPITokenRejection(response(url: url))
        )
    }

    func testLoginPath401IsIgnored() {
        let url = APIHost.main.appendingPathComponent("post/login/apple")
        XCTAssertFalse(
            NetworkManager<HTZAPI>.consumeMainAPITokenRejection(response(url: url))
        )
    }

    func testPersonalAPI401IsIgnored() {
        let url = APIHost.personal.appendingPathComponent("userinfo/get")
        XCTAssertFalse(
            NetworkManager<HTZAPI>.consumeMainAPITokenRejection(response(url: url))
        )
    }

    func testCheckInAPI401IsIgnored() {
        let url = URL(string: "https://htzclass.com/ten-years/getById")!
        XCTAssertFalse(
            NetworkManager<HTZAPI>.consumeMainAPITokenRejection(response(url: url))
        )
    }

    func testMissingTokenHeaderIsIgnored() {
        let url = APIHost.main.appendingPathComponent("get/sutras")
        XCTAssertFalse(
            NetworkManager<HTZAPI>.consumeMainAPITokenRejection(
                response(url: url, tokenHeader: nil)
            )
        )
    }

    func testNon401IsIgnored() {
        let url = APIHost.main.appendingPathComponent("get/sutras")
        XCTAssertFalse(
            NetworkManager<HTZAPI>.consumeMainAPITokenRejection(
                response(url: url, status: 500)
            )
        )
    }
}
