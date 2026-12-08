import ComposableArchitecture
import DesignSystem
import Foundation
import SwiftUI
import UIKit
import QuickNotesCore

/// 宽两秒: pick a stage, tap 「次数 +1」, see today's and the running count.
@Reducer
public struct WaitFeature {
    @ObservableState
    public struct State: Equatable {
        public var stage: WaitStage = .wide
        public var hasChosenStage = true
        public var isStagePickerPresented = false
        public var stats = NoteStats()
        /// 本机点按条数（历史列表「共 N 次」）；`stats.total` 是打卡规则下的总次数。
        public var entryCount = 0
        /// 昨天为止的累计次数。今天没练到目标就会归零，页面上据此提示「累计还在」。
        public var carried = 0
        public var canUndo = false
        /// 今天的心得体会，同步到十年持志的「心得体会」。
        public var note = ""

        /// Today's count against the goal of the current stage.
        public var progress: WaitProgress { WaitProgress(today: stats.today, goal: stage.dailyGoal) }

        public var reminder = ReminderSettingsFeature.State(module: .wait)
        public var toast: String?

        public init() {}
    }

    public enum Action: BindableAction, Equatable {
        case binding(BindingAction<State>)
        case onAppear
        case loaded([WaitEntry])
        case stageLoaded(WaitStage?)
        case stageTapped
        case stageSelected(WaitStage)
        case pickerDismissed
        case plusTapped
        case noteChanged(String)
        case undoTapped
        case historyTapped
        case reminder(ReminderSettingsFeature.Action)
        case delegate(Delegate)

        public enum Delegate: Equatable {
            case openHistory
        }
    }

    @Dependency(\.waitStore) var store
    @Dependency(\.date.now) var now
    @Dependency(\.uuid) var uuid

    public init() {}

    public var body: some ReducerOf<Self> {
        BindingReducer()
        Scope(state: \.reminder, action: \.reminder) { ReminderSettingsFeature() }
        Reduce { state, action in
            switch action {
            case .binding, .reminder, .delegate:
                return .none

            case .onAppear:
                state.note = store.note(now)
                return .merge(
                    .send(.stageLoaded(store.stage())),
                    .send(.loaded(store.all()))
                )

            case let .stageLoaded(stage):
                if let stage {
                    state.stage = stage
                    state.hasChosenStage = true
                } else if state.hasChosenStage {
                    // First visit: let the student pick, once.
                    state.hasChosenStage = false
                    state.isStagePickerPresented = true
                }
                let entries = store.all()
                state.stats = WaitLogic.stats(entries, stage: state.stage, now: now)
                state.carried = WaitLogic.carriedTotal(entries, stage: state.stage, now: now)
                state.entryCount = entries.count
                state.canUndo = WaitLogic.latestToday(entries, now: now) != nil
                return .none

            case let .loaded(entries):
                state.stats = WaitLogic.stats(entries, stage: state.stage, now: now)
                state.carried = WaitLogic.carriedTotal(entries, stage: state.stage, now: now)
                state.entryCount = entries.count
                state.canUndo = WaitLogic.latestToday(entries, now: now) != nil
                return .none

            case .stageTapped:
                state.isStagePickerPresented = true
                return .none

            case let .stageSelected(stage):
                state.stage = stage
                state.hasChosenStage = true
                state.isStagePickerPresented = false
                store.saveStage(stage)
                let entries = store.all()
                state.stats = WaitLogic.stats(entries, stage: stage, now: now)
                state.carried = WaitLogic.carriedTotal(entries, stage: stage, now: now)
                state.entryCount = entries.count
                return .none

            case .pickerDismissed:
                // Closed without choosing: keep the default and do not ask again.
                if !state.hasChosenStage {
                    state.hasChosenStage = true
                    store.saveStage(state.stage)
                }
                return .none

            case .plusTapped:
                store.add(WaitEntry(id: uuid(), occurredAt: now, stage: state.stage))
                return .send(.loaded(store.all()))

            case let .noteChanged(text):
                state.note = text
                store.saveNote(text, now)
                return .none

            case .undoTapped:
                guard let latest = WaitLogic.latestToday(store.all(), now: now) else { return .none }
                store.remove(latest.id)
                state.toast = "已撤销一次"
                return .send(.loaded(store.all()))

            case .historyTapped:
                return .send(.delegate(.openHistory))
            }
        }
    }
}

