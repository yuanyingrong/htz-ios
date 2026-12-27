import ComposableArchitecture
import AcademyNetwork
import NetworkKit
import WebKit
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

    private func checkInWebView(_ setup: String) async throws -> WKWebView {
        let view = WKWebView()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).html")
        try "<html></html>".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        view.loadFileURL(file, allowingReadAccessTo: file)
        for _ in 0..<200 where view.isLoading {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(view.isLoading)
        _ = try await view.evaluateJavaScript("""
        history.replaceState({}, '', '#/myHome');
        window.__htzHandleBack = async () => false;
        \(setup)
        void 0;
        """)
        return view
    }

    func testBackHonorsH5BeforeNativeDismiss() async throws {
        let view = try await checkInWebView("""
        history.replaceState({}, '', '#/group');
        window.__htzHandleBack = async () => {
            history.replaceState({}, '', '#/myHome');
            return true;
        };
        """)
        let bridge = HTZWebBackBridge()
        bridge.webView = view
        let handled = await bridge.handleBack()
        XCTAssertTrue(handled)
        XCTAssertEqual(view.url?.fragment, "/myHome")
    }

    func testBackOnMyHomeReturnsToAppWhenScriptStalls() async throws {
        let view = try await checkInWebView("""
        window.__htzHandleBack = () => new Promise(resolve => setTimeout(() => resolve(true), 3000));
        """)
        let bridge = HTZWebBackBridge()
        bridge.webView = view
        let start = ContinuousClock.now
        let handled = await bridge.handleBack()
        XCTAssertEqual(view.url?.fragment, "/myHome")
        XCTAssertFalse(handled)
        XCTAssertLessThan(start.duration(to: .now), .seconds(2))
    }

    func testBackOnMyHomeAfterTabSwitchReturnsToApp() async throws {
        let view = try await checkInWebView("""
        history.replaceState({}, '', '#/statistics');
        history.replaceState({}, '', '#/myHome');
        """)
        let bridge = HTZWebBackBridge()
        bridge.webView = view
        let handled = await bridge.handleBack()
        XCTAssertFalse(handled)
    }

    func testBackOnMyHomeIgnoresDuplicateHistory() async throws {
        // 「我的」里点统计卡片走 push，再点底栏「我的」走 replace。
        let view = try await checkInWebView("""
        for (let i = 0; i < 3; i++) {
            history.pushState({}, '', '#/statistics');
            history.replaceState({}, '', '#/myHome');
        }
        """)
        let bridge = HTZWebBackBridge()
        bridge.webView = view
        XCTAssertEqual(view.backForwardList.backList.map { $0.url.fragment }, Array(repeating: "/myHome", count: 3))
        let handled = await bridge.handleBack()
        XCTAssertFalse(handled)
    }

    func testBackOnMyHomePreservesDistinctHistory() async throws {
        let view = try await checkInWebView("""
        history.replaceState({}, '', '#/tenyearsHome');
        history.pushState({}, '', '#/myHome');
        history.pushState({}, '', '#/statistics');
        history.replaceState({}, '', '#/myHome');
        """)
        let bridge = HTZWebBackBridge()
        bridge.webView = view
        let handled = await bridge.handleBack()
        XCTAssertTrue(handled)
        for _ in 0..<100 where view.url?.fragment != "/tenyearsHome" {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(view.url?.fragment, "/tenyearsHome")
    }

    func testLoadPrefersFullCheckInListOverMonthly() async {
        var academy = AcademyLibraryClient()
        academy.checkInStartMonth = { _ in "2020-01" }
        academy.checkInDates = { _, _ in
            XCTFail("monthly fallback should not run")
            return []
        }
        academy.checkInAllRecords = { _ in nil }
        academy.checkInAllDates = { _ in ["2026-01-01", "2025-06-15", "2024-12-01"] }
        let summary = await CheckInStats.load(unionid: "u1", academy: academy)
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
        XCTAssertEqual(month.factor, 1.01 * 1.02 * 1.01, accuracy: 1e-12)
        let year = CheckInGrowth.period(dates: dates, states: states, now: now, year: true, calendar: calendar)
        XCTAssertEqual(year.checked, 5, "去年和未来的日子不算")
        XCTAssertEqual(year.factor, 1.01 * 1.02 * 1.01 * 1.01, accuracy: 1e-12)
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
        var academy = AcademyLibraryClient()
        academy.checkInAllRecords = { _ in
            [CheckInRecord(date: "2026-12-01", state: "2"), CheckInRecord(date: "2026-12-02", state: "0"), CheckInRecord(date: "bad", state: "1")]
        }
        academy.checkInAllDates = { _ in
            XCTFail("records succeeded, dates-only fallback should not run")
            return []
        }
        let summary = await CheckInStats.load(unionid: "u1", academy: academy)
        XCTAssertEqual(summary.totalDays, 2)
    }

    func testTurningOnCheckInLoadsItOnce() async {
        let store = TestStore(initialState: QuickNotesFeature.State()) {
            QuickNotesFeature()
        } withDependencies: {
            $0.academy.checkInStartMonth = { _ in nil }
            $0.academy.checkInDates = { _, _ in [] }
            $0.academy.checkInAllRecords = { _ in nil }
            $0.academy.checkInAllDates = { _ in [] }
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

    // MARK: 累乘等级（用例与 H5 `checkinStats.test.js` 一致）

    private struct Records {
        var dates = Set<String>()
        var states: [String: String] = [:]
    }

    /// 某一年从 1 月 1 日起连续排：advance 天精进、growth 天长养、low 天低于 50 分。
    private func yearRecords(_ year: Int, _ advance: Int, _ growth: Int, low: Int = 0, into records: Records = Records()) -> Records {
        var records = records
        let calendar = shanghai()
        let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1))!
        var offset = 0
        func put(_ count: Int, _ state: String) {
            for _ in 0..<count {
                let day = calendar.date(byAdding: .day, value: offset, to: start)!
                let formatter = DateFormatter()
                formatter.calendar = calendar
                formatter.timeZone = calendar.timeZone
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "yyyy-MM-dd"
                let key = formatter.string(from: day)
                records.dates.insert(key)
                records.states[key] = state
                offset += 1
            }
        }
        put(advance, "2")
        put(growth, "1")
        put(low, "0")
        return records
    }

    private func topYears(_ from: Int, _ to: Int, into records: Records = Records()) -> Records {
        var records = records
        for year in from...to { records = yearRecords(year, 365, 0, into: records) }
        return records
    }

    private func level(_ records: Records, now: String = "2026-12-11") -> CheckInLevel.Info {
        let calendar = shanghai()
        return CheckInLevel.info(dates: records.dates, states: records.states, now: date(now, calendar: calendar), calendar: calendar)
    }

    func testLevelConstants() {
        XCTAssertEqual(CheckInLevel.thresholds, [2, 10, 100, 1000])
        XCTAssertEqual(CheckInLevel.topYears, [3, 10])
        XCTAssertEqual(CheckInLevel.names.count, 6)
        XCTAssertEqual(CheckInLevel.name(for: 0), "")
        XCTAssertEqual(CheckInLevel.name(for: 1), CheckInLevel.names[0])
        XCTAssertEqual(CheckInLevel.name(for: 6), CheckInLevel.names[5])
    }

    func testNoLevelBelowTwoTimes() {
        XCTAssertEqual(level(Records()).level, 0)
        XCTAssertEqual(level(yearRecords(2026, 0, 69)).level, 0)
        XCTAssertEqual(CheckInLevel.line(level(Records())), "")
    }

    func testLevelOneAndTwoDayThresholds() {
        XCTAssertEqual(level(yearRecords(2026, 0, 70)).level, 1)
        XCTAssertEqual(level(yearRecords(2026, 35, 0)).level, 0)
        XCTAssertEqual(level(yearRecords(2026, 36, 0)).level, 1)
        XCTAssertEqual(level(yearRecords(2026, 0, 231)).level, 1)
        XCTAssertEqual(level(yearRecords(2026, 0, 232)).level, 2)
        XCTAssertEqual(level(yearRecords(2026, 116, 0)).level, 1)
        XCTAssertEqual(level(yearRecords(2026, 117, 0)).level, 2)
    }

    func testLevelThreeAndFourNeedAdvanceDays() {
        XCTAssertEqual(level(yearRecords(2025, 0, 365)).level, 2, "全年长养只到 2 级")
        XCTAssertEqual(level(yearRecords(2025, 98, 267)).level, 2)
        XCTAssertEqual(level(yearRecords(2025, 99, 266)).level, 3)
        XCTAssertEqual(level(yearRecords(2025, 331, 34)).level, 3)
        XCTAssertEqual(level(yearRecords(2025, 333, 32)).level, 4)
        XCTAssertEqual(level(yearRecords(2025, 365, 0)).level, 4)
        XCTAssertEqual(level(yearRecords(2025, 364, 0)).level, 4, "漏一天不乘")
        XCTAssertEqual(level(yearRecords(2025, 350, 0, low: 15)).level, 4, "低分的日子不乘也不扣")
    }

    func testLevelFiveAndSixNeedConsecutiveYears() {
        XCTAssertEqual(level(topYears(2023, 2025)).level, 5)
        XCTAssertEqual(level(topYears(2023, 2025)).runYears, 3)
        XCTAssertEqual(level(topYears(2017, 2025)).level, 5, "9 年")
        XCTAssertEqual(level(topYears(2016, 2025)).level, 6, "10 年")
        XCTAssertEqual(level(topYears(2016, 2025)).runYears, 10)
    }

    func testGapYearBreaksTheRun() {
        let records = topYears(2025, 2025, into: topYears(2022, 2023))
        let info = level(records)
        XCTAssertEqual(info.level, 4)
        XCTAssertEqual(info.runYears, 2)
        let gap = topYears(2020, 2025, into: topYears(2010, 2018))
        XCTAssertEqual(level(gap).level, 5, "最长一段 9 年 / 6 年，都不到 10")
    }

    func testLevelNeverDropsWhenYearRollsOver() {
        let records = yearRecords(2026, 365, 0)
        XCTAssertEqual(level(records, now: "2026-12-31").level, 4)
        let january = level(records, now: "2027-01-05")
        XCTAssertEqual(january.level, 4)
        XCTAssertEqual(january.thisYearLevel, 0)
        XCTAssertEqual(january.thisYearFactor, 1)
    }

    func testYearGrowthByYearIgnoresFutureDays() {
        let calendar = shanghai()
        let states = ["2026-12-01": "2", "2026-12-02": "1", "2026-12-03": "0", "2026-12-20": "2", "2025-06-01": ""]
        let years = CheckInLevel.yearGrowthByYear(
            dates: Set(states.keys), states: states, now: date("2026-12-11", calendar: calendar), calendar: calendar
        )
        XCTAssertEqual(years[2026]?.checked, 3)
        XCTAssertEqual(years[2026]?.advanceDays, 1)
        XCTAssertEqual(years[2026]?.growthDays, 1)
        XCTAssertEqual(years[2026]?.lowDays, 1)
        XCTAssertEqual(years[2026]?.factor ?? 0, 1.02 * 1.01, accuracy: 1e-12)
        XCTAssertEqual(years[2025]?.growthDays, 1)
    }

    func testLevelRulesAndLineStayPositive() {
        let rules = CheckInLevel.rules()
        XCTAssertEqual(rules.map(\.level), [1, 2, 3, 4, 5, 6])
        let line = CheckInLevel.line(level(yearRecords(2026, 0, 232)))
        XCTAssertEqual(line, "LV2")
        let texts = [line] + rules.map { $0.name + $0.rule }
        for text in texts {
            for word in ["还差", "断了", "中断", "失败", "倒数", "漏", "下降", "变少", "扣", "掉级"] {
                XCTAssertFalse(text.contains(word), "\(text) 含 \(word)")
            }
        }
    }

    func testSummaryCarriesLevel() {
        let records = yearRecords(2026, 0, 232)
        let calendar = shanghai()
        let summary = CheckInStats.summary(dates: records.dates, states: records.states, now: date("2026-12-11", calendar: calendar), calendar: calendar)
        XCTAssertEqual(summary.level.level, 2)
    }
}
