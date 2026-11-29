import AppIntents
import QuickNotesCore

/// 「记一次宽两秒」: what the widget buttons and the Control Center button run.
/// It runs inside the widget extension and only touches the shared records.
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
        WaitCounter.increment()
        return .result()
    }
}
