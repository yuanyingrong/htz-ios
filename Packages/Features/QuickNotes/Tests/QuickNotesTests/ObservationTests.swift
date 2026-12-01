import ComposableArchitecture
import XCTest
@testable import QuickNotes

@MainActor
final class ObservationTests: XCTestCase {
    private let noon = Date(timeIntervalSince1970: 1_800_000_000)

    private func entry(_ id: Int, at date: Date, name: String = "烦") -> ObservationEntry {
        ObservationEntry(
            id: UUID(uuidString: "00000000-0000-0000-0000-00000000000\(id)")!,
            occurredAt: date,
            createdAt: date,
            moodName: name,
            moodRange: 3,
            tightness: 5,
            temperature: 4,
            focusPercent: 70,
            guanZiZai: 3
        )
    }

    func testRecordStorePersistsPerAccount() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = RecordStore<ObservationEntry>(name: "observation", directory: dir, account: { "alice" })
        a.add(entry(1, at: noon))
        a.add(entry(2, at: noon))
        a.remove(id: entry(1, at: noon).id)

        let reopened = RecordStore<ObservationEntry>(name: "observation", directory: dir, account: { "alice" })
        XCTAssertEqual(reopened.all().map(\.id), [entry(2, at: noon).id])

        let other = RecordStore<ObservationEntry>(name: "observation", directory: dir, account: { "bob" })
        XCTAssertTrue(other.all().isEmpty)
    }

    func testStatsCountTodayAndTotal() {
        let yesterday = noon.addingTimeInterval(-86_400)
        let stats = ObservationSchema.stats(
            [entry(1, at: noon), entry(2, at: noon), entry(3, at: yesterday)],
            now: noon
        )
        XCTAssertEqual(stats, NoteStats(today: 2, total: 3))
    }

    func testSchemaRejectsOutOfRangeValues() {
        var bad = entry(1, at: noon)
        XCTAssertTrue(ObservationSchema.isValid(bad))
        bad.guanZiZai = 5
        XCTAssertFalse(ObservationSchema.isValid(bad))
        bad = entry(1, at: noon)
        bad.tightness = 11
        XCTAssertFalse(ObservationSchema.isValid(bad))
        bad = entry(1, at: noon)
        bad.moodName = "  "
        XCTAssertFalse(ObservationSchema.isValid(bad))
    }

    func testSaveNeedsEveryField() async {
        let store = TestStore(initialState: ObservationFeature.State()) {
            ObservationFeature()
        } withDependencies: {
            $0.date.now = noon
        }
        store.exhaustivity = .off
        await store.send(.binding(.set(\.moodName, "烦")))
        await store.send(.saveTapped)
        XCTAssertEqual(store.state.stats.total, 0)
    }

    func testSaveRecordsAndResetsForm() async {
        let store = TestStore(initialState: ObservationFeature.State()) {
            ObservationFeature()
        } withDependencies: {
            $0.date.now = noon
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off
        await store.send(.binding(.set(\.moodName, "烦")))
        await store.send(.binding(.set(\.moodRange, 3)))
        await store.send(.binding(.set(\.tightness, 5)))
        await store.send(.binding(.set(\.temperature, 4)))
        await store.send(.binding(.set(\.focusPercent, 70)))
        await store.send(.binding(.set(\.guanZiZai, 3)))
        XCTAssertTrue(store.state.canSave)
        await store.send(.saveTapped)
        await store.receive(\.loaded)

        XCTAssertEqual(store.state.stats, NoteStats(today: 1, total: 1))
        XCTAssertEqual(store.state.recentNames, ["烦"])
        XCTAssertEqual(store.state.moodName, "")
        XCTAssertNil(store.state.guanZiZai)
        XCTAssertEqual(store.state.toast, "已记下")
    }
}
