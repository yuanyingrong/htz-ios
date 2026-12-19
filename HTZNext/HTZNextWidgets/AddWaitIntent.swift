import AppIntents
import Foundation
import QuickNotesCore

/// 「记一次宽两秒」: what the widget buttons and the Control Center button run.
/// It runs inside the widget extension: it records one tap in the shared files, then sends today's
/// 十年持志 check-in (the 打卡圈 card) so the tap shows up there without opening the app.
///
/// `.alwaysAllowed` lets the Control Center button work from the lock screen without unlocking.
/// The lock-screen widget still asks to unlock first, which is iOS's own rule for widget buttons.
struct AddWaitIntent: AppIntent {
    static var title: LocalizedStringResource = "记一次宽两秒"
    static var description = IntentDescription("在黄庭书院里记一次宽两秒。")
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        // Signed out: nothing is recorded (the widget says so).
        guard let owner = QuickNotesShared.account else { return .result() }
        let now = Date()
        let store = RecordStore<WaitEntry>(name: "wait", account: { owner })
        guard WaitCounter.increment(now: now, store: store, account: owner) != nil else { return .result() }
        let enabled = CheckInSync.isEnabled(account: owner)
        if enabled { CheckInSync.markDirty(now, account: owner, fields: [.wait, .growth]) }
        // 练到今天的目标了：今天还没响的归零提醒不用再响（能不能在扩展里撤到，真机确认；撤不到时打开 App 会重排）。
        if WaitCounter.progress()?.isDone == true {
            await WaitReminderCenter.clearToday()
        }
        if enabled { await Self.syncCheckIn(now: now, owner: owner) }
        return .result()
    }

    /// 发到十年持志，最多等 10 秒（控制中心的按钮要等这里返回才停转）。发不出去时「今天待发」的记号
    /// 留在 App Group 里，下次打开 App 会补上，所以这里失败了也不用提示。
    private static func syncCheckIn(now: Date, owner: String) async {
        let upload = Task {
            _ = try? await CheckInSync.flush(now: now, account: owner,
                remote: CheckInRemote(baseURL: QuickNotesShared.checkInBaseURL, timeout: 6),
                markToday: false, widget: true)
        }
        let deadline = Task {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            upload.cancel()
        }
        await upload.value
        deadline.cancel()
    }
}
