import XCTest
@testable import QuickNotesCore

/// 十年持志同步：App 和小组件共用的那一份（映射 + 网络）。
final class CheckInSyncTests: XCTestCase {
    private let calendar = NoteCalendar.calendar

    private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    override func setUp() {
        super.setUp()
        MockCheckInServer.reset()
    }

    func testCorruptHistoryIsNotOverwritten() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = RecordStore<WaitEntry>(name: "wait", directory: dir, account: { "sample" })
        store.add(WaitEntry(id: UUID(), occurredAt: date(20), stage: .wide))
        let file = dir.appendingPathComponent("sample/wait.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var rows = try XCTUnwrap(json["records"] as? [[String: Any]])
        rows.append(["stage": "invalid"])
        json["records"] = rows
        let damaged = try JSONSerialization.data(withJSONObject: json)
        try damaged.write(to: file)
        store.add(WaitEntry(id: UUID(), occurredAt: date(21), stage: .wide))
        XCTAssertEqual(try Data(contentsOf: file), damaged)
    }

    func testAccountSwitchDuringSyncNeverPosts() async throws {
        let prior = QuickNotesShared.account
        QuickNotesShared.setAccount("u")
        defer {
            QuickNotesShared.setAccount(prior)
            DeedCountsSource.install { _, _ in nil }
        }
        MockCheckInServer.routes = [
            "/getReportInfoByUserIdAndDate": #"{"templateId":"9","value1":"28"}"#,
            "/getReportTemplateById": #"["宽两秒_次"]"#
        ]
        DeedCountsSource.install { _, _ in
            QuickNotesShared.setAccount("other")
            return nil
        }
        do {
            _ = try await CheckInSync.sync(day: date(20), account: "u", remote: remote())
            XCTFail("不应继续旧账号同步")
        } catch CheckInSyncError.signedOut {}
        XCTAssertTrue(MockCheckInServer.posted.isEmpty)
    }

    func testInvalidReportNeverPosts() async throws {
        for body in ["<html>error</html>", #"{"error":"failed"}"#, "[]"] {
            MockCheckInServer.routes = ["/getReportInfoByUserIdAndDate": body]
            do {
                _ = try await CheckInSync.sync(day: PracticeDay(dayStart: date(20)), waitCount: 20,
                    stage: .wide, account: "u", remote: remote())
                XCTFail("不能覆盖无法识别的打卡")
            } catch CheckInSyncError.invalidReport {}
        }
        XCTAssertTrue(MockCheckInServer.posted.isEmpty)
    }

    func testUntouchedWaitPreservesWebWhileUndoClears() {
        let context = CheckInContext(templateId: "9", titles: ["宽两秒"],
            existing: ["value1":"28", "kuanLiangMiaoCount":"88", "kuanLiangMiao":"宽两秒"])
        let day = PracticeDay(dayStart: date(20))
        let before = CheckInPayload.build(userId: "u", day: day, waitCount: 0, stage: .chengRen,
                                          context: context)
        for (key, value) in context.existing { XCTAssertEqual(before[key], value) }
        let after = CheckInPayload.build(userId: "u", day: day, waitCount: 0, stage: .wide,
                                         clearWait: true, context: context)
        XCTAssertEqual(after["value1"], "0")
        XCTAssertEqual(after["kuanLiangMiaoCount"], "0")
    }

    func testHistoricalGoalControlsCarriedTotal() {
        let context = CheckInContext(templateId: "9", titles: ["宽两秒"], existing: [:], previousKuanTotal: 60)
        let fields = CheckInPayload.build(userId: "u", day: PracticeDay(dayStart: date(20)),
            waitCount: 20, stage: .chengRen, waitGoal: 20, context: context)
        XCTAssertEqual(fields["kuanLiangMiaoCount"], "80")
        XCTAssertEqual(fields["kuanLiangMiao"], "宽两秒")
    }

    // MARK: 映射

    func testDeedCountAndWaitTotalReachGoalAddsPreviousDay() {
        let day = PracticeDay(dayStart: date(20))
        let context = CheckInContext(
            templateId: "7",
            titles: ["静坐", "宽两秒", "善本"],
            existing: [:],
            previousKuanTotal: 100
        )
        let fields = CheckInPayload.build(
            userId: "u", day: day, waitCount: 25, stage: .wide, deeds: DeedDayCounts(total: 3), context: context, now: date(20, 9)
        )
        XCTAssertEqual(fields["value2"], "25")
        XCTAssertEqual(fields["value3"], "3", "善本条数")
        XCTAssertEqual(fields["kuanLiangMiaoCount"], "125", "到了目标：前一天总数 + 今天")
        XCTAssertEqual(fields["kuanLiangMiao"], "宽两秒")
        XCTAssertEqual(fields["templateId"], "7")
    }

