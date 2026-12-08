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
        public var isSyncingCheckIn = false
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
        case syncCheckInSucceeded
        case syncCheckInFailed(String)
        case reminder(ReminderSettingsFeature.Action)
    }

    private enum CancelID { case syncCheckIn }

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
                return .send(.loaded(
                    day: day,
                    waitCount: wait.count,
                    waitGoal: wait.goal,
                    waitStage: stage,
                    listenMinutes: listened,
                    autoSync: autoSync
                ))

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
                    case .zuoFirst: $0.zuoFirstMinutes = minutes
                    case .zuoSecond: $0.zuoSecondMinutes = minutes
                    case .zhanFirst: $0.zhanFirstMinutes = minutes
                    case .zhanSecond: $0.zhanSecondMinutes = minutes
                    case .classic: $0.classicMinutes = minutes
                    case .move: $0.moveMinutes = minutes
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
                return change(&state) { $0.classicMinutes = max($0.classicMinutes, Double(minutes)) }

            case let .classicReadTitleChanged(text):
                state.day.classicReadTitle = text
                store.upsert(state.day)
                return .none

            case let .reflectionChanged(text):
                // 一边打字一边存；同步由存储的变化统一排队（1 秒合并），不在每个字上都发一次。
                state.day.reflection = String(text.prefix(PracticeDay.reflectionLimit))
                store.upsert(state.day)
                return .none

            case .syncCheckInSucceeded:
                state.isSyncingCheckIn = false
                state.syncStatusText = "已同步到十年持志"
                return .none

            case let .syncCheckInFailed(message):
                state.isSyncingCheckIn = false
                state.syncStatusText = "同步失败：\(message)"
                return .none

            }
        }
    }

    /// Applies one edit to today and saves it right away.
    private func change(_ state: inout State, _ edit: (inout PracticeDay) -> Void) -> Effect<Action> {
        edit(&state.day)
        store.upsert(state.day)
        guard state.isAutoSyncEnabled else { return .none }
        return syncNow(&state)
    }

    private func syncNow(_ state: inout State) -> Effect<Action> {
        state.isSyncingCheckIn = true
        state.syncStatusText = "正在同步到十年持志…"
        let day = state.day
        let waitCount = state.waitCount
        let stage = state.waitStage
        let now = now
        return .run { send in
            do {
                try await checkIn.sync(day, waitCount, stage, now)
                await send(.syncCheckInSucceeded)
            } catch {
                let message = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
                await send(.syncCheckInFailed(message.isEmpty ? "请稍后重试" : message))
            }
        }
        .cancellable(id: CancelID.syncCheckIn, cancelInFlight: true)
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
                    autoSyncCard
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
        }
    }

    // MARK: header

    private var header: some View {
        let breakdown = store.breakdown
        let total = breakdown.displayTotal
        return VStack(spacing: 10) {
            Text(Self.dayLabel(store.day.dayStart))
                .font(.system(size: 13))
                .foregroundColor(HTZColor.hint)
            ZStack {
                GoalRing(fraction: min(Double(total) / 100, 1), isDone: total >= 100)
                VStack(spacing: 0) {
                    Text("\(total)")
                        .font(.system(size: 54, weight: .light))
                        .foregroundColor(HTZColor.navTitle)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("/ 100")
                        .font(.system(size: 13))
                        .foregroundColor(HTZColor.hint)
                }
            }
            .frame(width: 150, height: 150)
            Text(ScoreCopy.phrase(for: total))
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(total >= 90 ? HTZColor.statsAccent : HTZColor.title)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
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
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(HTZColor.statsAccent)
                    .frame(width: 32, height: 32)
                    .background(HTZColor.statsAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: HTZRadius.sm, style: .continuous))
                Text(kind.title)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(HTZColor.title)
                Spacer()
                Text(Self.formatScore(points))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(HTZColor.statsAccent)
                    .monospacedDigit()
                Text("/ \(Self.formatScore(kind.maxScore))")
                    .font(.system(size: 12))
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
                    .font(.system(size: 14))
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
                        .font(.system(size: 15))
                        .foregroundColor(HTZColor.title)
                        .frame(width: 52, alignment: .leading)
                    TextField("诵读的经典", text: Binding(
                        get: { store.day.classicReadTitle ?? "" },
                        set: { store.send(.classicReadTitleChanged($0)) }
                    ))
                    .multilineTextAlignment(.center)
                    .font(.system(size: 16))
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(HTZColor.page, in: RoundedRectangle(cornerRadius: HTZRadius.sm, style: .continuous))
                    Text("分钟")
                        .font(.system(size: 13))
                        .foregroundColor(.clear)
                        .accessibilityHidden(true)
                }
                HStack(spacing: 8) {
                    Text("学习")
                        .font(.system(size: 15))
                        .foregroundColor(HTZColor.title)
                        .frame(width: 52, alignment: .leading)
                    Text("\(Int(store.day.classicStudyMinutes.rounded()))")
                        .font(.system(size: 16))
                        .foregroundColor(HTZColor.secondary)
                        .monospacedDigit()
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(HTZColor.page, in: RoundedRectangle(cornerRadius: HTZRadius.sm, style: .continuous))
                    Text("分钟")
                        .font(.system(size: 13))
                        .foregroundColor(HTZColor.hint)
                }
                if !store.day.classicStudyAlbumNames.isEmpty {
                    Text(store.day.classicStudyAlbumNames.joined(separator: "、"))
                        .font(.system(size: 13))
                        .foregroundColor(HTZColor.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                caption("学习时长与专辑名自动取自今日收听")
            }
        case .diet: dietContent
        case .move:
            VStack(alignment: .leading, spacing: 10) {
                caption("30 分钟满分")
                minutesRow("今日", .move, store.day.moveMinutes)
            }
        }
    }

    /// 目标：同步到十年持志的备注栏（H5 里叫「每日反省总结」，最多 15 个字；打卡圈上显示成「……朝着目标：xxx」）。
    /// 「精气神长养」不用选，按得分自动定。
    private var reflectionCard: some View {
        let total = store.breakdown.displayTotal
        let reached = total >= CheckInPayload.growthScore
        return VStack(alignment: .leading, spacing: 10) {
            Text("目标")
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(HTZColor.title)
            TextField("今天的目标", text: Binding(
                get: { store.day.reflection ?? "" },
                set: { store.send(.reflectionChanged($0)) }
            ))
            .font(.system(size: 15))
            .padding(.horizontal, 12)
            .frame(height: 42)
            .background(HTZColor.page, in: RoundedRectangle(cornerRadius: HTZRadius.sm, style: .continuous))
            HStack {
                caption(reached
                    ? "今天已到 \(CheckInPayload.growthScore) 分，十年持志里会选「精气神得到长养」"
                    : "到 \(CheckInPayload.growthScore) 分会自动选「精气神得到长养」；一天过去了仍没到，则选「没有长养」")
                Text("\((store.day.reflection ?? "").count)/\(PracticeDay.reflectionLimit)")
                    .font(.system(size: 12))
                    .foregroundColor(HTZColor.hint)
                    .monospacedDigit()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    /// 同步状态。开关在「系统设置 → 同步到十年持志」；这里用开关文案 + 呼吸灯提示开/关。
    private var autoSyncCard: some View {
        let on = store.isAutoSyncEnabled
        return HStack(alignment: .center, spacing: 10) {
            SyncBreathingDot(isOn: on)
            VStack(alignment: .leading, spacing: 4) {
                Text(on ? "同步已开启" : "同步已关闭")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(HTZColor.title)
                Text(on
                    ? (store.syncStatusText
                        ?? "宽两秒、养气功课、善本一有记录就同步到十年持志")
                    : "可在「系统设置」里打开；关闭时记录只存在本机")
                    .font(.system(size: 13))
                    .foregroundColor(HTZColor.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundColor(HTZColor.hint)
    }

    // MARK: 作息

    private var restContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            caption("计分满分：21:30 前睡、5:30 前起；同步「做到」：最晚 22:00 睡、6:00 起")
            restRow(
                "入睡",
                stored: store.day.sleepAt,
                placeholder: RestClock.defaultSleep(for: store.day.dayStart),
                doneLabel: store.day.sleepAt.map { RestClock.didEarlySleep($0) ? "做到" : "未做到" },
                fill: { store.send(.sleepFilled) },
                pick: { store.send(.sleepPicked($0)) },
                clear: { store.send(.sleepCleared) }
            )
            restRow(
                "起床",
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
                .font(.system(size: 15))
                .foregroundColor(HTZColor.title)
                .frame(width: 40, alignment: .leading)
            Spacer(minLength: 0)
            if let stored {
                if let doneLabel {
                    Text(doneLabel)
                        .font(.system(size: 12))
                        .foregroundColor(doneLabel == "做到" ? HTZColor.secondary : HTZColor.hint)
                }
                DatePicker(
                    "",
                    selection: Binding(get: { stored }, set: pick),
                    displayedComponents: .hourAndMinute
                )
                .labelsHidden()
                Button("清除", action: clear)
                    .font(.system(size: 13))
                    .foregroundColor(HTZColor.hint)
                    .buttonStyle(.plain)
            } else {
                Button(action: fill) {
                    HStack(spacing: 6) {
                        Text("未记")
                        Text(NoteCalendar.timeText(placeholder)).foregroundColor(HTZColor.hint)
                    }
                    .font(.system(size: 13))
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
                .font(.system(size: 15))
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
            .font(.system(size: 16))
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(HTZColor.page, in: RoundedRectangle(cornerRadius: HTZRadius.sm, style: .continuous))
            Text("分钟")
                .font(.system(size: 13))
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
            caption("同步到十年持志「七分饱」：\(PracticeCheckInSync.debugDietDigits(store.day))")
        }
    }

    private func mealRow(_ title: String, _ meal: PracticeFeature.Meal, _ current: MealFullness) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 15))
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
                .font(.system(size: 13, weight: .medium))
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
