import ComposableArchitecture
import DesignSystem
import Foundation
import SwiftUI
import QuickNotesCore

@Reducer
public struct ObservationFeature {
    @ObservableState
    public struct State: Equatable {
        public var moodName = ""
        public var moodRange: Int?
        public var tightness: Int?
        public var temperature: Int?
        public var focusPercent: Int?
        public var guanZiZai: Int?
        /// `nil` means "now"; set when the user backfills another time.
        public var customDate: Date?
        public var stats = NoteStats()
        public var recentNames: [String] = []
        public var reminder = ReminderSettingsFeature.State(module: .observation)
        public var toast: String?

        public init() {}

        var trimmedName: String { moodName.trimmingCharacters(in: .whitespacesAndNewlines) }

        var canSave: Bool {
            !trimmedName.isEmpty && moodRange != nil && tightness != nil && temperature != nil
                && focusPercent != nil && guanZiZai != nil
        }

        mutating func resetForm() {
            moodName = ""
            moodRange = nil
            tightness = nil
            temperature = nil
            focusPercent = nil
            guanZiZai = nil
            customDate = nil
        }
    }

    public enum Action: BindableAction, Equatable {
        case binding(BindingAction<State>)
        case onAppear
        case loaded([ObservationEntry])
        case recentNameTapped(String)
        case backfillTapped
        case saveTapped
        case historyTapped
        case reminder(ReminderSettingsFeature.Action)
        case delegate(Delegate)

        public enum Delegate: Equatable {
            case openHistory
        }
    }

    @Dependency(\.observationStore) var store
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
                return .send(.loaded(store.all()))

            case let .loaded(entries):
                state.stats = ObservationSchema.stats(entries, now: now)
                var seen = Set<String>()
                state.recentNames = entries
                    .sorted { $0.occurredAt > $1.occurredAt }
                    .map(\.moodName)
                    .filter { seen.insert($0).inserted }
                    .prefix(6)
                    .map { $0 }
                return .none

            case let .recentNameTapped(name):
                state.moodName = name
                return .none

            case .backfillTapped:
                state.customDate = state.customDate == nil ? now : nil
                return .none

            case .historyTapped:
                return .send(.delegate(.openHistory))

            case .saveTapped:
                guard state.canSave,
                      let moodRange = state.moodRange,
                      let tightness = state.tightness,
                      let temperature = state.temperature,
                      let focus = state.focusPercent,
                      let guan = state.guanZiZai
                else { return .none }
                let occurred = min(state.customDate ?? now, now)
                let entry = ObservationEntry(
                    id: uuid(),
                    occurredAt: occurred,
                    createdAt: now,
                    moodName: state.trimmedName,
                    moodRange: moodRange,
                    tightness: tightness,
                    temperature: temperature,
                    focusPercent: focus,
                    guanZiZai: guan
                )
                guard ObservationSchema.isValid(entry) else { return .none }
                store.add(entry)
                state.resetForm()
                state.toast = "已记下"
                return .send(.loaded(store.all()))
            }
        }
    }
}

// MARK: - View

public struct ObservationView: View {
    @Perception.Bindable var store: StoreOf<ObservationFeature>

    public init(store: StoreOf<ObservationFeature>) {
        self.store = store
    }