    func testWaitTotalResetsBelowGoalAndKeepsOldValueWhenPreviousUnknown() {
        let day = PracticeDay(dayStart: date(20))
        let below = CheckInPayload.build(
            userId: "u", day: day, waitCount: 19, stage: .wide,
            context: CheckInContext(templateId: "1", titles: ["宽两秒"], existing: ["kuanLiangMiaoCount": "88"], previousKuanTotal: 100)
        )
        XCTAssertEqual(below["kuanLiangMiaoCount"], "0", "没到 20 次，总数归零，和 H5 一样")

        let unknown = CheckInPayload.build(
            userId: "u", day: day, waitCount: 30, stage: .chengRen,
            context: CheckInContext(templateId: "1", titles: ["宽两秒"], existing: ["kuanLiangMiaoCount": "88"], previousKuanTotal: nil)
        )
        XCTAssertEqual(unknown["kuanLiangMiaoCount"], "88", "前一天没取到：不乱写，沿用已有")
        XCTAssertEqual(unknown["kuanLiangMiao"], "成人成己")
    }

    func testOtherFieldsFromH5ArePreserved() {
        let fields = CheckInPayload.build(
            userId: "u", day: PracticeDay(dayStart: date(20)), waitCount: 1, stage: .wide,
            context: CheckInContext(
                templateId: "1", titles: ["宽两秒"],
                existing: ["share": "今天很安宁", "note": "备注", "state": "1", "sutraRead": "金刚经"]
            ),
            now: date(20, 9)
        )
        XCTAssertEqual(fields["share"], "今天很安宁")
        XCTAssertEqual(fields["note"], "备注")
        XCTAssertEqual(fields["state"], "1")
        XCTAssertEqual(fields["sutraRead"], "金刚经")
    }

    func testEmptyPracticeDayKeepsH5PracticeSlotsWhenOnlyWaitChanges() {
        let fields = CheckInPayload.build(
            userId: "u",
            day: PracticeDay(dayStart: date(20)),
            waitCount: 12,
            stage: .wide,
            context: CheckInContext(
                templateId: "1",
                titles: ["早睡", "早起", "静坐", "站桩", "宽两秒", "诵读经典", "经典学习", "七分饱", "运动", "善本"],
                existing: [
                    "value1": "1",
                    "value2": "1",
                    "value3": "45",
                    "value4": "20+10",
                    "value5": "3",
                    "value6": "30",
                    "value7": "15",
                    "value8": "789",
                    "value9": "40",
                    "value10": "2",
                ]
            ),
            now: date(20, 9)
        )
        XCTAssertEqual(fields["value1"], "1", "App 没填早睡：保留 H5")
        XCTAssertEqual(fields["value2"], "1", "App 没填早起：保留 H5")
        XCTAssertEqual(fields["value3"], "45", "App 没记静坐：保留 H5")
        XCTAssertEqual(fields["value4"], "20+10", "App 没记站桩：保留 H5")
        XCTAssertEqual(fields["value5"], "12", "宽两秒以 App 次数为准")
        XCTAssertEqual(fields["value6"], "30", "App 没记诵读：保留 H5")
        XCTAssertEqual(fields["value7"], "15", "App 没记学习：保留 H5")
        XCTAssertEqual(fields["value8"], "789", "App 没记七分饱：保留 H5")
        XCTAssertEqual(fields["value9"], "40", "App 没记运动：保留 H5")
        XCTAssertEqual(fields["value10"], "2", "善本取不到时保留")
    }

    func testClearedMinutesWriteZeroOnceTheUserTouchedThem() {
        var day = PracticeDay(dayStart: date(20))
        day.zhanFirstMinutes = 0
        day.touch(.zhan)
        day.moveMinutes = 0
        day.touch(.move)
        let fields = CheckInPayload.build(
            userId: "u",
            day: day,
            waitCount: 0,
            stage: .wide,
            context: CheckInContext(
                templateId: "1",
                titles: ["站桩", "运动", "静坐"],
                existing: ["value1": "30", "value2": "40", "value3": "45"]
            ),
            now: date(20, 9)
        )
        XCTAssertEqual(fields["value1"], "0", "站桩在 App 里清过，要写回 0")
        XCTAssertEqual(fields["value2"], "0", "运动在 App 里清过，要写回 0")
        XCTAssertEqual(fields["value3"], "45", "静坐没动过，仍保留 H5")
    }

    func testTemplateTitlesSkipBlankSlots() {
        let data = #"["站桩_分钟","陪伴家人_分钟","","","_","_分钟"]"#.data(using: .utf8)
        XCTAssertEqual(
            CheckInRemote.titles(from: data),
            ["站桩", "陪伴家人"],
            "空槽和只有单位的槽都不能占 valueN"
        )
    }

    // MARK: 心得体会 / 反省总结 / 精气神长养

    private func strongDay(_ day: Int) -> PracticeDay {
        var d = PracticeDay(dayStart: date(day))
        d.zuoFirstMinutes = 120
        d.zhanFirstMinutes = 60
        d.classicMinutes = 60
        d.moveMinutes = 30
        return d
    }

    private func build(_ day: PracticeDay, wait: Int = 0, share: String? = nil, existing: [String: String] = [:], now: Date) -> [String: String] {
        CheckInPayload.build(
            userId: "u", day: day, waitCount: wait, stage: .wide, share: share,
            context: CheckInContext(templateId: "1", titles: ["静坐"], existing: existing), now: now
        )
    }

