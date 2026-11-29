import ComposableArchitecture
import XCTest
@testable import QuickNotes

@MainActor
final class DeedTests: XCTestCase {
    /// A Wednesday, so the Sunday-based week has days on both sides.
    private var wednesday: Date {
        NoteCalendar.date(year: 2026, month: 11, day: 11, hour: 12)
    }

    private func entry(_ n: Int, at date: Date, kind: DeedKind? = nil) -> DeedEntry {
        DeedEntry(
            id: UUID(uuidString: "00000000-0000-0000-0000-00000000000\(n)")!,
            content: "善行 \(n)",
            kind: kind,
            occurredAt: date,
            createdAt: date,
            updatedAt: date
        )
    }

    func testStatsAndDayFiltering() {
        let yesterday = wednesday.addingTimeInterval(-86_400)
        let all = [entry(1, at: wednesday), entry(2, at: wednesday.addingTimeInterval(60)), entry(3, at: yesterday)]
        XCTAssertEqual(DeedLogic.stats(all, now: wednesday), NoteStats(today: 2, total: 3))
        XCTAssertEqual(DeedLogic.entries(on: wednesday, in: all).map(\.content), ["善行 2", "善行 1"])
    }

    func testWeekRunsSundayToSaturday() {
        let sunday = NoteCalendar.date(year: 2026, month: 11, day: 8, hour: 0)
        let saturdayNight = NoteCalendar.date(year: 2026, month: 11, day: 14, hour: 23)
        let nextSunday = NoteCalendar.date(year: 2026, month: 11, day: 15, hour: 0)
        let priorSaturday = NoteCalendar.date(year: 2026, month: 11, day: 7, hour: 23)
        let all = [
            entry(1, at: sunday),
            entry(2, at: saturdayNight),
            entry(3, at: nextSunday),
            entry(4, at: priorSaturday),
        ]
        XCTAssertEqual(
            Set(DeedLogic.entries(inWeekOf: wednesday, in: all).map(\.content)),
            ["善行 1", "善行 2"]
        )
    }

    func testKindCountsSkipUntaggedAndEmpty() {
        let all = [
            entry(1, at: wednesday, kind: .wealth),
            entry(2, at: wednesday, kind: .wealth),
            entry(3, at: wednesday, kind: .amends),
            entry(4, at: wednesday),
        ]
        let counts = DeedLogic.kindCounts(all)
        XCTAssertEqual(counts.map(\.kind), [.wealth, .amends])
        XCTAssertEqual(counts.map(\.count), [2, 1])
    }

