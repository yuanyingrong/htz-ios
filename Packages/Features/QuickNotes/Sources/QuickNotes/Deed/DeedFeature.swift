import ComposableArchitecture
import DesignSystem
import Foundation
import SwiftUI
import QuickNotesCore

/// 善本 page: the editor on top, today's entries below, then history / weekly summary / help.
@Reducer
public struct DeedFeature {
    @ObservableState
    public struct State: Equatable {
        public var editor = DeedEditorFeature.State()
        public var reminder = ReminderSettingsFeature.State(module: .deed)
        public var todayEntries: [DeedEntry] = []
        public var stats = NoteStats()
        /// 分类、标签的名字，列表里显示用。
        public var names: [String: String] = [:]
        /// 有几条旧记录可以问学员要不要放到云端；0 就不显示提示。
        public var importOffer = 0
        public var toast: String?

        public init() {}
    }

    public enum Action: BindableAction, Equatable {
        case binding(BindingAction<State>)
        case onAppear
        case loaded([DeedEntry])
        /// 后台和服务端对齐了一趟，重新读一遍。
        case synced
        case editor(DeedEditorFeature.Action)
        case reminder(ReminderSettingsFeature.Action)
        case editTapped(DeedEntry)
        case historyTapped
        case weeklyTapped
        case circleTapped
        case paperTapped
        case importTapped
        case importDismissed
        case delegate(Delegate)

        public enum Delegate: Equatable {
            case openHistory
            case openWeekly
            case openCircle
            case openPaper
            case edit(DeedEntry)
        }
    }

    @Dependency(\.deedStore) var store
    @Dependency(\.deedSync) var sync
    @Dependency(\.deedCatalog) var catalog
    @Dependency(\.date.now) var now

    public init() {}

    public var body: some ReducerOf<Self> {
        BindingReducer()
        Scope(state: \.editor, action: \.editor) { DeedEditorFeature() }
        Scope(state: \.reminder, action: \.reminder) { ReminderSettingsFeature() }
        Reduce { state, action in
            switch action {
            case .onAppear:
                state.names = catalog.cached().names
                state.importOffer = sync.importOffer()
                return .merge(
                    .send(.loaded(store.all())),
                    // 进来就和服务端对一下（换手机、在别处记的会出现在这里），对完再读一遍
                    .run { send in
                        _ = await sync.run()
                        await send(.synced)
                    }
                )

            case .synced:
                state.names = catalog.cached().names
                return .send(.loaded(store.all()))

            case let .loaded(entries):
                state.stats = DeedLogic.stats(entries, now: now)
                state.todayEntries = DeedLogic.entries(on: now, in: entries)
                return .none

            case .editor(.delegate):
                return .send(.loaded(store.all()))

            case .importTapped:
                let count = sync.queueLocalForImport()
                state.importOffer = 0
                state.toast = count > 0 ? "正在把 \(count) 条放到云端" : nil
                return .none

            case .importDismissed:
                sync.dismissImportOffer()
                state.importOffer = 0
                return .none

            case .binding, .editor, .reminder, .delegate:
                return .none

            case .circleTapped:
                return .send(.delegate(.openCircle))

            case .paperTapped:
                return .send(.delegate(.openPaper))

            case let .editTapped(entry):
                return .send(.delegate(.edit(entry)))

            case .historyTapped:
                return .send(.delegate(.openHistory))

            case .weeklyTapped:
                return .send(.delegate(.openWeekly))
            }
        }
    }
}

public struct DeedView: View {
    @Perception.Bindable var store: StoreOf<DeedFeature>

    public init(store: StoreOf<DeedFeature>) {
        self.store = store
    }