    func testReachingFiftyPicksGrowthEvenWhileTheDayIsStillOn() {
        let fields = build(strongDay(20), now: date(20, 9))
        XCTAssertGreaterThanOrEqual(CheckInPayload.growthScore, 50)
        XCTAssertEqual(fields["state"], "1")
    }

    func testEightyPicksAdvanceAndDropsBackToGrowth() {
        XCTAssertEqual(CheckInPayload.advanceScore, 80)
        XCTAssertEqual(CheckInPayload.growthState(score: 80, day: PracticeDay(dayStart: date(20)), now: date(20, 9)), "2")
        XCTAssertEqual(CheckInPayload.growthState(score: 100, day: PracticeDay(dayStart: date(20)), now: date(20, 9)), "2")
        XCTAssertEqual(CheckInPayload.growthState(score: 79, day: PracticeDay(dayStart: date(20)), now: date(20, 9)), "1")
        XCTAssertEqual(CheckInPayload.growthState(score: 50, day: PracticeDay(dayStart: date(20)), now: date(20, 9)), "1")
        // 当天先到了精进、又把某项改小：50 分以上的日子，已有的 "2" 要被改写回 "1"，不留在原地。
        XCTAssertEqual(build(strongDay(20), existing: ["state": "2"], now: date(20, 9))["state"], "1")
    }

    func testBelowFiftyLeavesStateAloneUntilTheDayIsOver() {
        var day = PracticeDay(dayStart: date(20))
        day.zuoFirstMinutes = 45
        XCTAssertNil(build(day, now: date(20, 21))["state"], "当天还没过：不动")
        XCTAssertEqual(build(day, existing: ["state": "1"], now: date(20, 21))["state"], "1", "保留十年持志里已有的")
        XCTAssertEqual(build(day, now: date(21, 8))["state"], "0", "过了当天仍没到 50 分：没有长养")
    }

    func testPastDayWithNothingRecordedInTheAppKeepsH5State() {
        let blank = PracticeDay(dayStart: date(20))
        XCTAssertEqual(build(blank, existing: ["state": "1"], now: date(22, 8))["state"], "1")
        XCTAssertNil(build(blank, now: date(22, 8))["state"])
    }

    func testReflectionAndShareGoToNoteAndShare() {
        var day = PracticeDay(dayStart: date(20))
        day.reflection = "心量开阔了一些，今天很安宁，谢谢大家的陪伴"
        let fields = build(day, share: "宽两秒帮我停了一下", existing: ["note": "旧", "share": "旧"], now: date(20, 9))
        XCTAssertEqual(fields["note"]?.count, 15, "和 H5 一样最多 15 个字")
        XCTAssertEqual(fields["share"], "宽两秒帮我停了一下")

        // 在 App 里没写过：保留十年持志里的。
        let kept = build(PracticeDay(dayStart: date(20)), existing: ["note": "H5 写的", "share": "H5 心得"], now: date(20, 9))
        XCTAssertEqual(kept["note"], "H5 写的")
        XCTAssertEqual(kept["share"], "H5 心得")

        // 写过又清空：一起清掉。
        var cleared = PracticeDay(dayStart: date(20))
        cleared.reflection = ""
        XCTAssertEqual(build(cleared, share: "", existing: ["note": "旧", "share": "旧"], now: date(20, 9))["note"], "")
        XCTAssertEqual(build(cleared, share: "", existing: ["share": "旧"], now: date(20, 9))["share"], "")
    }

    func testNoteAloneIsContentSoItCreatesTheReport() {
        var day = PracticeDay(dayStart: date(20))
        day.reflection = "安"
        let fields = build(day, now: date(20, 9))
        XCTAssertTrue(CheckInPayload.hasContent(fields, titleCount: 1))
    }

    func testWaitNoteStoreKeepsOnePerDay() {
        let store = RecordStore<WaitNote>(name: "waitnote", directory: nil, account: { "a" })
        XCTAssertNil(WaitNotes.text(on: date(20), in: store))
        WaitNotes.save("第一句", on: date(20), in: store)
        WaitNotes.save("改成这句", on: date(20, 18), in: store)
        WaitNotes.save("", on: date(21), in: store)
        XCTAssertEqual(WaitNotes.text(on: date(20, 23), in: store), "改成这句")
        XCTAssertEqual(WaitNotes.text(on: date(21), in: store), "", "写过又清空和没写过不同")
        XCTAssertEqual(store.all().count, 2)
    }

