import ComposableArchitecture
import DesignSystem
import QuickNotesCore
import SwiftUI
import UIKit

/// 养气功课 · 今日: seven items, 100 points. 宽两秒 comes from the 宽两秒 records, the rest is filled in here.
@Reducer
public struct PracticeFeature {
    public enum MinutesField: Equatable, Sendable {
        case zuoFirst, zuoSecond, zhanFirst, zhanSecond, classic, move
    }

    public enum Meal: Equatable, Sendable {
        case breakfast, lunch, dinner
    }

    @ObservableState
    public struct State: Equatable {
        public var day = PracticeDay(dayStart: Date())
        public var waitCount = 0
        public var waitGoal = WaitStage.wide.dailyGoal
        public var waitStage: WaitStage = .wide
        /// Minutes listened in the app today (a hint for 经典 · 学习); nil when unknown.
        public var listenMinutes: Int?
        public var isAutoSyncEnabled = false
        /// 来自 `CheckInSyncCenter` 的进度文案；关着同步时清掉。
        public var syncStatusText: String?
        public var reminder = ReminderSettingsFeature.State(module: .practice)

        public init() {}

        public var record: DayRecord { day.record(kuanCount: waitCount, kuanGoal: waitGoal) }
        public var breakdown: ScoreBreakdown { record.breakdown }
    }

    public enum Action: Equatable {
        case onAppear
        case loaded(day: PracticeDay, waitCount: Int, waitGoal: Int, waitStage: WaitStage, listenMinutes: Int?, autoSync: Bool)
        case sleepFilled
        case sleepPicked(Date)
        case sleepCleared
        case wakeFilled
        case wakePicked(Date)
        case wakeCleared
        case minutesChanged(MinutesField, Double)
        case mealChanged(Meal, MealFullness)
        case snacksToggled
        case additivesToggled
        case fillListenTapped
        case classicReadTitleChanged(String)
        case reflectionChanged(String)
        case syncStatusChanged(CheckInSyncUIStatus)
        case reminder(ReminderSettingsFeature.Action)
    }

    private enum CancelID { case observeSync }

    @Dependency(\.practiceStore) var store
    @Dependency(\.waitStore) var waitStore
    @Dependency(\.listenTime) var listenTime
    @Dependency(\.practiceCheckIn) var checkIn
    @Dependency(\.date.now) var now

    public init() {}