    func testOldRecordsWithoutKindOrVisibilityStillDecode() throws {
        let json = """
        {"id":"00000000-0000-0000-0000-000000000001","content":"让座",
         "occurredAt":"2026-11-11T04:00:00Z","createdAt":"2026-11-11T04:00:00Z","updatedAt":"2026-11-11T04:00:00Z",
         "kind":"somethingNew"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(DeedEntry.self, from: Data(json.utf8))
        XCTAssertNil(decoded.kind)
        XCTAssertEqual(decoded.visibility, .private)
    }

    func testNewEntryIsSharedByDefaultAndCountedOnce() async {
        let seeded = DeedStoreClient.testValue
        let store = TestStore(initialState: DeedEditorFeature.State()) {
            DeedEditorFeature()
        } withDependencies: {
            $0.date.now = wednesday
            $0.uuid = .incrementing
            $0.deedStore = seeded
        }
        store.exhaustivity = .off
        await store.send(.saveTapped) // empty text: nothing happens
        XCTAssertTrue(seeded.all().isEmpty)

        await store.send(.binding(.set(\.content, "  扶老人过马路  ")))
        await store.send(.kindTapped(.convenience))
        await store.send(.saveTapped)
        await store.receive(\.delegate)

        let saved = seeded.all()
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved[0].content, "扶老人过马路")
        XCTAssertEqual(saved[0].kind, .convenience)
        XCTAssertEqual(saved[0].visibility, .shared, "新记的默认分享到善本圈")
        XCTAssertEqual(saved[0].sync, .pendingCreate, "先存本机，等着发到服务端")
        XCTAssertEqual(store.state.content, "")
        XCTAssertNil(store.state.kind)
        XCTAssertEqual(store.state.toast, "已记下")
    }

    func testKindTapTogglesOff() async {
        let store = TestStore(initialState: DeedEditorFeature.State()) { DeedEditorFeature() }
        store.exhaustivity = .off
        await store.send(.kindTapped(.dharma))
        XCTAssertEqual(store.state.kind, .dharma)
        await store.send(.kindTapped(.dharma))
        XCTAssertNil(store.state.kind)
    }

    func testBackfillCannotBeInTheFuture() async {
        let seeded = DeedStoreClient.testValue
        let store = TestStore(initialState: DeedEditorFeature.State()) {
            DeedEditorFeature()
        } withDependencies: {
            $0.date.now = wednesday
            $0.uuid = .incrementing
            $0.deedStore = seeded
        }
        store.exhaustivity = .off
        await store.send(.binding(.set(\.content, "补记")))
        await store.send(.binding(.set(\.customDate, wednesday.addingTimeInterval(86_400))))
        await store.send(.saveTapped)
        await store.receive(\.delegate)
        XCTAssertEqual(seeded.all().first?.occurredAt, wednesday)
    }

    func testBackfillKeepsAnEarlierTime() async {
        let earlier = wednesday.addingTimeInterval(-5 * 86_400)
        let seeded = DeedStoreClient.testValue
        let store = TestStore(initialState: DeedEditorFeature.State()) {
            DeedEditorFeature()
        } withDependencies: {
            $0.date.now = wednesday
            $0.uuid = .incrementing
            $0.deedStore = seeded
        }
        store.exhaustivity = .off
        await store.send(.binding(.set(\.content, "上周的事")))
        await store.send(.backfillTapped)
        await store.send(.binding(.set(\.customDate, earlier)))
        await store.send(.saveTapped)
        await store.receive(\.delegate)
        XCTAssertEqual(seeded.all().first?.occurredAt, earlier)
    }

    func testEditingKeepsIdentityAndCreationTime() async {
        let original = entry(1, at: wednesday.addingTimeInterval(-3600), kind: .wealth)
        let seeded = DeedStoreClient.testValue
        seeded.add(original)
        let store = TestStore(initialState: DeedEditorFeature.State(editing: original)) {
            DeedEditorFeature()
        } withDependencies: {
            $0.date.now = wednesday
            $0.deedStore = seeded
        }
        store.exhaustivity = .off
        await store.send(.binding(.set(\.content, "改了一下")))
        await store.send(.saveTapped)
        await store.receive(\.delegate)

        let saved = seeded.all()
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved[0].id, original.id)
        XCTAssertEqual(saved[0].content, "改了一下")
        XCTAssertEqual(saved[0].createdAt, original.createdAt)
        XCTAssertEqual(saved[0].updatedAt, wednesday)
        XCTAssertEqual(saved[0].kind, .wealth)
    }

    func testDeleteRemovesTheEntry() async {
        let original = entry(1, at: wednesday)
        let seeded = DeedStoreClient.testValue
        seeded.add(original)
        let store = TestStore(initialState: DeedEditorFeature.State(editing: original)) {
            DeedEditorFeature()
        } withDependencies: {
            $0.deedStore = seeded
        }
        store.exhaustivity = .off
        await store.send(.deleteTapped)
        XCTAssertTrue(store.state.isDeleteConfirmPresented)
        await store.send(.deleteConfirmed)
        await store.receive(\.delegate)
        XCTAssertTrue(seeded.all().isEmpty)
    }

    func testWeeklyCardExcludesUntickedEntries() async {
        let seeded = DeedStoreClient.testValue
        seeded.add(entry(1, at: wednesday))
        seeded.add(entry(2, at: wednesday.addingTimeInterval(60)))
        let store = TestStore(initialState: DeedWeeklyFeature.State()) {
            DeedWeeklyFeature()
        } withDependencies: {
            $0.date.now = wednesday
            $0.deedStore = seeded
        }
        store.exhaustivity = .off
        await store.send(.onAppear)
        await store.receive(\.loaded)
        XCTAssertEqual(store.state.weekEntries.count, 2)
        await store.send(.toggle(entry(1, at: wednesday).id))
        XCTAssertEqual(store.state.cardEntries.map(\.content), ["善行 2"])

        await store.send(.nextWeek) // already the current week: stays put
        XCTAssertEqual(store.state.weekOffset, 0)
        await store.send(.previousWeek)
        XCTAssertEqual(store.state.weekOffset, -1)
        XCTAssertTrue(store.state.weekEntries.isEmpty)
        XCTAssertTrue(store.state.excluded.isEmpty)
    }
}