    func testPastDaysAreFinalizedOnceAfterTheyEnd() {
        let account = "final-\(UUID().uuidString)"
        let now = date(20, 9)
        XCTAssertEqual(
            CheckInSync.daysToFinalize(now: now, account: account).map(NoteCalendar.dayKey).sorted(),
            ["2026-11-13", "2026-11-14", "2026-11-15", "2026-11-16", "2026-11-17", "2026-11-18", "2026-11-19"],
            "第一次没有记号：过去 7 天都收尾"
        )
        QuickNotesShared.defaults.set("2026-11-17", forKey: "quicknotes.checkin.finalized.\(account)")
        XCTAssertEqual(
            CheckInSync.daysToFinalize(now: now, account: account).map(NoteCalendar.dayKey).sorted(),
            ["2026-11-18", "2026-11-19"]
        )
        QuickNotesShared.defaults.set("2026-11-19", forKey: "quicknotes.checkin.finalized.\(account)")
        XCTAssertTrue(CheckInSync.daysToFinalize(now: now, account: account).isEmpty)
    }

    // MARK: 网络（小组件那条路）

    private func remote() -> CheckInRemote {
        CheckInRemote(baseURL: URL(string: "http://checkin.test/")!, timeout: 3, protocolClasses: [MockCheckInServer.self])
    }

    func testWidgetTapSendsWaitCountToTheTemplateSlot() async throws {
        MockCheckInServer.routes = [
            "/getById": #"{"templateId":"9"}"#,
            "/getReportInfoByUserIdAndDate?date=2026-11-20&userId=u": #"{"templateId":"9","share":"早课","value1":"30"}"#,
            "/getReportInfoByUserIdAndDate?date=2026-11-19&userId=u": #"{"kuanLiangMiaoCount":"40"}"#,
            "/getReportTemplateById": #"["静坐_分钟","宽两秒_次","善本_条"]"#,
        ]
        let sent = try await CheckInSync.sync(
            day: PracticeDay(dayStart: date(20)), waitCount: 21, stage: .wide, deeds: DeedDayCounts(total: 2),
            now: date(20, 10), account: "u", remote: remote()
        )
        XCTAssertTrue(sent)
        let body = try XCTUnwrap(MockCheckInServer.posted.first)
        XCTAssertNil(body["value1"])
        XCTAssertEqual(body["value2"], "21")
        XCTAssertEqual(body["value3"], "2")
        XCTAssertEqual(body["kuanLiangMiaoCount"], "61")
        XCTAssertNil(body["share"])
        XCTAssertEqual(body["userId"], "u")
        XCTAssertEqual(body["date"], "2026-11-20")
    }

    func testBlankDayWithoutAnyReportIsNotPosted() async throws {
        MockCheckInServer.routes = [
            "/getById": #"{}"#,
            "/getReportInfoByUserIdAndDate": "",
            "/getAllDefaultTemplate2": #"["静坐_分钟","宽两秒_次"]"#,
        ]
        let sent = try await CheckInSync.sync(
            day: PracticeDay(dayStart: date(20)), waitCount: 0, stage: .wide, deeds: nil,
            now: date(20, 10), account: "u", remote: remote()
        )
        XCTAssertFalse(sent, "什么都没记、十年持志也没有记录：不建空打卡")
        XCTAssertTrue(MockCheckInServer.posted.isEmpty)
    }

    func testUndoToZeroStillUpdatesAnExistingReport() async throws {
        MockCheckInServer.routes = [
            "/getById": #"{}"#,
            "/getReportInfoByUserIdAndDate?date=2026-11-20&userId=u": #"{"value1":"1"}"#,
            "/getAllDefaultTemplate2": #"["宽两秒_次"]"#,
        ]
        let sent = try await CheckInSync.sync(
            day: PracticeDay(dayStart: date(20)), waitCount: 0, stage: .wide, deeds: nil,
            now: date(20, 10), account: "u", remote: remote(), clearWait: true
        )
        XCTAssertTrue(sent)
        XCTAssertEqual(MockCheckInServer.posted.first?["value1"], "0")
    }

    func testMissingCustomTemplateAbortsInsteadOfWritingIntoWrongSlots() async {
        MockCheckInServer.routes = [
            "/getById": #"{"templateId":"9"}"#,
            "/getReportInfoByUserIdAndDate": #"{"templateId":"9","value1":"30"}"#,
            "/getAllDefaultTemplate2": #"["宽两秒_次"]"#,
        ]
        do {
            _ = try await CheckInSync.sync(
                day: PracticeDay(dayStart: date(20)), waitCount: 5, stage: .wide, deeds: nil,
                now: date(20, 10), account: "u", remote: remote()
            )
            XCTFail("应该抛错")
        } catch {
            XCTAssertEqual(error as? CheckInSyncError, .badTemplate)
        }
        XCTAssertTrue(MockCheckInServer.posted.isEmpty)
    }

    func testMissingDayTemplateAbortsInsteadOfReadingUserProfile() async {
        // 当天挂了取不到的模板：不再退到用户档，避免写进错位格子。
        MockCheckInServer.routes = [
            "/getById": #"{"templateId":"2"}"#,
            "/getReportInfoByUserIdAndDate": #"{"templateId":"99","value1":"1"}"#,
            "/getReportTemplateById?id=2": #"["早睡_","早起_","静坐_分钟"]"#,
            "/getAllDefaultTemplate2": #"["宽两秒_次"]"#,
        ]
        do {
            _ = try await CheckInSync.sync(
                day: PracticeDay(dayStart: date(20)), waitCount: 0, stage: .wide, deeds: nil,
                now: date(20, 10), account: "u", remote: remote()
            )
            XCTFail("应该抛错")
        } catch {
            XCTAssertEqual(error as? CheckInSyncError, .badTemplate)
        }
        XCTAssertTrue(MockCheckInServer.posted.isEmpty)
    }

