import ComposableArchitecture
import NetworkKit
import XCTest
@testable import DesignSystem
@testable import QuickNotes

@MainActor
final class CheckInTests: XCTestCase {
    private func date(_ text: String, calendar: Calendar) -> Date {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: text)!
    }

    func testStreakSkipsTodayWhenNotChecked() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = date("2026-10-16", calendar: calendar)
        let stats = CheckInStats.summary(
            dates: ["2026-10-15", "2026-10-14", "2026-10-01"],
            now: now,
            calendar: calendar
        )
        XCTAssertEqual(stats.continuousDays, 2)
        XCTAssertEqual(stats.monthDays, 3)
        XCTAssertEqual(stats.totalDays, 3)
        XCTAssertFalse(stats.checkedInToday)
        XCTAssertEqual(stats.recent.map(\.label), ["六", "日", "一", "二", "三", "四", "五"])
        XCTAssertEqual(stats.recent.last?.checked, false)
        XCTAssertEqual(stats.recent.dropLast().last?.checked, true)
    }

    func testStreakCountsTodayWhenChecked() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = date("2026-10-16", calendar: calendar)
        let stats = CheckInStats.summary(dates: ["2026-10-16", "2026-10-15"], now: now, calendar: calendar)
        XCTAssertEqual(stats.continuousDays, 2)
        XCTAssertTrue(stats.checkedInToday)
    }

    func testServerDatesAreNormalised() {
        XCTAssertEqual(CheckInStats.normalize("2026-1-5"), "2026-01-05")
        XCTAssertEqual(CheckInStats.normalize("2026-10-16 08:00:00"), "2026-10-16")
        XCTAssertNil(CheckInStats.normalize("nonsense"))
        XCTAssertNil(CheckInStats.normalize(nil))
    }

    func testCheckInStorageMatchesAndroidAndIsJSONEncoded() throws {
        let profile = UserProfile(nickname: "张'三", avatar: "https://a/b.png", sex: 2, province: "上海", city: "浦东")
        let storage = CheckInPage.storage(unionid: "u1", profile: profile)
        XCTAssertEqual(storage["unionid"], "u1")
        XCTAssertEqual(storage["htz_gender"], "2")
        XCTAssertTrue(CheckInPage.storage(unionid: "", profile: profile).isEmpty)

        let script = try XCTUnwrap(HTZWebView.storageScript(["unionid": "u1", "htz_nickname": "张'三"]))
        XCTAssertTrue(script.contains(#"localStorage.setItem("unionid", JSON.stringify("u1"));"#))
        XCTAssertTrue(script.contains(#"JSON.stringify("张'三")"#))
    }

    func testTurningOnCheckInLoadsItOnce() async {
        let store = TestStore(initialState: QuickNotesFeature.State()) {
            QuickNotesFeature()
        } withDependencies: {
            $0.library.checkInStartMonth = { _ in nil }
            $0.library.checkInDates = { _, _ in [] }
        }
        store.exhaustivity = .off
        await store.send(.flagsChanged(notes: true, checkIn: true))
        await store.receive(\.checkInLoaded)
        XCTAssertTrue(store.state.showsCheckIn)

        // Already on: changing something else must not hit the server again.
        await store.send(.flagsChanged(notes: false, checkIn: true))
        XCTAssertFalse(store.state.showsNotes)
        XCTAssertTrue(store.state.showsCheckIn)
    }

    func testCheckInStaysOffUntilSwitchedOn() async {
        let store = TestStore(initialState: QuickNotesFeature.State()) {
            QuickNotesFeature()
        } withDependencies: {
            $0.date.now = Date(timeIntervalSince1970: 1_800_000_000)
        }
        store.exhaustivity = .off
        await store.send(.onAppear)
        await store.receive(\.deedStatsLoaded)
        await store.receive(\.waitStatsLoaded)
        await store.receive(\.observationStatsLoaded)
        XCTAssertFalse(store.state.showsCheckIn)
    }
}