public struct WaitView: View {
    @Perception.Bindable var store: StoreOf<WaitFeature>

    public init(store: StoreOf<WaitFeature>) {
        self.store = store
    }

    public var body: some View {
        WithPerceptionTracking {
            ScrollView {
                VStack(spacing: 10) {
                    stageRow
                    counter
                    plusButton
                    noteCard
                    guide
                    ReminderSettingsView(
                        store: store.scope(state: \.reminder, action: \.reminder),
                        subtitle: WaitReminderCopy.explanation
                    )
                        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
                    links
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
            .htzPage("宽两秒")
            .htzToast($store.toast)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
            .onAppear { store.send(.onAppear) }
            .sheet(isPresented: $store.isStagePickerPresented, onDismiss: { store.send(.pickerDismissed) }) {
                WaitStagePicker(current: store.stage, isFirstTime: !store.hasChosenStage) {
                    store.send(.stageSelected($0))
                }
            }
        }
    }

    private var stageRow: some View {
        Button { store.send(.stageTapped) } label: {
            HTZMenuRow(icon: "flag", title: "当前阶段", value: store.stage.title)
        }
        .buttonStyle(.plain)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    private var counter: some View {
        let progress = store.progress
        return VStack(spacing: 12) {
            ZStack {
                GoalRing(fraction: progress.fraction, isDone: progress.isDone)
                VStack(spacing: 0) {
                    Text("今日次数")
                        .font(.system(size: 12))
                        .foregroundColor(HTZColor.hint)
                    Text("\(progress.today)")
                        .font(.system(size: 56, weight: .light))
                        .foregroundColor(HTZColor.navTitle)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("/ \(progress.goal)")
                        .font(.system(size: 14))
                        .foregroundColor(HTZColor.hint)
                        .monospacedDigit()
                }
            }
            .frame(width: 176, height: 176)

            VStack(spacing: 4) {
                if progress.isDone {
                    Label(WaitContent.goalDone, systemImage: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(HTZColor.statsAccent)
                } else {
                    Text("\(WaitContent.goalLabel) \(progress.goal) 次")
                        .font(.system(size: 14))
                        .foregroundColor(HTZColor.secondary)
                }
                Text("总 \(store.stats.total) 次")
                    .font(.system(size: 13))
                    .foregroundColor(HTZColor.hint)
                // 累计还在、今天还没到目标：说清楚规则，不催、不倒数。
                if !progress.isDone, store.carried > 0 {
                    Text(WaitReminderCopy.carryHint(carried: store.carried, goal: progress.goal))
                        .font(.system(size: 13))
                        .foregroundColor(HTZColor.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var plusButton: some View {
        VStack(spacing: 10) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                store.send(.plusTapped)
            } label: {
                Text(WaitContent.plusTitle)
                    .font(.system(size: 24, weight: .medium))
                    .foregroundColor(.white)
                    .frame(width: 148, height: 148)
                    .background(Circle().fill(HTZColor.statsAccent))
                    .shadow(color: HTZColor.statsAccent.opacity(0.35), radius: 14, y: 8)
            }
            .buttonStyle(.plain)
            .padding(.vertical, 8)

            Button("撤销最近一次") { store.send(.undoTapped) }
                .font(.system(size: 13))
                .foregroundColor(HTZColor.hint)
                .buttonStyle(.plain)
                .opacity(store.canUndo ? 1 : 0)
                .disabled(!store.canUndo)
        }
        .frame(maxWidth: .infinity)
    }

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("心得体会")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(HTZColor.navTitle)
            ZStack(alignment: .topLeading) {
                TextEditor(text: Binding(
                    get: { store.note },
                    set: { store.send(.noteChanged($0)) }
                ))
                .font(.system(size: 15))
                .frame(minHeight: 96)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(HTZColor.page, in: RoundedRectangle(cornerRadius: HTZRadius.sm, style: .continuous))
                if store.note.isEmpty {
                    Text("今天宽两秒的体会")
                        .font(.system(size: 15))
                        .foregroundColor(HTZColor.hint)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 14)
                        .allowsHitTesting(false)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    private var guide: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(store.stage.title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(HTZColor.navTitle)
            Text(WaitContent.tagline(store.stage))
                .font(.system(size: 14))
                .foregroundColor(HTZColor.secondary)
            Text(WaitContent.goalText(store.stage))
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(HTZColor.statsAccent)
            WaitStepsList(stage: store.stage)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    private var links: some View {
        VStack(spacing: 0) {
            Button { store.send(.historyTapped) } label: {
                HTZMenuRow(icon: "clock", title: "历史记录", value: "共 \(store.entryCount) 次")
            }
            .buttonStyle(.plain)
            HTZDivider(leading: 52)
            NavigationLink {
                WaitPracticeView(store: store)
            } label: {
                HTZMenuRow(icon: "book", title: "练习说明")
            }
            .buttonStyle(.plain)
        }
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }
}

// MARK: - Pieces

/// The ring around today's count: fills up towards the stage's daily goal and stays full after it.
struct GoalRing: View {
    let fraction: Double
    let isDone: Bool

    var body: some View {
        ZStack {
            Circle().stroke(HTZColor.statsTrack, lineWidth: 10)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(HTZColor.statsAccent, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.3), value: fraction)
        }
        .padding(5)
        .accessibilityHidden(true)
    }
}

struct WaitStepsList: View {
    let stage: WaitStage

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(WaitContent.steps(for: stage).enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(index + 1)")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(HTZColor.statsAccent)
                        .frame(width: 20, alignment: .leading)
                    Text(step.title)
                        .font(.system(size: 16))
                        .foregroundColor(HTZColor.title)
                    if let note = step.note {
                        Text("（\(note)）")
                            .font(.system(size: 13))
                            .foregroundColor(HTZColor.hint)
                    }
                }
            }
        }
    }
}

struct WaitStagePicker: View {
    let current: WaitStage
    let isFirstTime: Bool
    let onSelect: (WaitStage) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(isFirstTime ? "先选一个阶段" : "换个阶段")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(HTZColor.navTitle)
                .padding(.horizontal, 20)
                .padding(.top, 24)
            Text("按你现在练到的地方选，之后随时可以改。")
                .font(.system(size: 13))
                .foregroundColor(HTZColor.hint)
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 8)
            ForEach(WaitStage.allCases, id: \.self) { stage in
                Button { onSelect(stage) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(stage.title)
                                .font(.system(size: 16, weight: .medium))
                                .foregroundColor(HTZColor.title)
                            Text(WaitContent.tagline(stage))
                                .font(.system(size: 13))
                                .foregroundColor(HTZColor.hint)
                        }
                        Spacer()
                        Text(WaitContent.goalShort(stage))
                            .font(.system(size: 12))
                            .foregroundColor(HTZColor.statsAccent)
                        if !isFirstTime, stage == current {
                            Image(systemName: "checkmark")
                                .foregroundColor(HTZColor.statsAccent)
                        }
                    }
                    .padding(.horizontal, 20)
                    .frame(minHeight: 64)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                HTZDivider(leading: 20)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HTZColor.card.ignoresSafeArea())
        .presentationDetents([.height(350)])
    }
}

/// 练习说明: the four-step picture and text for the stage the student is on now.
/// It reads the stage from the store itself, so it never shows a stage that has since been changed.
struct WaitPracticeView: View {
    let store: StoreOf<WaitFeature>

    private static func image(named name: String) -> UIImage? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "jpg") else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    static func image(for stage: WaitStage) -> UIImage? {
        switch stage {
        // 同一张课程示意图，只有第 4 步的文字按阶段不同。
        case .wide: return image(named: "wait-steps")
        case .chengRen: return image(named: "wait-steps-chengren")
        case .daXiao: return image(named: "wait-steps-daxiao")
        }
    }

    var body: some View {
        WithPerceptionTracking {
            let stage = store.stage
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let image = Self.image(for: stage) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
                            .accessibilityLabel("\(stage.title)四步骤示意图")
                    }
                    Text(WaitContent.tagline(stage))
                        .font(.system(size: 15))
                        .foregroundColor(HTZColor.secondary)
                        .lineSpacing(5)
                    Text(WaitContent.goalText(stage))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(HTZColor.statsAccent)
                    WaitStepsList(stage: stage)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(HTZColor.card)
                        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 40)
            }
            .htzPage("练习说明")
        }
    }
}

