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
        XCTAssertEqual(storage["htz_font_scale"], HTZFontScale.resolve(UserDefaults.standard.string(forKey: "htz_font_scale")).rawValue)
        XCTAssertTrue(CheckInPage.storage(unionid: "", profile: profile).isEmpty)

        let script = try XCTUnwrap(HTZWebView.storageScript(["unionid": "u1", "htz_nickname": "张'三"]))
        XCTAssertTrue(script.contains(#"localStorage.setItem("unionid", JSON.stringify("u1"));"#))
        XCTAssertTrue(script.contains(#"JSON.stringify("张'三")"#))
    }

    func testLoadPrefersFullCheckInListOverMonthly() async {
        var library = LibraryClient()
        library.checkInStartMonth = { _ in "2020-01" }
        library.checkInDates = { _, _ in
            XCTFail("monthly fallback should not run")
            return []
        }
        library.checkInAllRecords = { _ in nil }
        library.checkInAllDates = { _ in ["2026-01-01", "2025-06-15", "2024-12-01"] }
        let summary = await CheckInStats.load(unionid: "u1", library: library)
        XCTAssertEqual(summary.totalDays, 3)
    }

    // MARK: 长养 / 精进累乘

    private func shanghai() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    func testGrowthTiersAndEmptyStateCountsAsGrowth() {
        XCTAssertEqual(CheckInGrowth.tier(state: "2"), .advance)
        XCTAssertEqual(CheckInGrowth.tier(state: "1"), .growth)
        XCTAssertEqual(CheckInGrowth.tier(state: "0"), .low)
        XCTAssertEqual(CheckInGrowth.tier(state: ""), .growth)
        XCTAssertEqual(CheckInGrowth.tier(state: nil), .growth)
    }

    func testMonthAndYearGrowthMultiplyOnlyCheckedInDays() {
        let calendar = shanghai()
        let now = date("2026-12-11", calendar: calendar)
        let dates: Set<String> = ["2026-12-01", "2026-12-02", "2026-12-03", "2026-12-04", "2026-11-30", "2025-12-31", "2026-12-20"]
        let states = ["2026-12-01": "1", "2026-12-02": "2", "2026-12-03": "0", "2026-12-04": "", "2026-11-30": "1", "2025-12-31": "2", "2026-12-20": "2"]
        let month = CheckInGrowth.period(dates: dates, states: states, now: now, year: false, calendar: calendar)
        XCTAssertEqual(month.checked, 4)
        XCTAssertEqual(month.growthDays, 3)
        XCTAssertEqual(month.advanceDays, 1)
        XCTAssertEqual(month.lowDays, 1)
        XCTAssertEqual(month.factor, 1.01 * 1.02 * 0.99 * 1.01, accuracy: 1e-12)
        let year = CheckInGrowth.period(dates: dates, states: states, now: now, year: true, calendar: calendar)
        XCTAssertEqual(year.checked, 5, "去年和未来的日子不算")
        XCTAssertEqual(year.factor, 1.01 * 1.02 * 0.99 * 1.01 * 1.01, accuracy: 1e-12)
        XCTAssertEqual(CheckInGrowth.period(dates: [], states: [:], now: now, year: true, calendar: calendar), CheckInGrowth.Period())
    }

    func testFullYearOfGrowthIsAbout37AndAdvanceAbout1377() {
        XCTAssertEqual(pow(CheckInGrowth.growthFactor, 365), 37.78, accuracy: 0.01)
        XCTAssertEqual(pow(CheckInGrowth.advanceFactor, 365), 1377.4, accuracy: 0.1)
    }

    func testGrowthTextsStayPositive() {
        XCTAssertEqual(CheckInGrowth.factorText(1.3478), "1.35")
        XCTAssertEqual(CheckInGrowth.factorText(37.78), "37.8")
        XCTAssertEqual(CheckInGrowth.factorText(1377.4), "1,377")
        let calendar = shanghai()
        let now = date("2026-12-11", calendar: calendar)
        let low = CheckInGrowth.period(dates: ["2026-12-01", "2026-12-02"], states: ["2026-12-01": "0", "2026-12-02": "0"], now: now, year: false, calendar: calendar)
        let lines = [
            CheckInGrowth.line(CheckInGrowth.Period(), label: "本月"),
            CheckInGrowth.line(low, label: "本月"),
            CheckInGrowth.line(CheckInGrowth.period(dates: ["2026-12-01", "2026-12-02"], states: ["2026-12-02": "2"], now: now, year: false, calendar: calendar), label: "本月")
        ]
        XCTAssertEqual(lines[2], "本月长养 2 天，其中精进 1 天，累乘 ×1.03")
        XCTAssertFalse(lines[1].contains("0.9"), "低于 1 不报数字的跌幅")
        for line in lines {
            for word in ["还差", "断了", "中断", "失败", "倒数", "漏"] { XCTAssertFalse(line.contains(word)) }
        }
    }

    func testLoadUsesRecordStatesWhenAvailable() async {
        var library = LibraryClient()
        library.checkInAllRecords = { _ in
            [CheckInRecord(date: "2026-12-01", state: "2"), CheckInRecord(date: "2026-12-02", state: "0"), CheckInRecord(date: "bad", state: "1")]
        }
        library.checkInAllDates = { _ in
            XCTFail("records succeeded, dates-only fallback should not run")
            return []
        }
        let summary = await CheckInStats.load(unionid: "u1", library: library)
        XCTAssertEqual(summary.totalDays, 2)
    }

    func testTurningOnCheckInLoadsItOnce() async {
        let store = TestStore(initialState: QuickNotesFeature.State()) {
            QuickNotesFeature()
        } withDependencies: {
            $0.library.checkInStartMonth = { _ in nil }
            $0.library.checkInDates = { _, _ in [] }
            $0.library.checkInAllRecords = { _ in nil }
            $0.library.checkInAllDates = { _ in [] }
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
        await store.receive(\.waitStatsLoaded)
        await store.receive(\.observationStatsLoaded)
        XCTAssertFalse(store.state.showsCheckIn)
    }
}
