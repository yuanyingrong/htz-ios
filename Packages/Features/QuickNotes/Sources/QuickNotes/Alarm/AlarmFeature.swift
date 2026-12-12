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
        /// 默认是最常用的：每天一个时刻、响一次。
        public static func new(existing: [Alarm]) -> State {
            var number = existing.count + 1
            while existing.contains(where: { $0.trimmedName == "闹铃 \(number)" }) { number += 1 }
            let alarm = Alarm(
                name: "闹铃 \(number)",
                mode: .once,
                windows: [AlarmWindow(startMinutes: 9 * 60, endMinutes: 9 * 60)]
            )
            return State(alarm: alarm, isNew: true)
        }

        var canAddWindow: Bool { alarm.windows.count < AlarmLimits.maxWindows }
        var canSave: Bool { alarm.isValid }
    }

    public enum Action: BindableAction, Equatable {
        case binding(BindingAction<State>)
        case modeSelected(AlarmMode)
        case toneSelected(AlarmTone?)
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

            case let .modeSelected(mode):
                guard state.alarm.mode != mode else { return .none }
                state.alarm.mode = mode
                if mode == .once {
                    // 每个时间段收成一个时刻（取开始）。
                    state.alarm.windows = state.alarm.windows.map {
                        AlarmWindow(id: $0.id, startMinutes: $0.startMinutes, endMinutes: $0.startMinutes)
                    }
                } else {
                    // 时刻扩成一小时时间段，方便接着设循环。
                    state.alarm.windows = state.alarm.windows.map {
                        AlarmWindow(
                            id: $0.id,
                            startMinutes: $0.startMinutes,
                            endMinutes: min($0.startMinutes + 60, 23 * 60 + 59)
                        )
                    }
                }
                return .none

            case let .toneSelected(tone):
                state.alarm.tone = tone
                guard let tone else { return .none }
                return .run { [volume = state.alarm.volume] _ in
                    await AlarmRinger.shared.preview(tone: tone, volume: volume)
                }

            case let .audioSelected(audio):
                state.alarm.audio = audio
                return .none

            case .previewTapped:
                guard let tone = state.alarm.tone else { return .none }
                return .run { [volume = state.alarm.volume] _ in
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
                    state.toast = state.alarm.mode == .once
                        ? "最多 \(AlarmLimits.maxWindows) 个时刻"
                        : "最多 \(AlarmLimits.maxWindows) 个时间段"
                    return .none
                }
                let last = state.alarm.windows.map(\.endMinutes).max() ?? 8 * 60
                let start = min(last + 60, 22 * 60)
                if state.alarm.mode == .once {
                    state.alarm.windows.append(AlarmWindow(startMinutes: start, endMinutes: start))
                } else {
                    state.alarm.windows.append(AlarmWindow(startMinutes: start, endMinutes: min(start + 60, 23 * 60 + 59)))
                }
                return .none

            case let .removeWindow(id):
                // Keep at least one.
                if state.alarm.windows.count > 1 { state.alarm.windows.removeAll { $0.id == id } }
                return .none

            case let .windowStartChanged(id, minutes):
                guard let index = state.alarm.windows.firstIndex(where: { $0.id == id }) else { return .none }
                state.alarm.windows[index].startMinutes = minutes
                if state.alarm.mode == .once {
                    state.alarm.windows[index].endMinutes = minutes
                } else if state.alarm.windows[index].endMinutes < minutes {
                    state.alarm.windows[index].endMinutes = minutes
                }
                return .none

            case let .windowEndChanged(id, minutes):
                guard state.alarm.mode == .interval else { return .none }
                guard let index = state.alarm.windows.firstIndex(where: { $0.id == id }) else { return .none }
                state.alarm.windows[index].endMinutes = max(minutes, state.alarm.windows[index].startMinutes)
                return .none

            case .saveTapped:
                state.alarm.name = state.alarm.trimmedName
                if state.alarm.mode == .once {
                    state.alarm.windows = state.alarm.windows.map {
                        AlarmWindow(id: $0.id, startMinutes: $0.startMinutes, endMinutes: $0.startMinutes)
                    }
                }
                guard state.canSave else {
                    state.toast = state.alarm.mode == .once ? "请填名称，并检查时刻" : "请填名称，并检查时间段"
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

// MARK: - Editor view

private extension View {
    /// White rounded block the editor groups its rows in.
    func alarmCard() -> some View {
        self
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HTZColor.card)
            .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }
}

private func intervalTitle(_ minutes: Int) -> String {
    minutes >= 60 ? "\(minutes / 60) 小时" : "\(minutes) 分钟"
}

/// 主页面只放最常改的：响法、时间、星期，再加名称和「声音」两行；
/// 铃声、音量、震动、关联专辑都收进「声音」二级页。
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
                        modePicker.alarmCard()
                        timeSection.alarmCard()
                        weekdays.alarmCard()
                        detailRows.alarmCard()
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
            }
            .navigationViewStyle(.stack)
            .onDisappear { AlarmRinger.shared.stop() }
        }
    }

    // MARK: 响法

    private var modePicker: some View {
        HStack(spacing: 8) {
            ForEach(AlarmMode.allCases, id: \.self) { mode in
                let selected = store.alarm.mode == mode
                Button { store.send(.modeSelected(mode)) } label: {
                    Text(mode.pickerTitle)
                        .font(.system(size: 15, weight: selected ? .semibold : .regular))
                        .foregroundColor(selected ? .white : HTZColor.title)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(
                            RoundedRectangle(cornerRadius: HTZRadius.sm, style: .continuous)
                                .fill(selected ? HTZColor.statsAccent : HTZColor.page)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: 时间

    @ViewBuilder
    private var timeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if store.alarm.mode == .once {
                if store.alarm.windows.count == 1, let window = store.alarm.windows.first {
                    // 最常见的情形：一个时刻，像系统闹钟那样直接滚轮选。
                    DatePicker(
                        "",
                        selection: Binding(
                            get: { ReminderSettingsView.date(fromMinutes: window.startMinutes) },
                            set: { store.send(.windowStartChanged(window.id, ReminderSettingsView.minutes(from: $0))) }
                        ),
                        displayedComponents: .hourAndMinute
                    )
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                    .frame(height: 140)
                    .clipped()
                } else {
                    FieldTitle("时刻")
                    ForEach(store.alarm.windows) { window in
                        HStack(spacing: 8) {
                            timePicker(window.startMinutes) { store.send(.windowStartChanged(window.id, $0)) }
                            Spacer()
                            removeButton(window.id)
                        }
                    }
                }
                addWindowButton("添加时刻")
            } else {
                FieldTitle("时间段", range: "不跨天")
                ForEach(store.alarm.windows) { window in
                    HStack(spacing: 8) {
                        timePicker(window.startMinutes) { store.send(.windowStartChanged(window.id, $0)) }
                        Text("到").font(.system(size: 14)).foregroundColor(HTZColor.hint)
                        timePicker(window.endMinutes) { store.send(.windowEndChanged(window.id, $0)) }
                        Spacer()
                        removeButton(window.id)
                    }
                }
                addWindowButton("添加时间段")
                HTZDivider()
                intervalRow
            }
        }
    }

    private var intervalRow: some View {
        Menu {
            ForEach(AlarmLimits.intervals, id: \.self) { minutes in
                Button {
                    store.send(.intervalSelected(minutes))
                } label: {
                    if store.alarm.intervalMinutes == minutes {
                        Label("每 \(intervalTitle(minutes))", systemImage: "checkmark")
                    } else {
                        Text("每 \(intervalTitle(minutes))")
                    }
                }
            }
        } label: {
            HStack {
                Text("间隔")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(HTZColor.title)
                Spacer()
                Text(store.alarm.intervalText)
                    .font(.system(size: 15))
                    .foregroundColor(HTZColor.secondary)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(HTZColor.hint)
            }
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
    }

    @ViewBuilder
    private func removeButton(_ id: UUID) -> some View {
        if store.alarm.windows.count > 1 {
            Button {
                store.send(.removeWindow(id))
            } label: {
                Image(systemName: "minus.circle.fill")
                    .font(.system(size: 20))
                    .foregroundColor(HTZColor.stroke)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func addWindowButton(_ title: String) -> some View {
        if store.canAddWindow {
            Button {
                store.send(.addWindowTapped)
            } label: {
                Label(title, systemImage: "plus.circle")
                    .font(.system(size: 14))
                    .foregroundColor(HTZColor.statsAccent)
            }
            .buttonStyle(.plain)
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

    // MARK: 星期

    private var weekdays: some View {
        VStack(alignment: .leading, spacing: 10) {
            FieldTitle("重复")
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

    // MARK: 名称与声音

    private var detailRows: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("名称")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(HTZColor.title)
                TextField("例如：打坐结束", text: $store.alarm.name)
                    .font(.system(size: 15))
                    .multilineTextAlignment(.trailing)
            }
            .frame(minHeight: 44)
            HTZDivider()
            NavigationLink {
                AlarmSoundView(store: store)
            } label: {
                HStack(spacing: 8) {
                    Text("声音")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(HTZColor.title)
                    Spacer()
                    Text(soundSummary)
                        .font(.system(size: 15))
                        .foregroundColor(HTZColor.secondary)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(HTZColor.hint)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var soundSummary: String {
        var parts = [store.alarm.toneText]
        if let title = store.alarm.audio?.itemTitle, !title.isEmpty { parts.append(title) }
        return parts.joined(separator: " · ")
    }

    // MARK: 摘要

    /// 一句话说清这个闹铃会怎么响，代替原来每张卡片下面的说明。
    private var summary: some View {
        let alarm = store.alarm
        let text: String
        if alarm.mode == .once {
            text = "\(alarm.weekdaysText) \(alarm.windowsText)\(alarm.windows.count > 1 ? " 各" : " ")响一次。"
        } else {
            let times = AlarmScheduler.timesPerDay(alarm)
            text = "\(alarm.weekdaysText) \(alarm.windowsText)，\(alarm.intervalText)响一次（一天 \(times) 次）。"
        }
        return Text(text)
            .font(.system(size: 13))
            .foregroundColor(HTZColor.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }
}

// MARK: - Sound page

/// 铃声、音量、震动、关联专辑：不常改，放在二级页。
struct AlarmSoundView: View {
    @Perception.Bindable var store: StoreOf<AlarmEditFeature>

    var body: some View {
        WithPerceptionTracking {
            ScrollView {
                VStack(spacing: 10) {
                    toneList.alarmCard()
                    if store.alarm.tone != nil { volume.alarmCard() }
                    vibration.alarmCard()
                    audioPicker.alarmCard()
                    Text("不选铃声时，到点只发通知。关联专辑后，App 在前台到点自动播放，在后台点通知进入 App 即播放。后台铃声的音量按轻、中、响三档取最接近的一档。")
                        .font(.system(size: 12))
                        .foregroundColor(HTZColor.hint)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 40)
            }
            .background(HTZColor.page.ignoresSafeArea())
            .navigationTitle("声音")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $store.isAudioPickerPresented) {
                AlarmAudioPickerView(
                    selected: store.alarm.audio,
                    onSelect: { store.send(.audioSelected($0)) },
                    onClear: { store.send(.audioSelected(nil)) }
                )
            }
            .onDisappear { AlarmRinger.shared.stop() }
        }
    }

    private func toneRow(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 15))
                    .foregroundColor(HTZColor.title)
                Spacer()
                if selected {
                    Image(systemName: "checkmark").foregroundColor(HTZColor.statsAccent)
                }
            }
            .frame(minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var toneList: some View {
        VStack(alignment: .leading, spacing: 0) {
            FieldTitle("铃声", range: store.alarm.tone == nil ? nil : "每次约 2 秒")
                .padding(.bottom, 4)
            toneRow("不响铃", selected: store.alarm.tone == nil) { store.send(.toneSelected(nil)) }
            ForEach(AlarmTone.allCases, id: \.self) { tone in
                HTZDivider()
                toneRow(tone.title, selected: store.alarm.tone == tone) { store.send(.toneSelected(tone)) }
            }
        }
    }

    private var volume: some View {
        VStack(alignment: .leading, spacing: 10) {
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
        }
    }

    private var vibration: some View {
        Toggle(store.alarm.tone == nil ? "到点时震动" : "响铃时震动", isOn: $store.alarm.vibrates)
            .font(.system(size: 15))
            .foregroundColor(HTZColor.title)
            .tint(HTZColor.switchOn)
            .frame(minHeight: 36)
    }

    private var audioPicker: some View {
        Button { store.isAudioPickerPresented = true } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("关联专辑音频")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(HTZColor.title)
                    if let albumTitle = store.alarm.audio?.albumTitle, !albumTitle.isEmpty {
                        Text(albumTitle)
                            .font(.system(size: 12))
                            .foregroundColor(HTZColor.hint)
                            .lineLimit(1)
                    }
                }
                Spacer()
                Text(store.alarm.audio?.itemTitle ?? "不播放")
                    .font(.system(size: 15))
                    .foregroundColor(store.alarm.audio == nil ? HTZColor.hint : HTZColor.secondary)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(HTZColor.hint)
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - List

/// 空状态里给的几个常用闹铃：点一下带着设置进编辑页，时间可以再改。
public enum AlarmPreset: String, Equatable, CaseIterable, Sendable {
    case sitEnd, hourly, bedtime

    public var title: String {
        switch self {
        case .sitEnd: return "打坐结束"
        case .hourly: return "每小时提醒"
        case .bedtime: return "睡前提醒"
        }
    }

    public func makeAlarm() -> Alarm {
        switch self {
        case .sitEnd:
            return Alarm(name: title, mode: .once, windows: [AlarmWindow(startMinutes: 7 * 60, endMinutes: 7 * 60)])
        case .hourly:
            return Alarm(name: title, mode: .interval, intervalMinutes: 60,
                         windows: [AlarmWindow(startMinutes: 9 * 60, endMinutes: 18 * 60)])
        case .bedtime:
            return Alarm(name: title, mode: .once, windows: [AlarmWindow(startMinutes: 20 * 60 + 30, endMinutes: 20 * 60 + 30)])
        }
    }

    public var detail: String {
        let alarm = makeAlarm()
        let base = "\(alarm.weekdaysText) \(alarm.windowsText)"
        return alarm.mode == .interval ? "\(base)，\(alarm.intervalText)" : base
    }
}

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
        case presetTapped(AlarmPreset)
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

            case let .presetTapped(preset):
                guard state.canAdd else {
                    state.toast = "最多 \(AlarmLimits.maxAlarms) 个闹铃"
                    return .none
                }
                state.editor = AlarmEditFeature.State(alarm: preset.makeAlarm(), isNew: true)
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
            Group {
                if store.alarms.isEmpty { emptyPage } else { list }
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

    // MARK: 空状态：常用的几个一点就带出来

    private var emptyPage: some View {
        ScrollView {
            VStack(spacing: 10) {
                if store.isNotificationDenied { deniedNotice }
                VStack(spacing: 0) {
                    VStack(spacing: 8) {
                        Image(systemName: "alarm")
                            .font(.system(size: 30))
                            .foregroundColor(HTZColor.stroke)
                        Text("还没有闹铃")
                            .font(.system(size: 15))
                            .foregroundColor(HTZColor.secondary)
                        Text("从常用的开始，时间可以再改。")
                            .font(.system(size: 13))
                            .foregroundColor(HTZColor.hint)
                    }
                    .padding(.vertical, 24)
                    ForEach(AlarmPreset.allCases, id: \.self) { preset in
                        HTZDivider()
                        Button { store.send(.presetTapped(preset)) } label: {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(preset.title)
                                        .font(.system(size: 16, weight: .medium))
                                        .foregroundColor(HTZColor.title)
                                    Text(preset.detail)
                                        .font(.system(size: 13))
                                        .foregroundColor(HTZColor.hint)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(HTZColor.hint)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .background(HTZColor.card)
                .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
                Button("自己设置") { store.send(.addTapped) }
                    .buttonStyle(HTZPillButtonStyle())
                    .padding(.top, 6)
                footnote
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 40)
        }
    }

    // MARK: 列表：左滑删除

    private var list: some View {
        List {
            if store.isNotificationDenied {
                deniedNotice
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 4, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            Section {
                ForEach(store.alarms) { alarm in
                    row(alarm)
                        .listRowBackground(HTZColor.card)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("删除", role: .destructive) { store.send(.delete(alarm.id)) }
                        }
                }
            }
            footnote
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 24, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    private func row(_ alarm: Alarm) -> some View {
        let multi = alarm.windows.count > 1 || alarm.mode == .interval
        return HStack(spacing: 12) {
            Button { store.send(.editTapped(alarm)) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(alarm.windowsText)
                        .font(.system(size: multi ? 20 : 30, weight: .light))
                        .monospacedDigit()
                        .foregroundColor(alarm.isOn ? HTZColor.title : HTZColor.hint)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                    Text(
                        [alarm.trimmedName, alarm.weekdaysText, alarm.mode == .interval ? alarm.intervalText : nil]
                            .compactMap { $0 }
                            .joined(separator: " · ")
                    )
                    .font(.system(size: 13))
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
        .padding(.vertical, 6)
        .contextMenu {
            Button(role: .destructive) { store.send(.delete(alarm.id)) } label: {
                Label("删除", systemImage: "trash")
            }
        }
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
            Text("App 在后台时请保持通知开启。")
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