    public var body: some ReducerOf<Self> {
        Scope(state: \.reminder, action: \.reminder) { ReminderSettingsFeature() }
        Reduce { state, action in
            switch action {
            case .reminder:
                return .none

            case .onAppear:
                let key = NoteCalendar.dayKey(now)
                var day = store.all().first { $0.id == key } ?? PracticeDay(dayStart: now)
                let listened = listenTime.todayMinutes()
                let albums = listenTime.todayAlbumNames()
                var changed = false
                if let listened, listened > 0, Double(listened) != day.classicStudyMinutes {
                    day.classicStudyMinutes = Double(listened)
                    changed = true
                }
                if albums != day.classicStudyAlbumNames {
                    day.classicStudyAlbumNames = albums
                    changed = true
                }
                if changed {
                    store.upsert(day)
                }
                let stage = waitStore.stage() ?? .wide
                let wait = PracticeLogic.wait(
                    for: now,
                    entries: waitStore.all(),
                    currentStage: stage,
                    now: now
                )
                let autoSync = checkIn.isAutoSyncEnabled()
                // 只存盘；发十年持志交给 CheckInSyncCenter（存盘时 kick，1 秒合并）。
                // 页面只听它的进度通知，更新那一行小字。
                return .merge(
                    .send(.loaded(
                        day: day,
                        waitCount: wait.count,
                        waitGoal: wait.goal,
                        waitStage: stage,
                        listenMinutes: listened,
                        autoSync: autoSync
                    )),
                    .run { send in
                        let notes = NotificationCenter.default.notifications(named: CheckInSyncCenter.statusDidChange)
                        for await note in notes {
                            guard let status = CheckInSyncCenter.status(from: note) else { continue }
                            await send(.syncStatusChanged(status))
                        }
                    }
                    .cancellable(id: CancelID.observeSync, cancelInFlight: true)
                )

            case let .loaded(day, waitCount, waitGoal, waitStage, listenMinutes, autoSync):
                state.day = day
                state.waitCount = waitCount
                state.waitGoal = waitGoal
                state.waitStage = waitStage
                state.listenMinutes = listenMinutes
                state.isAutoSyncEnabled = autoSync
                // 关着时清掉上次的成功/失败文案，避免和「同步已关闭」打架。
                if !autoSync {
                    state.syncStatusText = nil
                }
                return .none

            case .sleepFilled:
                return change(&state) { $0.sleepAt = RestClock.defaultSleep(for: $0.dayStart) }
            case let .sleepPicked(picked):
                return change(&state) { $0.sleepAt = RestClock.normalizedSleep(dayStart: $0.dayStart, picked: picked) }
            case .sleepCleared:
                return change(&state) { $0.sleepAt = nil }
            case .wakeFilled:
                return change(&state) { $0.wakeAt = RestClock.defaultWake(for: $0.dayStart) }
            case let .wakePicked(picked):
                return change(&state) { $0.wakeAt = RestClock.normalizedWake(dayStart: $0.dayStart, picked: picked) }
            case .wakeCleared:
                return change(&state) { $0.wakeAt = nil }

            case let .minutesChanged(field, value):
                let minutes = max(0, value)
                return change(&state) {
                    switch field {
                    case .zuoFirst:
                        $0.zuoFirstMinutes = minutes
                        $0.touch(.zuo)
                    case .zuoSecond:
                        $0.zuoSecondMinutes = minutes
                        $0.touch(.zuo)
                    case .zhanFirst:
                        $0.zhanFirstMinutes = minutes
                        $0.touch(.zhan)
                    case .zhanSecond:
                        $0.zhanSecondMinutes = minutes
                        $0.touch(.zhan)
                    case .classic:
                        $0.classicMinutes = minutes
                        $0.touch(.classic)
                    case .move:
                        $0.moveMinutes = minutes
                        $0.touch(.move)
                    }
                }

            case let .mealChanged(meal, fullness):
                return change(&state) {
                    switch meal {
                    case .breakfast: $0.breakfast = fullness
                    case .lunch: $0.lunch = fullness
                    case .dinner: $0.dinner = fullness
                    }
                }

            case .snacksToggled:
                return change(&state) { $0.noSnacks.toggle() }
            case .additivesToggled:
                return change(&state) { $0.noAdditives.toggle() }

            case .fillListenTapped:
                guard let minutes = state.listenMinutes, minutes > 0 else { return .none }
                return change(&state) {
                    $0.classicMinutes = max($0.classicMinutes, Double(minutes))
                    $0.touch(.classic)
                }

            case let .classicReadTitleChanged(text):
                state.day.classicReadTitle = text
                store.upsert(state.day)
                return .none

            case let .reflectionChanged(text):
                // 一边打字一边存；同步由存储的变化统一排队（1 秒合并），不在每个字上都发一次。
                state.day.reflection = String(text.prefix(PracticeDay.reflectionLimit))
                store.upsert(state.day)
                return .none

            case let .syncStatusChanged(status):
                guard state.isAutoSyncEnabled else {
                    state.syncStatusText = nil
                    return .none
                }
                switch status {
                case .syncing:
                    state.syncStatusText = "正在同步到每日打卡…"
                case .succeeded:
                    state.syncStatusText = "已同步到每日打卡"
                case let .failed(message):
                    state.syncStatusText = "同步失败：\(message)"
                }
                return .none

            }
        }
    }

    /// 改完立刻存盘；十年持志由 `PracticeStoreClient.didChange` → `CheckInSyncCenter.kick` 排队发。
    private func change(_ state: inout State, _ edit: (inout PracticeDay) -> Void) -> Effect<Action> {
        if !NoteCalendar.isSameDay(state.day.dayStart, now) {
            let today = NoteCalendar.dayKey(now)
            state.day = store.all().first { $0.id == today } ?? PracticeDay(dayStart: now)
            edit(&state.day)
            store.upsert(state.day)
            return .send(.onAppear)
        }
        edit(&state.day)
        store.upsert(state.day)
        return .none
    }
}

public struct PracticeView: View {
    let store: StoreOf<PracticeFeature>

    public init(store: StoreOf<PracticeFeature>) {
        self.store = store
    }

