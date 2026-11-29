import ComposableArchitecture
import DesignSystem
import QuickNotesCore
import SwiftUI
import UIKit

// MARK: - Editor

/// Create or change one alarm.
@Reducer
public struct AlarmEditFeature {
    @ObservableState
    public struct State: Equatable {
        public var alarm: Alarm
        public var isNew: Bool
        public var isDeleteConfirmPresented = false
        public var isAudioPickerPresented = false
        public var toast: String?

        public init(alarm: Alarm, isNew: Bool) {
            self.alarm = alarm
            self.isNew = isNew
        }

        /// A fresh alarm named 「闹铃 N」 with a name nobody else has.
        public static func new(existing: [Alarm]) -> State {
            var number = existing.count + 1
            while existing.contains(where: { $0.trimmedName == "闹铃 \(number)" }) { number += 1 }
            return State(alarm: Alarm(name: "闹铃 \(number)"), isNew: true)
        }

        var canAddWindow: Bool { alarm.windows.count < AlarmLimits.maxWindows }
        var canSave: Bool { alarm.isValid }
    }

    public enum Action: BindableAction, Equatable {
        case binding(BindingAction<State>)
        case toneSelected(AlarmTone)
        case audioSelected(AlarmAudio?)
        case previewTapped
        case intervalSelected(Int)
        case weekdayToggled(Int)
        case addWindowTapped
        case removeWindow(UUID)
        case windowStartChanged(UUID, Int)
        case windowEndChanged(UUID, Int)
        case saveTapped
        case deleteTapped
        case deleteConfirmed
        case delegate(Delegate)

        public enum Delegate: Equatable {
            case saved(Alarm, isNew: Bool)
            case deleted(UUID)
        }
    }

    public init() {}

    public var body: some ReducerOf<Self> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding, .delegate:
                return .none

            case let .toneSelected(tone):
                state.alarm.tone = tone
                return .run { [volume = state.alarm.volume] _ in
                    await AlarmRinger.shared.preview(tone: tone, volume: volume)
                }

            case let .audioSelected(audio):
                state.alarm.audio = audio
                return .none

            case .previewTapped:
                return .run { [tone = state.alarm.tone, volume = state.alarm.volume] _ in
                    await AlarmRinger.shared.preview(tone: tone, volume: volume)
                }

            case let .intervalSelected(minutes):
                state.alarm.intervalMinutes = minutes
                return .none

            case let .weekdayToggled(day):
                if state.alarm.weekdays.contains(day) {
                    // At least one day must stay on.
                    if state.alarm.weekdays.count > 1 { state.alarm.weekdays.remove(day) }
                } else {
                    state.alarm.weekdays.insert(day)
                }
                return .none

            case .addWindowTapped:
                guard state.canAddWindow else {
                    state.toast = "最多 \(AlarmLimits.maxWindows) 个时间段"
                    return .none
                }
                // Start after the last window so the new one does not overlap it.
                let last = state.alarm.windows.map(\.endMinutes).max() ?? 8 * 60
                let start = min(last + 60, 22 * 60)
                state.alarm.windows.append(AlarmWindow(startMinutes: start, endMinutes: min(start + 60, 23 * 60 + 59)))
                return .none

            case let .removeWindow(id):
                // Keep at least one.
                if state.alarm.windows.count > 1 { state.alarm.windows.removeAll { $0.id == id } }
                return .none

            case let .windowStartChanged(id, minutes):
                guard let index = state.alarm.windows.firstIndex(where: { $0.id == id }) else { return .none }
                state.alarm.windows[index].startMinutes = minutes
                // Never past midnight and never before the start: pull the end along.
                if state.alarm.windows[index].endMinutes < minutes { state.alarm.windows[index].endMinutes = minutes }
                return .none

            case let .windowEndChanged(id, minutes):
                guard let index = state.alarm.windows.firstIndex(where: { $0.id == id }) else { return .none }
                state.alarm.windows[index].endMinutes = max(minutes, state.alarm.windows[index].startMinutes)
                return .none