    func testBlankDayPrefersLatestMonthTemplate() async throws {
        MockCheckInServer.routes = [
            "/getReportInfoByUserIdAndDate?date=2026-11-20&userId=u": "",
            "/getReportInfoByUserIdAndDate?date=2026-11-19&userId=u": #"{"kuanLiangMiaoCount":"0"}"#,
            "/getReportInfoListByIdAndMonth": #"[{"date":"2026-11-10","templateId":"8","value1":"1"},{"date":"2026-11-18","templateId":"15","value1":"1"}]"#,
            "/getReportTemplateById?id=15": #"["善本_条","宽两秒_次"]"#,
            "/getAllDefaultTemplate2": #"["宽两秒_次"]"#,
        ]
        let sent = try await CheckInSync.sync(
            day: PracticeDay(dayStart: date(20)), waitCount: 5, stage: .wide, deeds: nil,
            now: date(20, 10), account: "u", remote: remote()
        )
        XCTAssertTrue(sent)
        let body = try XCTUnwrap(MockCheckInServer.posted.first)
        XCTAssertEqual(body["templateId"], "15")
        XCTAssertEqual(body["value2"], "5", "宽两秒应落在自定义模板第 2 格")
    }

    func testDayWithValuesKeepsItsOwnTemplate() async throws {
        MockCheckInServer.routes = [
            "/getReportInfoByUserIdAndDate?date=2026-11-20&userId=u": #"{"templateId":"9","share":"早课","value1":"30"}"#,
            "/getReportInfoByUserIdAndDate?date=2026-11-19&userId=u": #"{"kuanLiangMiaoCount":"0"}"#,
            "/getReportInfoListByIdAndMonth": #"[{"date":"2026-11-18","templateId":"15","value1":"1"}]"#,
            "/getReportTemplateById?id=9": #"["静坐_分钟","宽两秒_次"]"#,
            "/getReportTemplateById?id=15": #"["善本_条","宽两秒_次"]"#,
        ]
        let sent = try await CheckInSync.sync(
            day: PracticeDay(dayStart: date(20)), waitCount: 5, stage: .wide, deeds: nil,
            now: date(20, 10), account: "u", remote: remote()
        )
        XCTAssertTrue(sent)
        let body = try XCTUnwrap(MockCheckInServer.posted.first)
        XCTAssertEqual(body["templateId"], "9", "已有 value 的日子不能换模板，否则格子错位")
        XCTAssertEqual(body["value2"], "5")
        XCTAssertNil(body["share"])
    }

    func testTemplateCandidateOrderIgnoresUserProfile() {
        XCTAssertEqual(
            CheckInRemote.templateCandidates(
                reportTemplateId: "9", monthTemplateId: "15", dayHasValues: false
            ),
            ["15", "9"]
        )
        XCTAssertEqual(
            CheckInRemote.templateCandidates(
                reportTemplateId: "9", monthTemplateId: "15", dayHasValues: true
            ),
            ["9", "15"]
        )
        let monthJSON = #"[{"date":"2026-11-03","templateId":"8"},{"date":"2026-11-12","templateId":"15"},{"date":"2026-11-07","templateId":"8"}]"#
        XCTAssertEqual(CheckInRemote.latestTemplateId(fromMonthData: Data(monthJSON.utf8)), "15")
        XCTAssertEqual(CheckInRemote.monthPrefix(from: "2026-11-20"), "2026-11-")
        XCTAssertTrue(CheckInRemote.hasReportValues(["value1": "0"]))
        XCTAssertFalse(CheckInRemote.hasReportValues(["templateId": "9"]))
    }

    func testFailedReportFetchNeverOverwrites() async {
        MockCheckInServer.routes = [:]
        MockCheckInServer.failAll = true
        do {
            _ = try await CheckInSync.sync(
                day: PracticeDay(dayStart: date(20)), waitCount: 5, stage: .wide, deeds: nil,
                now: date(20, 10), account: "u", remote: remote()
            )
            XCTFail("应该抛错")
        } catch {}
        XCTAssertTrue(MockCheckInServer.posted.isEmpty, "取不到当天已有内容就不发，免得把别处填的清空")
    }

    // MARK: 开关与待发

    func testSyncSwitchDefaultsOnAndRemembersPerAccount() {
        let account = "switch-\(UUID().uuidString)"
        let other = "switch-\(UUID().uuidString)"
        XCTAssertTrue(CheckInSync.isEnabled(account: account), "没存过时默认开")
        XCTAssertTrue(CheckInSync.isEnabled(account: other))
        CheckInSync.setEnabled(false, account: account)
        XCTAssertFalse(CheckInSync.isEnabled(account: account))
        XCTAssertTrue(CheckInSync.isEnabled(account: other), "按账号记，关掉一个不影响另一个")
        CheckInSync.setEnabled(true, account: account)
        XCTAssertTrue(CheckInSync.isEnabled(account: account))
        XCTAssertFalse(CheckInSync.isEnabled(account: nil))
    }

