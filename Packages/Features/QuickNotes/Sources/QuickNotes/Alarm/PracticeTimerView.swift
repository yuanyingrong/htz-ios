import ComposableArchitecture
import DesignSystem
import QuickNotesCore
import SwiftUI
import UserNotifications

/// 版式照着闹铃编辑页：白卡分组、时间用滚轮、铃声进二级页、下面一句话说清会怎么响。
struct PracticeTimerView: View {
    private enum Slot: Int, Identifiable {
        case middle, finish
        var id: Int { rawValue }
        var title: String { self == .middle ? "中途铃声" : "结束铃声" }
    }

    private static let presets = [15, 30, 60, 90, 120]

    @Environment(\.scenePhase) private var phase
    @Dependency(\.practiceStore) private var practiceStore
    @State private var owner = PracticeTimer.account
    @State private var timer = PracticeTimer.current
    @State private var now = Date()
    @State private var busy = false
    @State private var denied = false
    @State private var muted = false
    @State private var message: String?
    @State private var editingSound: Slot?
    @State private var confirmsEnd = false

    private var active: Bool { timer.isActive(at: now) }
    private var finished: Bool { timer.end != nil && !active }
    /// 静坐时让屏幕亮着：锁屏后只能靠通知，静音和专注模式下听不到。
    private var keepsAwake: Bool { phase == .active && timer.end != nil && active }
    private var time: String {
        let seconds = Int(ceil(timer.remaining(at: now)))
        return seconds >= 3600
            ? String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            : String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                if denied || muted {
                    AlarmNotice(text: denied ? "通知没有开启，开启后才能计时。" : "通知声音已关闭，锁屏后听不到铃声。") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }
                if active || finished {
                    countdown.alarmCard()
                } else {
                    duration.alarmCard()
                    reminders.alarmCard()
                }
                if !finished { summary }
                controls
                    .disabled(busy)
                    .padding(.top, 6)
                if !finished { footnote }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 40)
        }
        .htzToast($message)
        .htzConfirmSheet(isPresented: $confirmsEnd, message: "要结束这次计时吗？") {
            // 弹层开着时计时可能已经走完，走完了就留给「记入静坐」，不清掉。
            guard timer.end == nil || timer.isActive(at: Date()) else { return }
            change { $0.reset() }
        }
        .sheet(item: $editingSound) { slot in
            TimerSoundView(title: slot.title, sound: slot == .middle ? $timer.middle : $timer.finish)
        }
        .task(id: phase) {
            guard phase == .active else { return }
            owner = PracticeTimer.account
            timer = PracticeTimer.current
            now = Date()
            await permissions()
        }
        .task(id: phase == .active ? timer.end : nil) {
            guard phase == .active, let end = timer.end else { return }
            while !Task.isCancelled {
                now = Date()
                let remaining = end.timeIntervalSince(now)
                guard remaining > 0 else { break }
                let tick = remaining - ceil(remaining) + 1
                try? await Task.sleep(nanoseconds: UInt64((tick + 0.01) * 1_000_000_000))
            }
        }
        .onChange(of: timer) { value in
            if value.end == nil && value.paused == nil { value.save(for: owner) }
        }
        .onChange(of: keepsAwake) { UIApplication.shared.isIdleTimerDisabled = $0 }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = keepsAwake }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            AlarmRinger.shared.stopPreview()
        }
    }

    // MARK: 设置

    private var duration: some View {
        VStack(alignment: .leading, spacing: 10) {
            FieldTitle("时长")
            Picker("时长", selection: $timer.minutes) {
                ForEach(AlarmLimits.minuteRange, id: \.self) { Text("\($0) 分钟").tag($0) }
            }
            .pickerStyle(.wheel)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .frame(height: 140)
            .clipped()
            AlarmSegment(options: Self.presets, selected: timer.minutes, title: { "\($0)" }) { value in
                withAnimation { timer.minutes = value }
            }
        }
    }

    private var reminders: some View {
        VStack(spacing: 0) {
            MinuteMenu(title: "中途提醒", minutes: timer.interval, presets: [5, 10, 15, 20, 30, 60],
                       allowsOff: true, limit: timer.minutes - 1) { timer.interval = $0 }
            if timer.reminds {
                HTZDivider()
                soundRow(.middle, timer.middle)
            }
            HTZDivider()
            soundRow(.finish, timer.finish)
        }
    }

    private func soundRow(_ slot: Slot, _ sound: PracticeTimer.Sound) -> some View {
        AlarmDisclosureRow(title: slot.title, value: "\(sound.tone.title) \(sound.count) 声") {
            editingSound = slot
        }
    }

    // MARK: 倒计时

    private var countdown: some View {
        VStack(spacing: 8) {
            Text(finished ? "计时结束" : timer.paused != nil ? "已暂停" : "剩余时间")
                .htzFont(14)
                .foregroundColor(HTZColor.secondary)
            Text(finished ? "\(timer.minutes) 分钟" : time)
                .htzFont(52, weight: .light)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundColor(HTZColor.title)
            ProgressView(value: min(1, max(0, 1 - timer.remaining(at: now) / timer.duration)))
                .tint(HTZColor.statsAccent)
                .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
    }

    // MARK: 摘要、按钮、说明

    private var summaryText: String {
        if !timer.valid { return "一次计时最多安排 \(PracticeTimer.maxReminders) 次提醒（含结束铃），请调长间隔。" }
        var parts = ["计时 \(timer.minutes) 分钟"]
        if timer.reminds {
            parts.append("每 \(timer.interval) 分钟响 \(timer.middle.count) 声")
        } else if timer.interval > 0 {
            parts.append("时长不超过间隔，不做中途提醒")
        }
        parts.append("结束时响 \(timer.finish.count) 声")
        return parts.joined(separator: "，") + "。"
    }

    private var summary: some View {
        Text(summaryText)
            .htzFont(13)
            .foregroundColor(timer.valid ? HTZColor.secondary : HTZColor.danger)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }

    private var footnote: some View {
        Text("计时中本页保持屏幕常亮。锁屏或切到别处时靠通知提醒，静音和专注模式下可能听不到。")
            .htzFont(12)
            .foregroundColor(HTZColor.hint)
            .lineSpacing(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }

    @ViewBuilder private var controls: some View {
        if finished {
            Button(recordTitle) { recordSitting() }
                .buttonStyle(HTZPrimaryButtonStyle())
            AlarmCardButton(title: "不记录，完成", color: HTZColor.title) { change { $0.reset() } }
        } else {
            Button(active ? (timer.paused == nil ? "暂停" : "继续") : "开始计时") { toggle() }
                .buttonStyle(HTZPrimaryButtonStyle())
                .disabled(!timer.valid)
            if active {
                AlarmCardButton(title: "结束计时") { confirmsEnd = true }
            }
        }
    }

    private func toggle() {
        if active && timer.paused == nil {
            change { $0.pause(at: Date()) }
            return
        }
        busy = true
        Task {
            if await ReminderClient.liveValue.authorization() == .notDetermined {
                _ = await ReminderClient.liveValue.requestAuthorization()
            }
            await permissions()
            if denied { busy = false }
            else { change { $0.start(at: Date()) } }
        }
    }

    private var recordTitle: String {
        guard let end = timer.end, !NoteCalendar.isSameDay(end, Date()) else {
            return "记入今天静坐 \(timer.minutes) 分钟"
        }
        let parts = Calendar.current.dateComponents([.month, .day], from: end)
        return "记入 \(parts.month ?? 0)月\(parts.day ?? 0)日静坐 \(timer.minutes) 分钟"
    }

    private func recordSitting() {
        guard owner == PracticeTimer.account else { return }
        timer.recordSitting(in: practiceStore)
        change { $0.reset() }
        message = "已记入静坐"
    }

    private func permissions() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        denied = settings.authorizationStatus == .denied
        muted = settings.soundSetting == .disabled && settings.authorizationStatus != .notDetermined
    }

    private func change(_ update: (inout PracticeTimer) -> Void) {
        guard owner == PracticeTimer.account else { busy = false; return }
        AlarmRinger.shared.stopPreview()
        AlarmRinger.shared.stopTimer(timer.id)
        update(&timer)
        now = Date()
        timer.save(for: owner)
        let session = timer.id
        busy = true
        Task {
            defer { busy = false }
            let report = await AlarmClient.liveValue.reschedule()
            guard owner == PracticeTimer.account, session == PracticeTimer.current.id else { return }
            if timer.end != nil && (!report.isAuthorized || !report.timerReady) {
                timer.pause(at: Date())
                timer.save(for: owner)
                _ = await AlarmClient.liveValue.reschedule()
                message = "提醒未能安排，计时已暂停，请检查通知设置"
            }
        }
    }
}

/// 和闹铃的「声音」页同一套：列表打勾、点一下就试听，下面是次数和音量。
private struct TimerSoundView: View {
    let title: String
    @Binding var sound: PracticeTimer.Sound
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 10) {
                    AlarmToneList(selected: sound.tone, allowsSilence: false) { tone in
                        guard let tone else { return }
                        sound.tone = tone
                        preview()
                    }
                    .alarmCard()
                    VStack(alignment: .leading, spacing: 10) {
                        RingCountPicker(count: $sound.count)
                        HTZDivider()
                        AlarmVolumeControl(volume: $sound.volume) { preview() }
                    }
                    .alarmCard()
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 40)
            }
            .background(HTZColor.page.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .navigationViewStyle(.stack)
        .onDisappear { AlarmRinger.shared.stopPreview() }
    }

    private func preview() {
        AlarmRinger.shared.preview(tone: sound.tone, volume: sound.volume, count: sound.count,
                                   ignoresSilentSwitch: true)
    }
}