            case .saveTapped:
                state.alarm.name = state.alarm.trimmedName
                guard state.canSave else {
                    state.toast = "请填名称，并检查时间段"
                    return .none
                }
                return .send(.delegate(.saved(state.alarm, isNew: state.isNew)))

            case .deleteTapped:
                state.isDeleteConfirmPresented = true
                return .none

            case .deleteConfirmed:
                return .send(.delegate(.deleted(state.alarm.id)))
            }
        }
    }
}

public struct AlarmEditView: View {
    @Perception.Bindable var store: StoreOf<AlarmEditFeature>
    @Environment(\.dismiss) private var dismiss

    public init(store: StoreOf<AlarmEditFeature>) {
        self.store = store
    }

    public var body: some View {
        WithPerceptionTracking {
            NavigationView {
                ScrollView {
                    VStack(spacing: 10) {
                        card { nameField }
                        card { toneList }
                        card { audioPicker }
                        card { volumeAndVibration }
                        card { intervalPicker }
                        card { windows }
                        card { weekdays }
                        summary
                        if !store.isNew {
                            Button("删除这个闹铃") { store.send(.deleteTapped) }
                                .font(.system(size: 15))
                                .foregroundColor(HTZColor.danger)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(HTZColor.card)
                                .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 40)
                }
                .scrollDismissesKeyboard(.interactively)
                .background(HTZColor.page.ignoresSafeArea())
                .navigationTitle(store.isNew ? "新建闹铃" : "编辑闹铃")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") { store.send(.saveTapped) }
                            .fontWeight(.semibold)
                            .disabled(!store.canSave)
                    }
                }
                .htzToast($store.toast)
                .htzConfirmSheet(
                    isPresented: $store.isDeleteConfirmPresented,
                    message: "要删除这个闹铃吗？"
                ) { store.send(.deleteConfirmed) }
                .sheet(isPresented: $store.isAudioPickerPresented) {
                    AlarmAudioPickerView(
                        selected: store.alarm.audio,
                        onSelect: { store.send(.audioSelected($0)) },
                        onClear: { store.send(.audioSelected(nil)) }
                    )
                }
            }
            .navigationViewStyle(.stack)
            .onDisappear { AlarmRinger.shared.stop() }
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) { content() }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HTZColor.card)
            .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldTitle("名称")
            TextField("例如：打坐结束", text: $store.alarm.name)
                .font(.system(size: 16))
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(HTZColor.page, in: RoundedRectangle(cornerRadius: HTZRadius.sm))
        }
    }

    private var toneList: some View {
        VStack(alignment: .leading, spacing: 4) {
            FieldTitle("铃声", range: "每次约 2 秒")
            ForEach(AlarmTone.allCases, id: \.self) { tone in
                Button { store.send(.toneSelected(tone)) } label: {
                    HStack {
                        Text(tone.title)
                            .font(.system(size: 15))
                            .foregroundColor(HTZColor.title)
                        Spacer()
                        if store.alarm.tone == tone {
                            Image(systemName: "checkmark").foregroundColor(HTZColor.statsAccent)
                        }
                    }
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var audioPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldTitle("关联专辑音频", range: "到点后自动播放")
            Button { store.isAudioPickerPresented = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "music.note")
                        .font(.system(size: 14))
                        .foregroundColor(store.alarm.audio == nil ? HTZColor.hint : HTZColor.statsAccent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.alarm.audio?.itemTitle ?? "不播放（仅响铃）")
                            .font(.system(size: 15))
                            .foregroundColor(store.alarm.audio == nil ? HTZColor.hint : HTZColor.title)
                            .lineLimit(1)
                        if let albumTitle = store.alarm.audio?.albumTitle, !albumTitle.isEmpty {
                            Text(albumTitle)
                                .font(.system(size: 12))
                                .foregroundColor(HTZColor.hint)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(HTZColor.hint)
                }
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Text("App 在前台时到点自动开始播放；在后台时点击通知进入 App 即刻播放。")
                .font(.system(size: 12))
                .foregroundColor(HTZColor.hint)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var volumeAndVibration: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                FieldTitle("音量")
                Spacer()
                Button("试听") { store.send(.previewTapped) }
                    .font(.system(size: 14))
                    .foregroundColor(HTZColor.statsAccent)
                    .buttonStyle(.plain)
            }
            HStack(spacing: 10) {
                Image(systemName: "speaker.fill").font(.system(size: 12)).foregroundColor(HTZColor.hint)
                Slider(value: $store.alarm.volume, in: AlarmLimits.volumeRange)
                    .tint(HTZColor.statsAccent)
                Image(systemName: "speaker.wave.3.fill").font(.system(size: 12)).foregroundColor(HTZColor.hint)
            }
            Toggle("响铃时震动", isOn: $store.alarm.vibrates)
                .font(.system(size: 15))
                .foregroundColor(HTZColor.title)
                .tint(HTZColor.switchOn)
            Text("这里的音量不随手机的媒体音量。App 在后台时，铃声由系统播放：音量按轻、中、响三档取最接近的一档，震动由手机的「铃声与触感」设置决定。")
                .font(.system(size: 12))
                .foregroundColor(HTZColor.hint)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var intervalPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            FieldTitle("间隔", range: "时间段内，按这个间隔重复")
            HStack(spacing: 8) {
                ForEach(AlarmLimits.intervals, id: \.self) { minutes in
                    let selected = store.alarm.intervalMinutes == minutes
                    Button {
                        store.send(.intervalSelected(minutes))
                    } label: {
                        Text(minutes >= 60 ? "\(minutes / 60) 小时" : "\(minutes) 分")
                            .font(.system(size: 14, weight: selected ? .semibold : .regular))
                            .foregroundColor(selected ? .white : HTZColor.title)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(
                                RoundedRectangle(cornerRadius: HTZRadius.sm, style: .continuous)
                                    .fill(selected ? HTZColor.statsAccent : HTZColor.page)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var windows: some View {
        VStack(alignment: .leading, spacing: 12) {
            FieldTitle("时间段", range: "最多 \(AlarmLimits.maxWindows) 个，不跨天")
            ForEach(store.alarm.windows) { window in
                HStack(spacing: 8) {
                    timePicker(window.startMinutes) { store.send(.windowStartChanged(window.id, $0)) }
                    Text("到").font(.system(size: 14)).foregroundColor(HTZColor.hint)
                    timePicker(window.endMinutes) { store.send(.windowEndChanged(window.id, $0)) }
                    Spacer()
                    if store.alarm.windows.count > 1 {
                        Button {
                            store.send(.removeWindow(window.id))
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .font(.system(size: 20))
                                .foregroundColor(HTZColor.stroke)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if store.canAddWindow {
                Button {
                    store.send(.addWindowTapped)
                } label: {
                    Label("添加时间段", systemImage: "plus.circle")
                        .font(.system(size: 14))
                        .foregroundColor(HTZColor.statsAccent)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func timePicker(_ minutes: Int, onChange: @escaping (Int) -> Void) -> some View {
        DatePicker(
            "",
            selection: Binding(
                get: { ReminderSettingsView.date(fromMinutes: minutes) },
                set: { onChange(ReminderSettingsView.minutes(from: $0)) }
            ),
            displayedComponents: .hourAndMinute
        )
        .labelsHidden()
    }

    private var weekdays: some View {
        VStack(alignment: .leading, spacing: 10) {
            FieldTitle("哪几天响")
            HStack(spacing: 6) {
                ForEach(Array(["日", "一", "二", "三", "四", "五", "六"].enumerated()), id: \.offset) { index, name in
                    let day = index + 1
                    let selected = store.alarm.weekdays.contains(day)
                    Button {
                        store.send(.weekdayToggled(day))
                    } label: {
                        Text(name)
                            .font(.system(size: 14, weight: selected ? .semibold : .regular))
                            .foregroundColor(selected ? .white : HTZColor.title)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(Circle().fill(selected ? HTZColor.statsAccent : HTZColor.page))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var summary: some View {
        Text("\(store.alarm.weekdaysText)，每天响 \(AlarmScheduler.timesPerDay(store.alarm)) 次。每次响铃 2 秒，随时可以关掉。")
            .font(.system(size: 12))
            .foregroundColor(HTZColor.hint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }
}

// MARK: - List

@Reducer
public struct AlarmListFeature {
    @ObservableState
    public struct State: Equatable {
        public var alarms: [Alarm] = []
        public var report = AlarmScheduleReport()
        public var isNotificationDenied = false
        @Presents public var editor: AlarmEditFeature.State?
        public var toast: String?

        public init() {}

        var canAdd: Bool { alarms.count < AlarmLimits.maxAlarms }
    }

    public enum Action: BindableAction, Equatable {
        case binding(BindingAction<State>)
        case onAppear
        case loaded([Alarm])
        case reportLoaded(AlarmScheduleReport)
        case addTapped
        case editTapped(Alarm)
        case toggled(UUID, Bool)
        case enableResult(UUID, Bool)
        case delete(UUID)
        case openSettingsTapped
        case editor(PresentationAction<AlarmEditFeature.Action>)
    }

    @Dependency(\.alarmStore) var store
    @Dependency(\.alarmClient) var client
    @Dependency(\.reminders) var reminders

    public init() {}

    public var body: some ReducerOf<Self> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding:
                return .none

            case .onAppear:
                return .merge(
                    .send(.loaded(store.all())),
                    reschedule()
                )

            case let .loaded(alarms):
                state.alarms = alarms
                return .none

            case let .reportLoaded(report):
                state.report = report
                state.isNotificationDenied = !report.isAuthorized && state.alarms.contains(where: \.isOn)
                return .none

            case .addTapped:
                guard state.canAdd else {
                    state.toast = "最多 \(AlarmLimits.maxAlarms) 个闹铃"
                    return .none
                }
                state.editor = .new(existing: state.alarms)
                return .none

            case let .editTapped(alarm):
                state.editor = AlarmEditFeature.State(alarm: alarm, isNew: false)
                return .none

            case let .toggled(id, on):
                guard let alarm = state.alarms.first(where: { $0.id == id }) else { return .none }
                if !on {
                    var next = alarm
                    next.isOn = false
                    store.replace(next)
                    return .merge(.send(.loaded(store.all())), reschedule())
                }
                // Turning one on: ask for notification permission the first time.
                return .run { send in
                    var status = await reminders.authorization()
                    if status == .notDetermined {
                        _ = await reminders.requestAuthorization()
                        status = await reminders.authorization()
                    }
                    await send(.enableResult(id, status == .allowed))
                }

            case let .enableResult(id, allowed):
                guard var alarm = state.alarms.first(where: { $0.id == id }) else { return .none }
                if allowed {
                    alarm.isOn = true
                    store.replace(alarm)
                } else {
                    state.toast = "通知没有开启，闹铃到点不会提醒"
                }
                return .merge(.send(.loaded(store.all())), reschedule())

            case let .delete(id):
                store.remove(id)
                return .merge(.send(.loaded(store.all())), reschedule())

            case .openSettingsTapped:
                return .run { _ in
                    await MainActor.run {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }

            case let .editor(.presented(.delegate(.saved(alarm, isNew)))):
                if isNew { store.add(alarm) } else { store.replace(alarm) }
                state.editor = nil
                return .merge(.send(.loaded(store.all())), enableAfterSave(alarm), reschedule())

            case let .editor(.presented(.delegate(.deleted(id)))):
                store.remove(id)
                state.editor = nil
                return .merge(.send(.loaded(store.all())), reschedule())

            case .editor:
                return .none
            }
        }
        .ifLet(\.$editor, action: \.editor) { AlarmEditFeature() }
    }

    private func reschedule() -> Effect<Action> {
        .run { send in await send(.reportLoaded(await client.reschedule())) }
    }

    /// A saved alarm that is on needs notification permission too.
    private func enableAfterSave(_ alarm: Alarm) -> Effect<Action> {
        guard alarm.isOn else { return .none }
        return .run { _ in
            if await reminders.authorization() == .notDetermined {
                _ = await reminders.requestAuthorization()
            }
        }
    }
}

public struct AlarmListView: View {
    @Perception.Bindable var store: StoreOf<AlarmListFeature>

    public init(store: StoreOf<AlarmListFeature>) {
        self.store = store
    }

    public var body: some View {
        WithPerceptionTracking {
            ScrollView {
                VStack(spacing: 10) {
                    if store.isNotificationDenied { deniedNotice }
                    if store.alarms.isEmpty { empty } else { list }
                    footnote
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 40)
            }
            .htzPage("闹钟") {
                Button { store.send(.addTapped) } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("新建闹铃")
            }
            .htzToast($store.toast)
            .onAppear { store.send(.onAppear) }
            .sheet(item: $store.scope(state: \.editor, action: \.editor)) { editor in
                AlarmEditView(store: editor)
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "alarm")
                .font(.system(size: 30))
                .foregroundColor(HTZColor.stroke)
            Text("还没有闹铃")
                .font(.system(size: 15))
                .foregroundColor(HTZColor.secondary)
            Text("可以给宽两秒、放松、打坐结束各设一个。最多 \(AlarmLimits.maxAlarms) 个，可以同时开着。")
                .font(.system(size: 13))
                .foregroundColor(HTZColor.hint)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
            Button("新建闹铃") { store.send(.addTapped) }
                .buttonStyle(HTZPillButtonStyle())
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .padding(.horizontal, 24)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(Array(store.alarms.enumerated()), id: \.element.id) { index, alarm in
                if index > 0 { HTZDivider() }
                HStack(spacing: 12) {
                    Button { store.send(.editTapped(alarm)) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(alarm.trimmedName)
                                .font(.system(size: 16, weight: .medium))
                                .foregroundColor(alarm.isOn ? HTZColor.title : HTZColor.hint)
                            Text(alarm.windowsText)
                                .font(.system(size: 14))
                                .foregroundColor(alarm.isOn ? HTZColor.secondary : HTZColor.hint)
                                .lineLimit(2)
                            Text(
                                [alarm.weekdaysText, alarm.intervalText, alarm.tone.title, alarm.audio?.itemTitle]
                                    .compactMap { $0 }
                                    .joined(separator: " · ")
                            )
                                .font(.system(size: 12))
                                .foregroundColor(HTZColor.hint)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Toggle("", isOn: Binding(
                        get: { alarm.isOn },
                        set: { store.send(.toggled(alarm.id, $0)) }
                    ))
                    .labelsHidden()
                    .tint(HTZColor.switchOn)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .contextMenu {
                    Button(role: .destructive) { store.send(.delete(alarm.id)) } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
            }
        }
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    private var deniedNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("通知没有开启，闹铃到点不会在后台响。")
                .font(.system(size: 14))
                .foregroundColor(HTZColor.title)
            Button("去系统设置打开") { store.send(.openSettingsTapped) }
                .font(.system(size: 14))
                .foregroundColor(HTZColor.statsAccent)
                .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(HTZColor.warm.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    private var footnote: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let last = store.report.truncatedAfter {
                Text("闹铃很密，目前排到 \(Self.timeText(last))。打开 App 时会自动续排。")
                    .foregroundColor(HTZColor.secondary)
            }
            Text("每次响铃 2 秒，到点时 App 里会出现「关闭」。App 在后台时由系统播放铃声，请保持通知开启。")
        }
        .font(.system(size: 12))
        .foregroundColor(HTZColor.hint)
        .lineSpacing(3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    static func timeText(_ date: Date) -> String {
        let parts = NoteCalendar.calendar.dateComponents([.month, .day, .hour, .minute], from: date)
        return String(format: "%d月%d日 %02d:%02d", parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0)
    }
}
