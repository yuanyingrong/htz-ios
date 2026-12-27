import XCTest
import UserNotifications
@testable import QuickNotes

final class PracticeTimerTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_700_000_000)

    func testEndReplacesLastIntervalAndUsesOwnSound() throws {
        var timer = PracticeTimer()
        timer.start(at: now)
        let cues = timer.cues(after: now)
        XCTAssertEqual(cues.map(\.elapsed), [10, 20, 30])
        XCTAssertEqual(cues.map(\.sound.count), [1, 1, 3])
        let end = try XCTUnwrap(cues.last)
        let request = timer.request(end, now: now)
        XCTAssertEqual(request.content.userInfo["count"] as? Int, 3)
        XCTAssertEqual(request.content.userInfo["tone"] as? String, "gong")
        XCTAssertEqual((request.trigger as? UNTimeIntervalNotificationTrigger)?.timeInterval, 1800)
        XCTAssertTrue(timer.cues(after: end.date).isEmpty)
    }

    func testPauseRestoreAndResumeKeepOriginalPhase() throws {
        var timer = PracticeTimer()
        timer.start(at: now)
        let original = timer.id
        timer.pause(at: now.addingTimeInterval(700.5))
        XCTAssertTrue(timer.cues(after: now).isEmpty)
        let later = now.addingTimeInterval(4000)
        timer = try JSONDecoder().decode(PracticeTimer.self, from: JSONEncoder().encode(timer))
        XCTAssertEqual(timer.remaining(at: later), 1099.5)
        timer.start(at: later)
        XCTAssertNotEqual(timer.id, original)
        XCTAssertEqual(timer.cues(after: later).map { $0.date.timeIntervalSince(later) }, [499.5, 1099.5])
        timer.reset()
        XCTAssertFalse(timer.isActive(at: later))
        XCTAssertTrue(timer.cues(after: later).isEmpty)
        XCTAssertEqual(timer.remaining(at: later), 1800)
    }

    func testCancelRemovesOnlyTimerRequestsAndResumeReplacesIDs() {
        var timer = PracticeTimer()
        timer.start(at: now)
        let scheduled = Set(timer.cues(after: now).map { timer.request($0, now: now).identifier })
        let all = scheduled.union(["htz.alarm.other", "htz.quicknotes.wait"])
        XCTAssertTrue(timer.obsoleteIDs(in: all).isEmpty)
        timer.pause(at: now.addingTimeInterval(30))
        XCTAssertEqual(Set(timer.obsoleteIDs(in: all)), scheduled)
        timer.start(at: now.addingTimeInterval(60))
        XCTAssertEqual(Set(timer.obsoleteIDs(in: all)), scheduled)
        let resumed = Set(timer.cues(after: now).map { timer.request($0, now: now).identifier })
        XCTAssertTrue(resumed.isDisjoint(with: scheduled))
        timer.reset()
        XCTAssertEqual(Set(timer.obsoleteIDs(in: resumed)), resumed)
    }

    func testCustomIntervalAndLimit() {
        var timer = PracticeTimer()
        timer.minutes = 41
        timer.interval = 1
        XCTAssertFalse(timer.valid)
        timer.minutes = 40
        timer.interval = 2
        XCTAssertTrue(timer.valid, "20 条正好")
        timer.minutes = 41
        XCTAssertFalse(timer.valid, "超过 20 条")
        timer.interval = 17
        timer.start(at: now)
        XCTAssertEqual(timer.cues(after: now).map(\.elapsed), [17, 34, 41])
        timer.reset()
        timer.interval = 0
        timer.start(at: now)
        XCTAssertEqual(timer.cues(after: now).map(\.elapsed), [41])
    }

    func testShortDurationKeepsIntervalSetting() {
        var timer = PracticeTimer()
        timer.minutes = 10
        XCTAssertTrue(timer.valid)
        XCTAssertFalse(timer.reminds)
        XCTAssertEqual(timer.interval, 10)
        timer.start(at: now)
        XCTAssertEqual(timer.cues(after: now).map(\.elapsed), [10])
        timer.reset()
        timer.minutes = 30
        XCTAssertTrue(timer.reminds)
    }

    func testRecordSittingFillsFirstThenAddsToSecond() throws {
        let store = PracticeStoreClient.testValue
        var timer = PracticeTimer()
        timer.recordSitting(in: store)
        XCTAssertTrue(store.all().isEmpty, "没开始过不记")
        timer.start(at: now)
        timer.recordSitting(in: store)
        timer.recordSitting(in: store)
        timer.recordSitting(in: store)
        let day = try XCTUnwrap(store.all().first)
        XCTAssertEqual(store.all().count, 1)
        XCTAssertEqual(day.zuoFirstMinutes, 30)
        XCTAssertEqual(day.zuoSecondMinutes, 60)
        XCTAssertTrue(day.hasTouched(.zuo))
    }

    func testNotificationOpensTimerPage() throws {
        var timer = PracticeTimer()
        timer.start(at: now)
        let cue = try XCTUnwrap(timer.cues(after: now).last)
        XCTAssertEqual(timer.request(cue, now: now).content.userInfo["link"] as? String, "htznext://quicknotes/timer")
    }

    func testOldAlarmDefaultsToOneStrike() throws {
        let data = Data(#"{"id":"32F04D8B-46D6-4E71-AF9B-41E256994543","name":"旧闹钟"}"#.utf8)
        var alarm = try JSONDecoder().decode(Alarm.self, from: data)
        XCTAssertEqual(alarm.ringCount, 1)
        alarm.ringCount = 3
        XCTAssertEqual(try JSONDecoder().decode(Alarm.self, from: JSONEncoder().encode(alarm)), alarm)
        let request = AlarmNotifier.makeRequest(for: .init(alarm: alarm, date: now))
        XCTAssertEqual(request.content.userInfo["count"] as? Int, 3)
        XCTAssertEqual(alarm.effectiveRingSeconds, 6.4)
    }

    func testSoundWithoutVolumeKeepsSettingsAndVolumePicksTone() throws {
        let old = Data(#"{"tone":"gong","count":3}"#.utf8)
        var sound = try JSONDecoder().decode(PracticeTimer.Sound.self, from: old)
        XCTAssertEqual(sound, .init(tone: .gong, count: 3, volume: 0.6))

        sound.volume = 1
        var timer = PracticeTimer()
        timer.finish = sound
        timer.start(at: now)
        let cue = try XCTUnwrap(timer.cues(after: now).last)
        XCTAssertEqual(timer.request(cue, now: now).content.userInfo["volume"] as? Double, 1)
    }
}
