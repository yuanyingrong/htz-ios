import XCTest
@testable import NetworkKit

/// Listen-history positions: Android writes milliseconds, old iOS builds wrote seconds.
final class HistoryPositionTests: XCTestCase {
    func testLegacySecondsStaySeconds() {
        XCTAssertEqual(MediaTime.positionSeconds(45), 45)
        XCTAssertEqual(MediaTime.positionSeconds(1_800), 1_800)
        XCTAssertEqual(MediaTime.positionSeconds(21_600), 21_600)
    }

    func testMillisecondsAreDividedWhenAboveSixHours() {
        XCTAssertEqual(MediaTime.positionSeconds(45_000), 45)
        XCTAssertEqual(MediaTime.positionSeconds(120_000), 120)
        XCTAssertEqual(MediaTime.positionSeconds(1_800_000), 1_800)
        XCTAssertEqual(MediaTime.positionSeconds(21_601), 21)
    }

    func testHistoryItemUsesPositionRule() {
        let fromAndroid = ListenHistoryItem(id: "a", sutraItemId: "a", sutraId: "s", title: "", sutraName: "", cover: "", lastPosition: 45_000)
        let fromOldIOS = ListenHistoryItem(id: "b", sutraItemId: "b", sutraId: "s", title: "", sutraName: "", cover: "", lastPosition: 45)
        XCTAssertEqual(fromAndroid.lastPositionSeconds, 45)
        XCTAssertEqual(fromOldIOS.lastPositionSeconds, 45)
    }
}