    public var body: some View {
        WithPerceptionTracking {
            ScrollView {
                VStack(spacing: 10) {
                    StatsCard(unit: "条", todayTitle: "今日记录", stats: store.stats)
                    if store.importOffer > 0 { importCard }
                    DeedEditorCard(store: store.scope(state: \.editor, action: \.editor))
                    today
                    ReminderSettingsView(store: store.scope(state: \.reminder, action: \.reminder))
                        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
                    links
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
            .htzPage("善本")
            .htzToast($store.toast)
            .onAppear { store.send(.onAppear) }
        }
    }

    /// 旧版记的那些只在这台手机上。问一次要不要放到云端；放上去的默认还是只有自己看得到。
    private var importCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("把这台手机上的 \(store.importOffer) 条善本放到云端？")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(HTZColor.title)
            Text("放上去之后，换手机、重装 App 都不会丢。放上去的这些默认只有你自己看得到，想分享的再一条条改。")
                .font(.system(size: 13))
                .foregroundColor(HTZColor.secondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button("放到云端") { store.send(.importTapped) }
                    .buttonStyle(HTZPrimaryButtonStyle())
                Button("先不用") { store.send(.importDismissed) }
                    .font(.system(size: 15))
                    .foregroundColor(HTZColor.secondary)
                    .buttonStyle(.plain)
                    .frame(minWidth: 72)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    @ViewBuilder
    private var today: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("今天记下的")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(HTZColor.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 6)
            if store.todayEntries.isEmpty {
                // Neutral on purpose: no nudging when nothing is written.
                Text("想记的时候再记，不记也没关系。")
                    .font(.system(size: 14))
                    .foregroundColor(HTZColor.hint)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
            } else {
                ForEach(Array(store.todayEntries.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { HTZDivider() }
                    Button { store.send(.editTapped(entry)) } label: {
                        DeedRow(entry: entry, names: store.names)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    private var links: some View {
        VStack(spacing: 0) {
            Button { store.send(.circleTapped) } label: {
                HTZMenuRow(icon: "person.2", title: "善本圈", value: "看看同学们做的善")
            }
            .buttonStyle(.plain)
            HTZDivider(leading: 52)
            Button { store.send(.paperTapped) } label: {
                HTZMenuRow(icon: "camera", title: "纸质善本", value: "把手写的拍下来")
            }
            .buttonStyle(.plain)
            HTZDivider(leading: 52)
            Button { store.send(.historyTapped) } label: {
                HTZMenuRow(icon: "clock", title: "历史记录", value: "共 \(store.stats.total) 条")
            }
            .buttonStyle(.plain)
            HTZDivider(leading: 52)
            Button { store.send(.weeklyTapped) } label: {
                HTZMenuRow(icon: "calendar", title: "每周善行小结")
            }
            .buttonStyle(.plain)
            HTZDivider(leading: 52)
            NavigationLink {
                DeedHelpView()
            } label: {
                HTZMenuRow(icon: "questionmark.circle", title: "怎么记善")
            }
            .buttonStyle(.plain)
        }
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }
}

extension DeedEntry {
    struct ListStatus: Equatable {
        let text: String
        let warn: Bool
    }

    /// 列表里每条只显示一个状态，挑最要紧的：没发成功 > 等着发 > 只在本机 > 私密。
    var listStatus: ListStatus? {
        switch sync {
        case .rejected: return ListStatus(text: "没能同步", warn: true)
        case .pendingCreate, .pendingUpdate: return ListStatus(text: "待同步", warn: false)
        case .localOnly: return ListStatus(text: "仅本机", warn: false)
        case .synced, .pendingDelete: return visibility == .private ? ListStatus(text: "私密", warn: false) : nil
        }
    }
}

struct DeedRow: View {
    let entry: DeedEntry
    var showsDay = false
    /// 分类、标签 id → 名字。
    var names: [String: String] = [:]

    /// 这一条要显示的分类名：新字段优先，老记录退回到四施标签。
    private var categoryNames: [String] {
        let fromIDs = entry.categoryIDs.compactMap { names[$0] }
        if !fromIDs.isEmpty { return fromIDs }
        return entry.kind.map { [$0.title] } ?? []
    }

    private var status: DeedEntry.ListStatus? { entry.listStatus }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.content)
                    .font(.system(size: 15))
                    .foregroundColor(HTZColor.title)
                    .lineSpacing(3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    ForEach(categoryNames, id: \.self) { name in
                        Text(name)
                            .font(.system(size: 11))
                            .foregroundColor(HTZColor.statsAccent)
                            .padding(.horizontal, 8)
                            .frame(height: 20)
                            .background(Capsule().fill(HTZColor.warm.opacity(0.6)))
                    }
                    if !entry.photos.isEmpty {
                        Label("\(entry.photos.count)", systemImage: "photo")
                            .font(.system(size: 11))
                            .foregroundColor(HTZColor.hint)
                    }
                    if let status {
                        Text(status.text)
                            .font(.system(size: 11))
                            .foregroundColor(status.warn ? HTZColor.danger : HTZColor.hint)
                    }
                }
            }
            Spacer(minLength: 8)
            Text(showsDay ? "\(NoteCalendar.dayTitle(entry.occurredAt)) \(NoteCalendar.timeText(entry.occurredAt))" : NoteCalendar.timeText(entry.occurredAt))
                .font(.system(size: 12))
                .foregroundColor(HTZColor.hint)
                .monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - History

@Reducer
public struct DeedHistoryFeature {
    @ObservableState
    public struct State: Equatable {
        public var entries: [DeedEntry] = []
        public var stats = NoteStats()
        public var names: [String: String] = [:]
        public init() {}
    }

    public enum Action: Equatable {
        case onAppear
        case synced
        case loaded([DeedEntry])
        case delete(UUID)
        case editTapped(DeedEntry)
        case delegate(Delegate)

        public enum Delegate: Equatable {
            case edit(DeedEntry)
        }
    }

    @Dependency(\.deedStore) var store
    @Dependency(\.deedSync) var sync
    @Dependency(\.deedCatalog) var catalog
    @Dependency(\.date.now) var now

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .onAppear:
                state.names = catalog.cached().names
                return .merge(
                    .send(.loaded(store.all())),
                    .run { send in
                        _ = await sync.run()
                        await send(.synced)
                    }
                )
            case .synced:
                return .send(.loaded(store.all()))
            case let .loaded(entries):
                state.entries = entries.sorted { $0.occurredAt > $1.occurredAt }
                state.stats = DeedLogic.stats(entries, now: now)
                return .none
            case let .delete(id):
                store.remove(id)
                return .send(.loaded(store.all()))
            case let .editTapped(entry):
                return .send(.delegate(.edit(entry)))
            case .delegate:
                return .none
            }
        }
    }
}

public struct DeedHistoryView: View {
    let store: StoreOf<DeedHistoryFeature>

    public init(store: StoreOf<DeedHistoryFeature>) {
        self.store = store
    }

    private struct Day {
        let key: String
        let date: Date
        let entries: [DeedEntry]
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
                    StatsCard(unit: "条", todayTitle: "今日记录", stats: store.stats)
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
                            Button { store.send(.editTapped(entry)) } label: { DeedRow(entry: entry, names: store.names) }
                                .buttonStyle(.plain)
                                .listRowInsets(EdgeInsets())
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
            .htzPage("善本记录")
            .onAppear { store.send(.onAppear) }
        }
    }
}