    func testSwitchOffMeansNothingIsSentOrMarked() async throws {
        let account = "off-\(UUID().uuidString)"
        CheckInSync.setEnabled(false, account: account)
        MockCheckInServer.routes = ["/getById": "{}"]
        let sent = try await CheckInSync.flush(now: date(20, 9), account: account, remote: remote())
        XCTAssertFalse(sent)
        XCTAssertTrue(MockCheckInServer.posted.isEmpty)
        XCTAssertEqual(CheckInSync.dirtyDays(account: account), [])
        XCTAssertFalse(CheckInSync.needsFlush(now: date(20, 9), account: account))
    }

    func testTurningTheSwitchPostsANotificationSoTheAppSyncsAtOnce() {
        let account = "note-\(UUID().uuidString)"
        let posted = expectation(forNotification: CheckInSync.enabledDidChange, object: nil)
        CheckInSync.setEnabled(true, account: account)
        wait(for: [posted], timeout: 1)
    }

    // MARK: 善本条数取自服务端

    func testPayloadFillsDeedSlotsFromServerCounts() {
        let fields = CheckInPayload.build(
            userId: "u", day: PracticeDay(dayStart: date(20)), waitCount: 0, stage: .wide,
            deeds: DeedDayCounts(total: 4),
            context: CheckInContext(templateId: "1", titles: ["善本"], existing: [:]),
            now: date(20, 9)
        )
        XCTAssertEqual(fields["value1"], "4")
    }

    /// 善本现在在服务端：取不到（没网、没登录、小组件里没有 token）就不动「善本」这一项，保留十年持志里已有的值。
    func testUnknownDeedCountsKeepWhatIsAlreadyThere() {
        let fields = CheckInPayload.build(
            userId: "u", day: PracticeDay(dayStart: date(20)), waitCount: 0, stage: .wide,
            deeds: nil,
            context: CheckInContext(
                templateId: "1", titles: ["善本"],
                existing: ["value1": "5"]
            ),
            now: date(20, 9)
        )
        XCTAssertEqual(fields["value1"], "5")
    }

    func testStoredSyncAsksTheInstalledSourceForTheDayCounts() async throws {
        let prior = QuickNotesShared.account
        QuickNotesShared.setAccount("u")
        defer { QuickNotesShared.setAccount(prior) }
        MockCheckInServer.routes = [
            "/getById": #"{"templateId":"9"}"#,
            "/getReportInfoByUserIdAndDate?date=2026-11-20&userId=u": #"{"templateId":"9","value1":"30"}"#,
            "/getReportTemplateById": #"["静坐_分钟","宽两秒_次","善本_条"]"#,
        ]
        let asked = LockedValue<[String]>([])
        DeedCountsSource.install { day, account in
            asked.update { $0.append("\(NoteCalendar.dayKey(day))/\(account)") }
            return DeedDayCounts(total: 3)
        }
        defer { DeedCountsSource.install { _, _ in nil } }

        let sent = try await CheckInSync.sync(day: date(20), now: date(20, 10), account: "u", remote: remote())
        XCTAssertTrue(sent)
        XCTAssertEqual(asked.value, ["2026-11-20/u"])
        let body = try XCTUnwrap(MockCheckInServer.posted.first)
        XCTAssertEqual(body["value3"], "3")
    }

    func testWithoutAnInstalledSourceTheDeedSlotsAreLeftAlone() async throws {
        let prior = QuickNotesShared.account
        QuickNotesShared.setAccount("u")
        defer { QuickNotesShared.setAccount(prior) }
        MockCheckInServer.routes = [
            "/getById": #"{"templateId":"9"}"#,
            "/getReportInfoByUserIdAndDate?date=2026-11-20&userId=u": #"{"templateId":"9","value3":"7"}"#,
            "/getReportTemplateById": #"["静坐_分钟","宽两秒_次","善本_条"]"#,
        ]
        DeedCountsSource.install { _, _ in nil }
        do {
            try await CheckInSync.sync(day: date(20), now: date(20, 10), account: "u", remote: remote())
            XCTFail("取不到条数时不能报告成功")
        } catch CheckInSyncError.deedsUnavailable {}
        XCTAssertTrue(MockCheckInServer.posted.isEmpty)
    }

    private func prepareQueue() -> String {
        let owner = UUID().uuidString
        let prior = QuickNotesShared.account
        QuickNotesShared.setAccount(owner)
        let key = "quicknotes.checkin.finalized.\(owner)"
        QuickNotesShared.defaults.set("2026-11-19", forKey: key)
        addTeardownBlock {
            DeedCountsSource.install { _, _ in nil }
            PendingCheckIn.store(owner).mutate { $0.removeAll() }
            QuickNotesShared.defaults.removeObject(forKey: key)
            QuickNotesShared.setAccount(prior)
        }
        MockCheckInServer.routes = [
            "/getReportInfoByUserIdAndDate": #"{"templateId":"9","value1":"2","value2":"45","note":"web","share":"web"}"#,
            "/getReportTemplateById": #"["善本_条","静坐_分钟","宽两秒_次"]"#
        ]
        return owner
    }

