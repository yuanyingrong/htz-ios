import ComposableArchitecture
import DesignSystem
import Foundation
import NetworkKit
import SwiftUI
import UserNotifications
import QuickNotesCore

/// The quick-note modules. Each one has its own daily reminder.
public enum NoteModule: String, CaseIterable, Equatable, Sendable {
    case deed
    case wait
    case observation
    case practice

    public var title: String {
        switch self {
        case .deed: return "善本"
        case .wait: return "宽两秒"
        case .observation: return "黄庭禅观察表"
        case .practice: return "养气功课"
        }
    }

    /// Reminder copy is deliberately gentle: no streaks, no "you haven't recorded yet".
    var reminderBody: String {
        switch self {
        case .deed: return "想起今天做的一件好事，就记一笔。"
        case .wait: return WaitReminderCopy.daily
        case .observation: return "做一次观察，记下此刻心里有什么。"
        case .practice: return "九点将至。亥时将入，若能早歇，作息可满。"
        }
    }

    var defaultReminderMinutes: Int {
        switch self {
        case .deed: return 21 * 60
        case .wait: return 12 * 60
        case .observation: return 20 * 60 + 30
        case .practice: return 21 * 60
        }
    }

    /// 宽两秒的提醒默认开（时间固定，练到当天目标就不再发）；其余模块默认关。
    var defaultReminderIsOn: Bool { self == .wait }

    /// 宽两秒的三个时间是固定的，不让学员选。
    var hasFixedTimes: Bool { self == .wait }

    var notificationID: String { "htz.quicknotes.\(rawValue)" }
}

public struct ReminderSetting: Codable, Equatable, Sendable {
    public var isOn: Bool
    /// Minutes after local midnight.
    public var minutes: Int

    public init(isOn: Bool = false, minutes: Int) {
        self.isOn = isOn
        self.minutes = min(max(minutes, 0), 23 * 60 + 59)
    }
}

public enum ReminderAuthorization: Equatable, Sendable {
    case notDetermined
    case denied
    case allowed
}

/// Local-notification access for the quick notes. 善本 / 观察表 / 养气功课各用一条每天重复的通知；
/// 宽两秒走条件式归零提醒（`WaitReminderNotifier`），最多占 `WaitReminderPlanner.maxPending` 条。
public struct ReminderClient: Sendable {
    public var authorization: @Sendable () async -> ReminderAuthorization
    public var requestAuthorization: @Sendable () async -> Bool
    public var load: @Sendable (NoteModule) -> ReminderSetting
    /// Saves the setting and schedules (or cancels) the module's notification.
    public var apply: @Sendable (NoteModule, ReminderSetting) async -> Void

    public init(
        authorization: @escaping @Sendable () async -> ReminderAuthorization,
        requestAuthorization: @escaping @Sendable () async -> Bool,
        load: @escaping @Sendable (NoteModule) -> ReminderSetting,
        apply: @escaping @Sendable (NoteModule, ReminderSetting) async -> Void
    ) {
        self.authorization = authorization
        self.requestAuthorization = requestAuthorization
        self.load = load
        self.apply = apply
    }
}

extension ReminderClient: DependencyKey {
    public static let liveValue = ReminderClient(
        authorization: {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            switch settings.authorizationStatus {
            case .notDetermined: return .notDetermined
            case .authorized, .provisional, .ephemeral: return .allowed
            default: return .denied
            }
        },
        requestAuthorization: {
            (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        },
        load: { module in ReminderStorage.load(module) },
        apply: { module, setting in
            ReminderStorage.save(setting, for: module)
            // 宽两秒的提醒是条件式的（练到目标就不再发，累计还在时傍晚和睡前各加一次），不能用每天重复的通知。
            if module == .wait {
                await WaitReminderNotifier.shared.reschedule()
                return
            }
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: [module.notificationID])
            guard setting.isOn else { return }
            let content = UNMutableNotificationContent()
            content.title = module.title
            content.body = module.reminderBody
            content.sound = .default
            var parts = DateComponents()
            parts.hour = setting.minutes / 60
            parts.minute = setting.minutes % 60
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: true)
            try? await center.add(UNNotificationRequest(identifier: module.notificationID, content: content, trigger: trigger))
        }
    )

    public static let testValue = ReminderClient(
        authorization: { .allowed },
        requestAuthorization: { true },
        load: { ReminderSetting(isOn: $0.defaultReminderIsOn, minutes: $0.defaultReminderMinutes) },
        apply: { _, _ in }
    )
}

extension DependencyValues {
    public var reminders: ReminderClient {
        get { self[ReminderClient.self] }
        set { self[ReminderClient.self] = newValue }
    }
}

enum ReminderStorage {
    static func key(_ module: NoteModule) -> String {
        let account = AuthManager.shared.unionid ?? ""
        return "quicknotes.reminder.\(module.rawValue).\(account.isEmpty ? "guest" : account)"
    }