// MARK: - History

@Reducer
public struct WaitHistoryFeature {
    @ObservableState
    public struct State: Equatable {
        public var entries: [WaitEntry] = []
        public var stats = NoteStats()
        public init() {}
    }

    public enum Action: Equatable {
        case onAppear
        case loaded([WaitEntry])
        case delete(UUID)
    }

    @Dependency(\.waitStore) var store
    @Dependency(\.date.now) var now

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .onAppear:
                return .send(.loaded(store.all()))
            case let .loaded(entries):
                state.entries = entries.sorted { $0.occurredAt > $1.occurredAt }
                let stage = store.stage() ?? .wide
                state.stats = WaitLogic.stats(entries, stage: stage, now: now)
                return .none
            case let .delete(id):
                store.remove(id)
                return .send(.loaded(store.all()))
            }
        }
    }
}

public struct WaitHistoryView: View {
    let store: StoreOf<WaitHistoryFeature>

    public init(store: StoreOf<WaitHistoryFeature>) {
        self.store = store
    }

    private struct Day {
        let key: String
        let date: Date
        let entries: [WaitEntry]
    }

    private var days: [Day] {
        Dictionary(grouping: store.entries) { NoteCalendar.dayKey($0.occurredAt) }
            .map { Day(key: $0.key, date: $0.value[0].occurredAt, entries: $0.value) }
            .sorted { $0.key > $1.key }
    }

    public var body: some View {
        WithPerceptionTracking {
            List {
                Section {
                    StatsCard(unit: "次", todayTitle: "今日次数", stats: store.stats)
                        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 6, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                if store.entries.isEmpty {
                    Text("还没有记录")
                        .font(.system(size: 14))
                        .foregroundColor(HTZColor.hint)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                ForEach(days, id: \.key) { day in
                    Section {
                        ForEach(day.entries) { entry in
                            row(entry)
                                .swipeActions {
                                    Button("删除", role: .destructive) { store.send(.delete(entry.id)) }
                                }
                        }
                    } header: {
                        Text("\(NoteCalendar.dayTitle(day.date)) · \(day.entries.count) 次")
                            .font(.system(size: 13))
                            .foregroundColor(HTZColor.hint)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .htzPage("宽两秒记录")
            .onAppear { store.send(.onAppear) }
        }
    }

    private func row(_ entry: WaitEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(entry.stage.title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(HTZColor.title)
                Spacer()
                Text(NoteCalendar.timeText(entry.occurredAt))
                    .font(.system(size: 12))
                    .foregroundColor(HTZColor.hint)
                    .monospacedDigit()
            }
        }
        .padding(.vertical, 4)
    }
}
