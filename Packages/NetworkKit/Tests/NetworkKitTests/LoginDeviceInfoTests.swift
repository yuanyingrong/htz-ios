import XCTest
@testable import NetworkKit

final class LoginDeviceInfoTests: XCTestCase {
    func testFieldsIncludeRequiredSessionKeys() {
        let fields = LoginDeviceInfo.fields
        XCTAssertFalse(fields["device_id", default: ""].isEmpty)
        XCTAssertEqual(fields["platform"], "ios")
        XCTAssertFalse(fields["device_name", default: ""].isEmpty)
        XCTAssertFalse(fields["app_version", default: ""].isEmpty)
        XCTAssertLessThanOrEqual(fields["device_id", default: ""].count, 64)
        XCTAssertLessThanOrEqual(fields["device_name", default: ""].count, 64)
    }

    func testDeviceIDIsStableAcrossReads() {
        let first = LoginDeviceInfo.deviceID
        let second = LoginDeviceInfo.deviceID
        XCTAssertEqual(first, second)
    }

    func testMergePreservesExistingKeysAndAddsDeviceFields() {
        let merged = LoginDeviceInfo.merge(into: ["code": "abc", "platform": "should-be-overwritten"])
        XCTAssertEqual(merged["code"] as? String, "abc")
        XCTAssertEqual(merged["platform"] as? String, "ios")
        XCTAssertEqual(merged["device_id"] as? String, LoginDeviceInfo.deviceID)
        XCTAssertNotNil(merged["device_name"] as? String)
        XCTAssertNotNil(merged["app_version"] as? String)
    }
}
