import XCTest
@testable import QuickNotesCore

final class QuickNotesLinkTests: XCTestCase {
    func testEveryLinkRoundTrips() {
        for link in QuickNotesLink.allCases {
            XCTAssertEqual(QuickNotesLink(url: link.url), link)
        }
        XCTAssertEqual(QuickNotesLink.deed.url.absoluteString, "htznext://quicknotes/deed")
        XCTAssertEqual(QuickNotesLink.practice.url.absoluteString, "htznext://quicknotes/practice")
        XCTAssertEqual(QuickNotesLink.wait.url.absoluteString, "htznext://quicknotes/wait")
        XCTAssertEqual(Set(QuickNotesLink.allCases), [.deed, .practice, .wait])
    }

    func testToleratesCaseTrailingSlashAndQuery() {
        XCTAssertEqual(QuickNotesLink(url: URL(string: "HTZNEXT://QuickNotes/Deed")!), .deed)
        XCTAssertEqual(QuickNotesLink(url: URL(string: "htznext://quicknotes/deed/")!), .deed)
        XCTAssertEqual(QuickNotesLink(url: URL(string: "htznext://quicknotes/practice?from=widget")!), .practice)
    }

    func testIgnoresEverythingElse() {
        // 微信回调用的是另一个 scheme，绝不能被当成页面链接。
        XCTAssertNil(QuickNotesLink(url: URL(string: "wx411fef9024bd3b5b://oauth?code=abc")!))
        XCTAssertNil(QuickNotesLink(url: URL(string: "https://quicknotes/deed")!))
        XCTAssertNil(QuickNotesLink(url: URL(string: "htznext://other/deed")!))
        XCTAssertNil(QuickNotesLink(url: URL(string: "htznext://quicknotes/unknown")!))
        XCTAssertNil(QuickNotesLink(url: URL(string: "htznext://quicknotes")!))
        XCTAssertNil(QuickNotesLink(url: URL(string: "htznext://quicknotes/")!))
    }
}

final class PracticeReaderTests: XCTestCase {
    private var noon: Date { NoteCalendar.date(year: 2026, month: 11, day: 11, hour: 12) }

    private func practiceStore() -> RecordStore<PracticeDay> {
        RecordStore<PracticeDay>(name: "practice", directory: nil, account: { "alice" })
    }

    private func waitStore() -> RecordStore<WaitEntry> {
        RecordStore<WaitEntry>(name: "wait", directory: nil, account: { "alice" })
    }

    private func taps(_ n: Int, at date: Date, stage: WaitStage = .wide) -> [WaitEntry] {
        (0..<n).map { WaitEntry(id: UUID(), occurredAt: date.addingTimeInterval(Double($0)), stage: stage) }
    }

    func testNothingRecordedIsZeroAndNothingLit() {
        let today = PracticeReader.today(days: [], waitEntries: [], stage: .wide, now: noon)
        XCTAssertEqual(today.score, 0)
        for kind in PracticeKind.allCases {
            XCTAssertFalse(today.isLit(kind), "\(kind)")
            XCTAssertEqual(today.fraction(for: kind), 0)
        }
    }

    /// 小组件和养气功课页必须算出同一个分：这里直接拿页面用的算法对照。
    func testSameScoreAsThePracticePage() {
        var day = PracticeDay(dayStart: noon)
        day.zhanFirstMinutes = 30
        day.classicMinutes = 30
        day.moveMinutes = 15
        let entries = taps(10, at: noon, stage: .wide)

        let page = PracticeLogic.record(day, on: noon, waitEntries: entries, currentStage: .wide, now: noon).breakdown
        let widget = PracticeReader.today(days: [day], waitEntries: entries, stage: .wide, now: noon)

        XCTAssertEqual(widget.score, page.displayTotal)
        for kind in PracticeKind.allCases {
            XCTAssertEqual(widget.points(for: kind), page.points(for: kind), accuracy: 0.0001, "\(kind)")
        }
    }