    static func load(_ module: NoteModule) -> ReminderSetting {
        if let data = UserDefaults.standard.data(forKey: key(module)),
           let setting = try? JSONDecoder().decode(ReminderSetting.self, from: data) {
            return setting
        }
        return ReminderSetting(isOn: module.defaultReminderIsOn, minutes: module.defaultReminderMinutes)
    }

    static func save(_ setting: ReminderSetting, for module: NoteModule) {
        guard let data = try? JSONEncoder().encode(setting) else { return }
        UserDefaults.standard.set(data, forKey: key(module))
    }
}

// MARK: - Reminder row (shared by all three modules)

@Reducer
public struct ReminderSettingsFeature {
    @ObservableState
    public struct State: Equatable {
        public var module: NoteModule
        public var setting: ReminderSetting
        public var isDenied = false

        public init(module: NoteModule, setting: ReminderSetting? = nil) {
            self.module = module
            self.setting = setting ?? ReminderSetting(isOn: module.defaultReminderIsOn, minutes: module.defaultReminderMinutes)
        }
    }

    public enum Action: Equatable {
        case onAppear
        case loaded(ReminderSetting)
        case toggled(Bool)
        case enableResult(Bool)
        case minutesChanged(Int)
    }

    @Dependency(\.reminders) var reminders

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .onAppear:
                let module = state.module
                return .run { send in
                    var setting = reminders.load(module)
                    if setting.isOn {
                        var status = await reminders.authorization()
                        // 默认开着的提醒（宽两秒）：第一次来到这一页时请求通知权限。
                        if status == .notDetermined {
                            _ = await reminders.requestAuthorization()
                            status = await reminders.authorization()
                        }
                        if status != .allowed {
                            // The user may have switched notifications off in system settings.
                            setting.isOn = false
                            await reminders.apply(module, setting)
                        } else if module.defaultReminderIsOn {
                            // 刚授权：把提醒排上（回到前台时也会重排，这里只是不用等）。
                            await reminders.apply(module, setting)
                        }
                    }
                    await send(.loaded(setting))
                }

            case let .loaded(setting):
                state.setting = setting
                return .none

            case let .toggled(on):
                state.isDenied = false
                guard on else {
                    state.setting.isOn = false
                    return apply(state)
                }
                return .run { send in
                    var status = await reminders.authorization()
                    if status == .notDetermined {
                        _ = await reminders.requestAuthorization()
                        status = await reminders.authorization()
                    }
                    await send(.enableResult(status == .allowed))
                }

            case let .enableResult(allowed):
                state.setting.isOn = allowed
                state.isDenied = !allowed
                return apply(state)

            case let .minutesChanged(minutes):
                state.setting.minutes = ReminderSetting(minutes: minutes).minutes
                return apply(state)
            }
        }
    }

    private func apply(_ state: State) -> Effect<Action> {
        let module = state.module
        let setting = state.setting
        return .run { _ in await reminders.apply(module, setting) }
    }
}

public struct ReminderSettingsView: View {
    let store: StoreOf<ReminderSettingsFeature>
    /// 想说得更具体的模块（宽两秒）用它换掉开关下面那行默认说明。
    let subtitle: String?

    public init(store: StoreOf<ReminderSettingsFeature>, subtitle: String? = nil) {
        self.store = store
        self.subtitle = subtitle
    }

    private var showsTimePicker: Bool { !store.module.hasFixedTimes }

    public var body: some View {
        WithPerceptionTracking {
            VStack(spacing: 0) {
                HTZSwitchRow(
                    "每日提醒",
                    subtitle: store.isDenied ? "通知未开启，请在系统设置里允许「黄庭书院」发送通知" : (subtitle ?? "每天固定时间轻轻提醒一次，不想要可以关掉"),
                    isOn: Binding(
                        get: { store.setting.isOn },
                        set: { store.send(.toggled($0)) }
                    )
                )
                if store.setting.isOn, showsTimePicker {
                    HTZDivider()
                    HStack {
                        Text("提醒时间")
                            .font(.system(size: 15))
                            .foregroundColor(HTZColor.title)
                        Spacer()
                        DatePicker(
                            "",
                            selection: Binding(
                                get: { Self.date(fromMinutes: store.setting.minutes) },
                                set: { store.send(.minutesChanged(Self.minutes(from: $0))) }
                            ),
                            displayedComponents: .hourAndMinute
                        )
                        .labelsHidden()
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 52)
                    .background(HTZColor.card)
                }
            }
            .onAppear { store.send(.onAppear) }
        }
    }

    static func date(fromMinutes minutes: Int) -> Date {
        NoteCalendar.startOfDay(Date()).addingTimeInterval(TimeInterval(minutes * 60))
    }

    static func minutes(from date: Date) -> Int {
        let parts = NoteCalendar.calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}