    public var body: some View {
        WithPerceptionTracking {
            ScrollView {
                VStack(spacing: 10) {
                    StatsCard(unit: "次", todayTitle: "今日填写", stats: store.stats)
                    form
                    ReminderSettingsView(store: store.scope(state: \.reminder, action: \.reminder))
                        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
                    links
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
            .htzPage("黄庭禅观察表")
            .htzToast($store.toast)
            .onAppear { store.send(.onAppear) }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                FieldTitle("确认心情名称")
                TextField("此刻是什么心情", text: $store.moodName)
                    .font(.system(size: 16))
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(HTZColor.page, in: RoundedRectangle(cornerRadius: HTZRadius.sm))
                if !store.recentNames.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(store.recentNames, id: \.self) { name in
                                Button(name) { store.send(.recentNameTapped(name)) }
                                    .font(.system(size: 13))
                                    .foregroundColor(HTZColor.secondary)
                                    .padding(.horizontal, 12)
                                    .frame(height: 28)
                                    .overlay(Capsule().stroke(HTZColor.stroke))
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            scale("心情的范围", "1~5", values: Array(ObservationSchema.moodRange), selection: $store.moodRange)

            VStack(alignment: .leading, spacing: 14) {
                FieldTitle("能量的变化")
                scale("紧度", "1~10", values: Array(ObservationSchema.energyRange), selection: $store.tightness, nested: true)
                scale("温度", "1~10", values: Array(ObservationSchema.energyRange), selection: $store.temperature, nested: true)
            }

            VStack(alignment: .leading, spacing: 10) {
                FieldTitle("专注在内的 %")
                OptionPills(
                    options: ObservationSchema.focusSteps.map { .init(value: $0, title: "\($0)") },
                    columns: 6,
                    selection: $store.focusPercent
                )
            }

            VStack(alignment: .leading, spacing: 10) {
                FieldTitle("观自在", range: "1~4")
                OptionPills(
                    options: ObservationSchema.guanZiZai.map { .init(value: $0.value, title: "\($0.value)", subtitle: $0.name) },
                    columns: 2,
                    selection: $store.guanZiZai
                )
            }

            backfillRow

            VStack(alignment: .leading, spacing: 6) {
                ForEach(ObservationSchema.notes, id: \.self) { note in
                    Text("※ \(note)")
                        .font(.system(size: 13))
                        .foregroundColor(HTZColor.hint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Button("记录这一次") { store.send(.saveTapped) }
                .buttonStyle(HTZPrimaryButtonStyle())
                .disabled(!store.canSave)
                .opacity(store.canSave ? 1 : 0.4)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    private func scale(
        _ title: String,
        _ range: String,
        values: [Int],
        selection: Binding<Int?>,
        nested: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if nested {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 14)).foregroundColor(HTZColor.secondary)
                    Text(range).font(.system(size: 12)).foregroundColor(HTZColor.hint)
                }
            } else {
                FieldTitle(title, range: range)
            }
            OptionPills(
                options: values.map { .init(value: $0, title: "\($0)") },
                columns: values.count,
                selection: selection
            )
        }
    }

    private var backfillRow: some View {
        HStack {
            Text("时间")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(HTZColor.title)
            Spacer()
            if store.customDate != nil {
                DatePicker(
                    "",
                    selection: Binding(
                        get: { store.customDate ?? Date() },
                        set: { store.customDate = $0 }
                    ),
                    in: ...Date(),
                    displayedComponents: [.date, .hourAndMinute]
                )
                .labelsHidden()
            }
            Button(store.customDate == nil ? "补填其他时间" : "改回现在") {
                store.send(.backfillTapped)
            }
            .font(.system(size: 13))
            .foregroundColor(HTZColor.statsAccent)
            .buttonStyle(.plain)
        }
    }

    private var links: some View {
        VStack(spacing: 0) {
            Button { store.send(.historyTapped) } label: {
                HTZMenuRow(icon: "clock", title: "历史记录", value: "共 \(store.stats.total) 次")
            }
            .buttonStyle(.plain)
            HTZDivider(leading: 52)
            NavigationLink {
                ObservationGuideView()
            } label: {
                HTZMenuRow(icon: "book", title: "五大步骤与五大特色")
            }
            .buttonStyle(.plain)
        }
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }
}

// MARK: - History

@Reducer
public struct ObservationHistoryFeature {
    @ObservableState
    public struct State: Equatable {
        public var entries: [ObservationEntry] = []
        public var stats = NoteStats()
        public init() {}
    }

    public enum Action: Equatable {
        case onAppear
        case loaded([ObservationEntry])
        case delete(UUID)
    }

    @Dependency(\.observationStore) var store
    @Dependency(\.date.now) var now

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .onAppear:
                return .send(.loaded(store.all()))
            case let .loaded(entries):
                state.entries = entries.sorted { $0.occurredAt > $1.occurredAt }
                state.stats = ObservationSchema.stats(entries, now: now)
                return .none
            case let .delete(id):
                store.remove(id)
                return .send(.loaded(store.all()))
            }
        }
    }
}

public struct ObservationHistoryView: View {
    let store: StoreOf<ObservationHistoryFeature>

    public init(store: StoreOf<ObservationHistoryFeature>) {
        self.store = store
    }

    public var body: some View {
        WithPerceptionTracking {
            List {
                Section {
                    StatsCard(unit: "次", todayTitle: "今日填写", stats: store.stats)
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
                        Text(NoteCalendar.dayTitle(day.date))
                            .font(.system(size: 13))
                            .foregroundColor(HTZColor.hint)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .htzPage("观察记录")
            .onAppear { store.send(.onAppear) }
        }
    }

    private struct Day {
        let key: String
        let date: Date
        let entries: [ObservationEntry]
    }

    private var days: [Day] {
        Dictionary(grouping: store.entries) { NoteCalendar.dayKey($0.occurredAt) }
            .map { Day(key: $0.key, date: $0.value[0].occurredAt, entries: $0.value) }
            .sorted { $0.key > $1.key }
    }

    private func row(_ entry: ObservationEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(entry.moodName)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(HTZColor.navTitle)
                Spacer()
                Text(NoteCalendar.timeText(entry.occurredAt))
                    .font(.system(size: 12))
                    .foregroundColor(HTZColor.hint)
                    .monospacedDigit()
            }
            Text("心情 \(entry.moodRange) · 紧度 \(entry.tightness) · 温度 \(entry.temperature)")
                .font(.system(size: 13))
                .foregroundColor(HTZColor.secondary)
            Text("专注在内 \(entry.focusPercent)% · 观自在 \(entry.guanZiZai) \(ObservationSchema.guanZiZaiName(entry.guanZiZai))")
                .font(.system(size: 13))
                .foregroundColor(HTZColor.secondary)
        }
        .padding(.vertical, 4)
    }
}
