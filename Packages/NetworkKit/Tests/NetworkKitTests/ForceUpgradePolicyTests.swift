import XCTest
@testable import NetworkKit

final class ForceUpgradePolicyTests: XCTestCase {
    func testPaddedSegmentsAreEqual() {
        XCTAssertEqual(ForceUpgradePolicy.compareVersion("2.1.03", "2.1.3"), .orderedSame)
        XCTAssertEqual(ForceUpgradePolicy.compareVersion("1.0", "1.0.0"), .orderedSame)
    }

    func testNumericOrderBeatsStringOrder() {
        XCTAssertEqual(ForceUpgradePolicy.compareVersion("2.1.9", "2.1.10"), .orderedAscending)
        XCTAssertEqual(ForceUpgradePolicy.compareVersion("1.0.1", "1.0.0"), .orderedDescending)
    }

    func testInvalidVersionDoesNotCompare() {
        XCTAssertNil(ForceUpgradePolicy.compareVersion("beta", "1.0.0"))
        XCTAssertNil(ForceUpgradePolicy.compareVersion("", "1.0.0"))
    }

    func testDisabledOrEmptyFloorDoesNotForce() {
        XCTAssertFalse(ForceUpgradePolicy.requiresForce(
            enabled: false, currentVersion: "1.0.0", currentBuild: "1",
            minVersion: "9.0.0", minBuild: "99"
        ))
        XCTAssertFalse(ForceUpgradePolicy.requiresForce(
            enabled: true, currentVersion: "1.0.0", currentBuild: "1",
            minVersion: "", minBuild: ""
        ))
    }

    func testOlderMarketingVersionIsForced() {
        XCTAssertTrue(ForceUpgradePolicy.requiresForce(
            enabled: true, currentVersion: "1.0.0", currentBuild: "1",
            minVersion: "1.0.1", minBuild: ""
        ))
        XCTAssertFalse(ForceUpgradePolicy.requiresForce(
            enabled: true, currentVersion: "1.0.1", currentBuild: "1",
            minVersion: "1.0.1", minBuild: ""
        ))
    }

    func testOlderBuildIsForcedWhenVersionMatches() {
        XCTAssertTrue(ForceUpgradePolicy.requiresForce(
            enabled: true, currentVersion: "2.1.03", currentBuild: "4",
            minVersion: "", minBuild: "5"
        ))
        XCTAssertFalse(ForceUpgradePolicy.requiresForce(
            enabled: true, currentVersion: "2.1.03", currentBuild: "5",
            minVersion: "", minBuild: "5"
        ))
    }
}