    public var body: some View {
        WithPerceptionTracking {
            ScrollView {
                VStack(spacing: 10) {
                    header
                    ForEach(PracticeKind.allCases) { kind in
                        card(kind)
                    }
                    reflectionCard
                    ReminderSettingsView(store: store.scope(state: \.reminder, action: \.reminder))
                        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
            .htzPage("养气功课")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
            .onAppear { store.send(.onAppear) }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                if !NoteCalendar.isSameDay(store.day.dayStart, Date()) { store.send(.onAppear) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                store.send(.onAppear)
            }
        }
    }

    // MARK: header

    private var header: some View {
        let breakdown = store.breakdown
        let total = breakdown.displayTotal
        return VStack(spacing: 10) {
            Text(Self.dayLabel(store.day.dayStart))
                .htzFont(13)
                .foregroundColor(HTZColor.hint)
            ZStack {
                GoalRing(fraction: min(Double(total) / 100, 1), isDone: total >= 100)
                VStack(spacing: 0) {
                    Text("\(total)")
                        .htzFont(54, weight: .light)
                        .foregroundColor(HTZColor.navTitle)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("/ 100")
                        .htzFont(13)
                        .foregroundColor(HTZColor.hint)
                }
            }
            .frame(width: 150, height: 150)
            Text(ScoreCopy.phrase(for: total))
                .htzFont(15, weight: .medium)
                .foregroundColor(total >= 90 ? HTZColor.statsAccent : HTZColor.title)
            syncLine
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    /// 同步状态缩成一行小字；开关在「系统设置 → 同步到十年持志」，呼吸灯提示开/关。
    private var syncLine: some View {
        let on = store.isAutoSyncEnabled
        return HStack(spacing: 6) {
            SyncBreathingDot(isOn: on)
            Text(on
                ? (store.syncStatusText ?? "自动同步到每日打卡")
                : "未同步到每日打卡，可在「系统设置」打开")
                .htzFont(12)
                .foregroundColor(HTZColor.hint)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
    }

    static func dayLabel(_ date: Date) -> String {
        let parts = NoteCalendar.calendar.dateComponents([.month, .day], from: date)
        return "\(parts.month ?? 0) 月 \(parts.day ?? 0) 日"
    }

    // MARK: cards

    private func card(_ kind: PracticeKind) -> some View {
        let points = store.breakdown.points(for: kind)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(kind.sealCharacter)
                    .htzFont(16, weight: .semibold)
                    .foregroundColor(HTZColor.statsAccent)
                    .frame(width: 32, height: 32)
                    .background(HTZColor.statsAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: HTZRadius.sm, style: .continuous))
                Text(kind.title)
                    .htzFont(16, weight: .medium)
                    .foregroundColor(HTZColor.title)
                Spacer()
                Text(Self.formatScore(points))
                    .htzFont(17, weight: .semibold)
                    .foregroundColor(HTZColor.statsAccent)
                    .monospacedDigit()
                Text("/ \(Self.formatScore(kind.maxScore))")
                    .htzFont(12)
                    .foregroundColor(HTZColor.hint)
            }
            content(kind)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    @ViewBuilder
    private func content(_ kind: PracticeKind) -> some View {
        switch kind {
        case .sleep: restContent
        case .zuo:
            VStack(alignment: .leading, spacing: 10) {
                caption("120 分钟满分，或 90 分钟加 60 分钟满分")
                minutesRow("第一次", .zuoFirst, store.day.zuoFirstMinutes)
                minutesRow("第二次", .zuoSecond, store.day.zuoSecondMinutes)
            }
        case .zhan:
            VStack(alignment: .leading, spacing: 10) {
                caption("两次累计 60 分钟满分")
                minutesRow("第一次", .zhanFirst, store.day.zhanFirstMinutes)
                minutesRow("第二次", .zhanSecond, store.day.zhanSecondMinutes)
            }
        case .emotion:
            VStack(alignment: .leading, spacing: 6) {
                caption("次数来自「宽两秒」，做到今日目标得满分")
                Text("今日 \(store.waitCount) 次 · 目标 \(store.waitGoal) 次")
                    .htzFont(14)
                    .foregroundColor(HTZColor.secondary)
                    .monospacedDigit()
            }
        case .classic:
            VStack(alignment: .leading, spacing: 10) {
                caption("诵读与学习合计 60 分钟满分")
                minutesRow("诵读", .classic, store.day.classicMinutes)
                // 和上面分钟输入框同宽：左边标签位、右边「分钟」占位对齐。
                HStack(spacing: 8) {
                    Text("经典")
                        .htzFont(15)
                        .foregroundColor(HTZColor.title)
                        .frame(width: 52, alignment: .leading)
                    TextField("诵读的经典", text: Binding(
                        get: { store.day.classicReadTitle ?? "" },
                        set: { store.send(.classicReadTitleChanged($0)) }
                    ))
                    .multilineTextAlignment(.center)
                    .htzFont(16)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(HTZColor.page, in: RoundedRectangle(cornerRadius: HTZRadius.sm, style: .continuous))
                    Text("分钟")
                        .htzFont(13)
                        .foregroundColor(.clear)
                        .accessibilityHidden(true)
                }
                let studyMinutes = Int(store.day.classicStudyMinutes.rounded())
                Text(studyMinutes > 0
                     ? "学习 \(studyMinutes) 分钟 · 自动取自今日收听"
                     : "学习时长自动取自今日收听")
                    .htzFont(14)
                    .foregroundColor(HTZColor.secondary)
                    .monospacedDigit()
                if !store.day.classicStudyAlbumNames.isEmpty {
                    Text(store.day.classicStudyAlbumNames.joined(separator: "、"))
                        .htzFont(13)
                        .foregroundColor(HTZColor.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        case .diet: dietContent
        case .move:
            VStack(alignment: .leading, spacing: 10) {
                caption("30 分钟满分")
                minutesRow("今日", .move, store.day.moveMinutes)
            }
        }
    }

    /// 每日反省：同步到十年持志的 `note`（H5 同名，最多 15 个字；打卡圈显示成「……朝着目标：xxx」）。
    /// 「精气神长养」不用选，按得分自动定。
    private var reflectionCard: some View {
        let total = store.breakdown.displayTotal
        let reached = total >= CheckInPayload.growthScore
        let advanced = total >= CheckInPayload.advanceScore
        return VStack(alignment: .leading, spacing: 10) {
            Text("每日反省")
                .htzFont(16, weight: .medium)
                .foregroundColor(HTZColor.title)
            HStack(spacing: 8) {
                TextField("今天的反省", text: Binding(
                    get: { store.day.reflection ?? "" },
                    set: { store.send(.reflectionChanged($0)) }
                ))
                .htzFont(15)
                Text("\((store.day.reflection ?? "").count)/\(PracticeDay.reflectionLimit)")
                    .htzFont(12)
                    .foregroundColor(HTZColor.hint)
                    .monospacedDigit()
            }
            .padding(.horizontal, 12)
            .frame(height: 42)
            .background(HTZColor.page, in: RoundedRectangle(cornerRadius: HTZRadius.sm, style: .continuous))
            caption(advanced
                ? "今天已到 \(CheckInPayload.advanceScore) 分，十年持志里会选「精进」"
                : reached
                ? "今天已到 \(CheckInPayload.growthScore) 分，十年持志里会选「精气神得到长养」；到 \(CheckInPayload.advanceScore) 分是「精进」"
                : "到 \(CheckInPayload.growthScore) 分会自动选「精气神得到长养」，到 \(CheckInPayload.advanceScore) 分是「精进」")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .htzFont(12)
            .foregroundColor(HTZColor.hint)
    }

    // MARK: 作息

    private var restContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            caption("计分满分：21:30 前睡、5:30 前起；同步「做到」：最晚 22:00 睡、6:00 起")
            restRow(
                "早睡",
                stored: store.day.sleepAt,
                placeholder: RestClock.defaultSleep(for: store.day.dayStart),
                doneLabel: store.day.sleepAt.map { RestClock.didEarlySleep($0) ? "做到" : "未做到" },
                fill: { store.send(.sleepFilled) },
                pick: { store.send(.sleepPicked($0)) },
                clear: { store.send(.sleepCleared) }
            )
            restRow(
                "早起",
                stored: store.day.wakeAt,
                placeholder: RestClock.defaultWake(for: store.day.dayStart),
                doneLabel: store.day.wakeAt.map { RestClock.didEarlyWake($0) ? "做到" : "未做到" },
                fill: { store.send(.wakeFilled) },
                pick: { store.send(.wakePicked($0)) },
                clear: { store.send(.wakeCleared) }
            )
        }
    }

    private func restRow(
        _ title: String,
        stored: Date?,
        placeholder: Date,
        doneLabel: String? = nil,
        fill: @escaping () -> Void,
        pick: @escaping (Date) -> Void,
        clear: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .htzFont(15)
                .foregroundColor(HTZColor.title)
                .frame(width: 40, alignment: .leading)
            Spacer(minLength: 0)
            if let stored {
                if let doneLabel {
                    Text(doneLabel)
                        .htzFont(12)
                        .foregroundColor(doneLabel == "做到" ? HTZColor.secondary : HTZColor.hint)
                }
                DatePicker(
                    "",
                    selection: Binding(get: { stored }, set: pick),
                    displayedComponents: .hourAndMinute
                )
                .labelsHidden()
                Button("清除", action: clear)
                    .htzFont(13)
                    .foregroundColor(HTZColor.hint)
                    .buttonStyle(.plain)
            } else {
                Button(action: fill) {
                    HStack(spacing: 6) {
                        Text("未记")
                        Text(NoteCalendar.timeText(placeholder)).foregroundColor(HTZColor.hint)
                    }
                    .htzFont(13)
                    .foregroundColor(HTZColor.secondary)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Capsule().fill(HTZColor.page))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: minutes

    private func minutesRow(_ title: String, _ field: PracticeFeature.MinutesField, _ value: Double) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .htzFont(15)
                .foregroundColor(HTZColor.title)
                .frame(width: 52, alignment: .leading)
            TextField("0", text: Binding(
                get: { value == 0 ? "" : String(Int(value.rounded())) },
                set: { text in
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty {
                        store.send(.minutesChanged(field, 0))
                    } else if let parsed = Int(trimmed) {
                        store.send(.minutesChanged(field, Double(parsed)))
                    }
                }
            ))
            .keyboardType(.numberPad)
            .multilineTextAlignment(.center)
            .monospacedDigit()
            .htzFont(16)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(HTZColor.page, in: RoundedRectangle(cornerRadius: HTZRadius.sm, style: .continuous))
            Text("分钟")
                .htzFont(13)
                .foregroundColor(HTZColor.hint)
        }
    }

    // MARK: 饮食

    private var dietContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            mealRow("早", .breakfast, store.day.breakfast)
            mealRow("午", .lunch, store.day.lunch)
            mealRow("晚", .dinner, store.day.dinner)
            HStack(spacing: 10) {
                chip("无零食", isOn: store.day.noSnacks) { store.send(.snacksToggled) }
                chip("饮食洁净", isOn: store.day.noAdditives) { store.send(.additivesToggled) }
            }
        }
    }

    private func mealRow(_ title: String, _ meal: PracticeFeature.Meal, _ current: MealFullness) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .htzFont(15)
                .foregroundColor(HTZColor.title)
                .frame(width: 22, alignment: .leading)
            ForEach(MealFullness.allCases.filter { $0 != .unset }) { fullness in
                chip(fullness.label, isOn: current == fullness) {
                    // 再点一次同一档可取消，避免误选后没法清掉。
                    store.send(.mealChanged(meal, current == fullness ? .unset : fullness))
                }
            }
        }
    }

    private func chip(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .htzFont(13, weight: .medium)
                .foregroundColor(isOn ? .white : HTZColor.title)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Capsule().fill(isOn ? HTZColor.statsAccent : HTZColor.page))
        }
        .buttonStyle(.plain)
    }

    static func formatScore(_ value: Double) -> String {
        abs(value.rounded() - value) < 0.05 ? String(Int(value.rounded())) : String(format: "%.1f", value)
    }
}

/// 同步开关的呼吸灯：开启绿灯慢闪，关闭灰色常亮。
private struct SyncBreathingDot: View {
    var isOn: Bool
    @State private var pulse = false

    var body: some View {
        Circle()
            .fill(isOn ? Color.green : Color.gray.opacity(0.45))
            .frame(width: 10, height: 10)
            .opacity(isOn ? (pulse ? 1 : 0.35) : 1)
            .onAppear { startPulseIfNeeded() }
            .onChange(of: isOn) { _ in startPulseIfNeeded() }
            .accessibilityHidden(true)
    }

    private func startPulseIfNeeded() {
        pulse = false
        guard isOn else { return }
        withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
            pulse = true
        }
    }
}
