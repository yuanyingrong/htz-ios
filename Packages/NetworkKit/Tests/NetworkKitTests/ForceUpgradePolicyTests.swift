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

    func testEditionComesFromBuildMarkerWithSharedBundle() {
        let bundle = HTZEdition.internalBundleID
        XCTAssertTrue(HTZEdition.detectStore(edition: "store", bundleID: bundle))
        XCTAssertFalse(HTZEdition.detectStore(edition: "internal", bundleID: bundle))
        XCTAssertTrue(HTZEdition.detectStore(edition: nil, bundleID: HTZEdition.storeBundleID))
        XCTAssertFalse(HTZEdition.detectStore(edition: nil, bundleID: bundle))
    }

    func testUpgradeRulesOnlyApplyToMatchingEdition() async {
        XCTAssertTrue(ForceUpgradeAPI.matchesEdition(channel: "store", isStore: true))
        XCTAssertFalse(ForceUpgradeAPI.matchesEdition(channel: "testflight", isStore: true))
        XCTAssertTrue(ForceUpgradeAPI.matchesEdition(channel: "testflight", isStore: false))
        XCTAssertFalse(ForceUpgradeAPI.matchesEdition(channel: "store", isStore: false))
        let preferred = URL(string: "https://apps.apple.com/cn/app/id1")!
        let store = await ForceUpgradeAPI.resolveUpdateURL(
            preferred: preferred, bundleID: HTZEdition.internalBundleID, channel: "store", isStore: true
        )
        XCTAssertEqual(store, preferred)
        let internalURL = await ForceUpgradeAPI.resolveUpdateURL(
            preferred: nil, bundleID: HTZEdition.internalBundleID, channel: "testflight", isStore: false
        )
        XCTAssertEqual(internalURL?.absoluteString, "itms-beta://")
    }
}