    func testItemsLightUpOnlyWhenTheyHavePoints() {
        var day = PracticeDay(dayStart: noon)
        day.zhanFirstMinutes = 60 // 站桩满分 12
        let today = PracticeReader.today(days: [day], waitEntries: taps(5, at: noon), stage: .wide, now: noon)

        XCTAssertTrue(today.isLit(.zhan))
        XCTAssertEqual(today.fraction(for: .zhan), 1, accuracy: 0.0001)
        XCTAssertTrue(today.isLit(.emotion), "宽两秒的分取自宽两秒的次数，不用另外填")
        XCTAssertFalse(today.isLit(.move))
        XCTAssertFalse(today.isLit(.sleep))
    }

    func testFractionNeverLeavesZeroToOne() {
        let over = PracticeToday(score: 100, points: [.zhan: 999, .move: -5])
        XCTAssertEqual(over.fraction(for: .zhan), 1)
        XCTAssertEqual(over.fraction(for: .move), 0)
        XCTAssertEqual(over.fraction(for: .classic), 0)
    }

    func testOnlyTodaysRecordCounts() {
        let yesterday = noon.addingTimeInterval(-86_400)
        var old = PracticeDay(dayStart: yesterday)
        old.zhanFirstMinutes = 60
        let today = PracticeReader.today(days: [old], waitEntries: taps(20, at: yesterday), stage: .wide, now: noon)
        XCTAssertEqual(today.score, 0, "昨天的记录和昨天的宽两秒不算今天的分")
    }

    func testTodayGoalFollowsTheChosenStage() {
        let entries = taps(20, at: noon, stage: .daXiao)
        let wide = PracticeReader.today(days: [], waitEntries: entries, stage: .wide, now: noon)
        let daXiao = PracticeReader.today(days: [], waitEntries: entries, stage: .daXiao, now: noon)
        XCTAssertEqual(wide.points(for: .emotion), 16, accuracy: 0.0001)
        XCTAssertEqual(daXiao.points(for: .emotion), 8, accuracy: 0.0001) // 20 / 40 次
    }

    func testSignedOutHasNoToday() {
        XCTAssertNil(PracticeReader.today(now: noon, store: practiceStore(), waitStore: waitStore(), account: nil))
        XCTAssertNil(PracticeReader.today(now: noon, store: practiceStore(), waitStore: waitStore(), account: ""))
    }

    func testReadsTheSignedInAccountsStores() {
        let practice = practiceStore()
        var day = PracticeDay(dayStart: noon)
        day.zhanFirstMinutes = 60
        practice.add(day)
        let wait = waitStore()
        taps(20, at: noon).forEach { wait.add($0) }

        let today = PracticeReader.today(now: noon, store: practice, waitStore: wait, account: "alice", stage: .wide)
        XCTAssertEqual(today?.score, 28) // 站桩 12 + 宽两秒 16
        XCTAssertEqual(today?.phrase, ScoreCopy.phrase(for: 28))
    }
}

final class DeedCounterTests: XCTestCase {
    private var noon: Date { NoteCalendar.date(year: 2026, month: 11, day: 11, hour: 12) }