    func testHistoricalMoveRecountsBothDaysWithoutReplayingStalePractice() async throws {
        let owner = prepareQueue()
        var stale = PracticeDay(dayStart: date(10))
        stale.zuoFirstMinutes = 30
        stale.reflection = "local"
        RecordStore<PracticeDay>(name: "practice", account: { owner }).add(stale)
        for d in [10, 11] { CheckInSync.markDirty(date(d), fields: [.deeds]) }
        DeedCountsSource.install { day, _ in
            DeedDayCounts(total: NoteCalendar.dayKey(day) == "2026-11-10" ? 0 : 4)
        }
        try await CheckInSync.flush(now: date(20), remote: remote(), markToday: false)
        XCTAssertEqual(MockCheckInServer.posted.compactMap { $0["date"] }, ["2026-11-10", "2026-11-11"])
        XCTAssertEqual(MockCheckInServer.posted.compactMap { $0["value1"] }, ["0", "4"])
        for form in MockCheckInServer.posted {
            XCTAssertNil(form["value2"])
            XCTAssertNil(form["share"])
            XCTAssertNil(form["note"])
            XCTAssertEqual(form["expectedTemplateId"], "9")
        }
        XCTAssertTrue(CheckInSync.dirtyDays().isEmpty)
    }

    func testOnlyExplicitClearsAndEditsAreSent() async throws {
        MockCheckInServer.routes = [
            "/getReportInfoByUserIdAndDate": #"{"templateId":"9","value1":"1","value2":"789","value3":"45","note":"web","zaoShuiTime":"21:29","zaoShuiTimeVisible":"1"}"#,
            "/getReportTemplateById": #"["早睡_次","七分饱_分","静坐_分钟"]"#
        ]
        var prior = PracticeDay(dayStart: date(20))
        prior.sleepAt = date(20, 21)
        prior.breakfast = .seven
        prior.zuoFirstMinutes = 30
        prior.reflection = "local"
        var edited = prior
        edited.sleepAt = nil
        edited.breakfast = .unset
        let changes = CheckInField.changes(from: prior, to: edited)
        XCTAssertEqual(changes, [.sleep, .diet, .growth])
        try await CheckInSync.sync(day: edited, waitCount: 0, stage: .wide, now: date(20, 9),
                                   account: "u", remote: remote(), changes: changes)
        let body = try XCTUnwrap(MockCheckInServer.posted.first)
        XCTAssertEqual(body["value1"], "0")
        XCTAssertEqual(body["value2"], "0")
        XCTAssertEqual(body["zaoShuiTime"], "")
        XCTAssertEqual(body["zaoShuiTimeVisible"], "0")
        XCTAssertNil(body["value3"])
        XCTAssertNil(body["note"])
    }

    func testRejectedPatchStaysPendingAndNeverFallsBackToWholeReport() async throws {
        _ = prepareQueue()
        CheckInSync.markDirty(date(20), fields: [.deeds])
        DeedCountsSource.install { _, _ in DeedDayCounts(total: 5) }
        MockCheckInServer.routes["/patchReportInfo"] = "conflict"
        do {
            try await CheckInSync.flush(now: date(20), remote: remote(), markToday: false)
            XCTFail("模板已变更，必须重试")
        } catch CheckInSyncError.saveRejected {}
        XCTAssertEqual(MockCheckInServer.posted.count, 1)
        XCTAssertEqual(CheckInSync.dirtyDays(), ["2026-11-20"])
    }

    func testBadHistoryDoesNotBlockTodayAndOnlyFailedDayRetries() async throws {
        let owner = prepareQueue()
        for d in [19, 20] { CheckInSync.markDirty(date(d), fields: [.deeds]) }
        DeedCountsSource.install { _, _ in DeedDayCounts(total: 3) }
        let url = "/getReportInfoByUserIdAndDate?date=2026-11-19&userId=\(owner)"
        MockCheckInServer.routes[url] = "broken"
        do {
            try await CheckInSync.flush(now: date(20), remote: remote(), markToday: false)
            XCTFail("损坏的历史数据需重试")
        } catch {}
        XCTAssertEqual(MockCheckInServer.posted.compactMap { $0["date"] }, ["2026-11-20"])
        XCTAssertEqual(CheckInSync.dirtyDays(), ["2026-11-19"])
        MockCheckInServer.routes[url] = nil
        try await CheckInSync.flush(now: date(20), remote: remote(), markToday: false)
        XCTAssertEqual(MockCheckInServer.posted.count, 2)
        XCTAssertTrue(CheckInSync.dirtyDays().isEmpty)
    }

