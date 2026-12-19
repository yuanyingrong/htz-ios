import XCTest
@testable import PlayerFeature

final class LyricPlaybackWindowTests: XCTestCase {
    func testParsesIntroAndOutroFromEmptyTrailingTimestamp() {
        let lrc = """
        [ti:测试]
        [00:12.50]第一句正文
        [01:00.00]最后一句
        [01:08.20]
        """
        let window = LyricPlaybackWindow.parseLrc(lrc)
        XCTAssertTrue(window.hasBody)
        XCTAssertEqual(window.bodyStartMs, 12_500)
        XCTAssertTrue(window.hasOutroEnd)
        XCTAssertEqual(window.outroStartMs, 68_200)

        XCTAssertEqual(window.resolve(positionSeconds: 3, durationSeconds: 120, enabled: true), .seek(12.5))
        XCTAssertEqual(window.resolve(positionSeconds: 20, durationSeconds: 120, enabled: true), .none)
        XCTAssertEqual(window.resolve(positionSeconds: 68.2, durationSeconds: 120, enabled: true), .next)
        XCTAssertEqual(window.resolve(positionSeconds: 3, durationSeconds: 120, enabled: false), .none)
    }

    func testNoOutroEndWhenLastLineHasNoTrailingTimestamp() {
        let lrc = """
        [00:10.00]第一句
        [00:50.00]最后一句
        """
        let window = LyricPlaybackWindow.parseLrc(lrc)
        XCTAssertTrue(window.hasBody)
        XCTAssertEqual(window.bodyStartMs, 10_000)
        XCTAssertFalse(window.hasOutroEnd)
        XCTAssertEqual(window.resolve(positionSeconds: 55, durationSeconds: 120, enabled: true), .none)
    }

    func testIgnoresPurePunctuationLinesAndRespectsOffset() {
        let lrc = """
        [offset:2000]
        [00:05.00]。
        [00:15.00]正式开始
        [00:40.00]结束句
        [00:45.00]，
        """
        let window = LyricPlaybackWindow.parseLrc(lrc)
        XCTAssertEqual(window.bodyStartMs, 13_000)
        XCTAssertTrue(window.hasOutroEnd)
        XCTAssertEqual(window.outroStartMs, 43_000)
    }

    func testOutroAtOrPastDurationDefersToNormalCompletion() {
        let window = LyricPlaybackWindow(hasBody: true, bodyStartMs: 5_000, hasOutroEnd: true, outroStartMs: 60_000)
        XCTAssertEqual(window.resolve(positionSeconds: 60, durationSeconds: 60, enabled: true), .none)
        XCTAssertEqual(window.resolve(positionSeconds: 60, durationSeconds: 65, enabled: true), .next)
    }
}