    private func tempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("deed-counter-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func write(_ json: String, account: String, in directory: URL) throws {
        let folder = directory.appendingPathComponent(account, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try json.write(to: folder.appendingPathComponent("deeds.json"), atomically: true, encoding: .utf8)
    }

    func testCountsTodayAndTotal() {
        let yesterday = noon.addingTimeInterval(-86_400)
        let stamps = [
            DeedCounter.Stamp(id: UUID(), occurredAt: noon, sync: nil),
            DeedCounter.Stamp(id: UUID(), occurredAt: noon.addingTimeInterval(60), sync: nil),
            DeedCounter.Stamp(id: UUID(), occurredAt: yesterday, sync: nil),
        ]
        XCTAssertEqual(DeedCounter.stats(stamps, now: noon), NoteStats(today: 2, total: 3))
        XCTAssertEqual(DeedCounter.stats([], now: noon), NoteStats(today: 0, total: 0))
    }

    /// 已删除（等着通知服务端）的记录还在文件里，但善本页不显示，小组件也不能算进去。
    func testDeletedButNotYetReportedEntriesAreNotCounted() {
        let stamps = [
            DeedCounter.Stamp(id: UUID(), occurredAt: noon, sync: "synced"),
            DeedCounter.Stamp(id: UUID(), occurredAt: noon, sync: "pendingDelete"),
            DeedCounter.Stamp(id: UUID(), occurredAt: noon, sync: nil),
            DeedCounter.Stamp(id: UUID(), occurredAt: noon, sync: "pendingCreate"),
        ]
        XCTAssertEqual(DeedCounter.stats(stamps, now: noon), NoteStats(today: 3, total: 3))
    }

    func testTodayResetsAtMidnightButTotalStays() {
        let stamps = [DeedCounter.Stamp(id: UUID(), occurredAt: noon, sync: nil)]
        XCTAssertEqual(DeedCounter.stats(stamps, now: noon.addingTimeInterval(86_400)), NoteStats(today: 0, total: 1))
    }

    /// 文件里有内容、标签、可见性等小组件不认识的字段：照样能数，不能因此读不出来。
    func testIgnoresFieldsItDoesNotKnow() throws {
        let dir = try tempDirectory()
        try write("""
        {"version":1,"records":[
          {"id":"00000000-0000-0000-0000-000000000001","content":"扶人过马路","kind":"convenience",
           "occurredAt":"2026-11-11T04:00:00Z","createdAt":"2026-11-11T04:00:00Z","updatedAt":"2026-11-11T04:00:00Z",
           "visibility":"private","somethingNew":{"nested":[1,2,3]}},
          {"id":"00000000-0000-0000-0000-000000000002","content":"另一条","occurredAt":"2026-11-10T04:00:00Z"}
        ]}
        """, account: "alice", in: dir)

        let now = ISO8601DateFormatter().date(from: "2026-11-11T05:00:00Z")!
        let stats = DeedCounter.stats(directory: dir, account: "alice", now: now)
        XCTAssertEqual(stats.total, 2)
        XCTAssertEqual(stats.today, 1)
    }

    func testAccountsAreSeparateAndMissingFileIsZero() throws {
        let dir = try tempDirectory()
        try write(#"{"version":1,"records":[{"id":"00000000-0000-0000-0000-000000000001","occurredAt":"2026-11-11T04:00:00Z"}]}"#, account: "alice", in: dir)
        let now = ISO8601DateFormatter().date(from: "2026-11-11T05:00:00Z")!
        XCTAssertEqual(DeedCounter.stats(directory: dir, account: "alice", now: now).total, 1)
        XCTAssertEqual(DeedCounter.stats(directory: dir, account: "bob", now: now), NoteStats(today: 0, total: 0))
    }

    func testBrokenFileCountsAsZeroInsteadOfCrashing() throws {
        let dir = try tempDirectory()
        try write("{ this is not json", account: "alice", in: dir)
        XCTAssertEqual(DeedCounter.stats(directory: dir, account: "alice", now: noon), NoteStats(today: 0, total: 0))
    }

    func testSignedOutHasNoStats() {
        XCTAssertNil(DeedCounter.stats(now: noon, account: nil))
        XCTAssertNil(DeedCounter.stats(now: noon, account: ""))
    }
}

final class WidgetCopyTests: XCTestCase {
    /// 只往上说，不催：不能出现「还差」「连续」「断」「必须」「错过」，宽两秒不写成情绪管理。
    func testNoPressureAndNoEmotionManagementWording() {
        let banned = ["还差", "连续", "断", "必须", "错过", "加油", "情绪管理", "管理情绪", "调节", "控制情绪", "压抑"]
        for text in QuickNotesWidgetCopy.allText {
            XCTAssertFalse(text.isEmpty)
            for word in banned {
                XCTAssertFalse(text.contains(word), "「\(text)」不该出现「\(word)」")
            }
        }
    }

    func testEmptyDayWordingIsTheSameAsTheDeedPage() {
        XCTAssertEqual(QuickNotesWidgetCopy.deedEmpty, "想记的时候再记，不记也没关系。")
    }
}