    func testWidgetAndUnavailableSourceLeaveDeedsPending() async throws {
        let owner = prepareQueue()
        CheckInSync.markDirty(date(20), fields: [.deeds])
        CheckInSync.markDirty(date(19), fields: [.deeds])
        WaitCounter.increment(now: date(20))
        try await CheckInSync.flush(now: date(20), remote: remote(), widget: true)
        XCTAssertEqual(MockCheckInServer.posted.first?["value3"], "1")
        XCTAssertNil(MockCheckInServer.posted.first?["value1"])
        DeedCountsSource.install { _, _ in nil }
        do {
            try await CheckInSync.flush(now: date(20), remote: remote(), markToday: false)
            XCTFail("善本缺失应保留重试")
        } catch CheckInSyncError.deedsUnavailable {}
        XCTAssertEqual(PendingCheckIn.store(owner).all().map(\.fields), [[.deeds], [.deeds]])
        XCTAssertEqual(MockCheckInServer.posted.count, 1)
    }

    func testNewVersionSurvivesEarlierAcknowledgement() async throws {
        _ = prepareQueue()
        CheckInSync.markDirty(date(20), fields: [.deeds])
        DeedCountsSource.install { day, account in
            CheckInSync.markDirty(day, account: account, fields: [.deeds])
            return DeedDayCounts(total: 3)
        }
        try await CheckInSync.flush(now: date(20), remote: remote(), markToday: false)
        XCTAssertEqual(CheckInSync.dirtyDays(), ["2026-11-20"])
        DeedCountsSource.install { _, _ in DeedDayCounts(total: 4) }
        try await CheckInSync.flush(now: date(20), remote: remote(), markToday: false)
        XCTAssertTrue(CheckInSync.dirtyDays().isEmpty)
        XCTAssertEqual(MockCheckInServer.posted.compactMap { $0["value1"] }, ["3", "4"])
    }

    func testDisablingDuringFetchStopsCurrentAndRemainingPosts() async throws {
        _ = prepareQueue()
        for d in [19, 20] { CheckInSync.markDirty(date(d), fields: [.deeds]) }
        DeedCountsSource.install { _, account in
            CheckInSync.setEnabled(false, account: account)
            return DeedDayCounts(total: 3)
        }
        do {
            try await CheckInSync.flush(now: date(20), remote: remote(), markToday: false)
            XCTFail("关闭后停止")
        } catch is CancellationError {}
        XCTAssertTrue(MockCheckInServer.posted.isEmpty)
        XCTAssertEqual(CheckInSync.dirtyDays(), ["2026-11-19", "2026-11-20"])
    }

    func testDirtyDaysAreRememberedUntilSettled() {
        let account = "dirty-\(UUID().uuidString)"
        XCTAssertEqual(CheckInSync.dirtyDays(account: account), [])
        CheckInSync.markDirty(date(20), account: account)
        CheckInSync.markDirty(date(19), account: account)
        CheckInSync.markDirty(date(20), account: account)
        XCTAssertEqual(CheckInSync.dirtyDays(account: account), ["2026-11-19", "2026-11-20"])
        CheckInSync.markSettled(date(19), account: account)
        XCTAssertEqual(CheckInSync.dirtyDays(account: account), ["2026-11-20"])
    }
}

/// 拦住 URLSession，按路径回固定内容，并记下 POST 的表单。
final class MockCheckInServer: URLProtocol {
    nonisolated(unsafe) static var routes: [String: String] = [:]
    nonisolated(unsafe) static var posted: [[String: String]] = []
    nonisolated(unsafe) static var failAll = false

    static func reset() {
        routes = [:]
        posted = []
        failAll = false
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, !Self.failAll else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        if request.httpMethod == "POST" {
            var data = request.httpBody ?? Data()
            if data.isEmpty, let stream = request.httpBodyStream {
                stream.open()
                var buffer = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    if count <= 0 { break }
                    data.append(buffer, count: count)
                }
                stream.close()
            }
            var fields: [String: String] = [:]
            for pair in String(decoding: data, as: UTF8.self).split(separator: "&") {
                let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard parts.count == 2 else { continue }
                fields[String(parts[0]).removingPercentEncoding ?? ""] = String(parts[1]).removingPercentEncoding ?? ""
            }
            Self.posted.append(fields)
            respond(url, body: url.path == "/patchReportInfo" ? (Self.routes[url.path] ?? "success") : "unexpected endpoint")
            return
        }
        let full = url.path + (url.query.map { "?" + $0 } ?? "")
        // 先按「路径 + 查询」精确匹配，再按路径匹配。
        let body = Self.routes[full]
            ?? Self.routes[url.path]
            ?? Self.routes.first { full.hasPrefix($0.key) }?.value
        if let body {
            respond(url, body: body)
        } else {
            respond(url, body: "", status: 404)
        }
    }

    private func respond(_ url: URL, body: String, status: Int = 200) {
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class LockedValue<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T { lock.lock(); defer { lock.unlock() }; return stored }
    func update(_ change: (inout T) -> Void) { lock.lock(); change(&stored); lock.unlock() }
}
