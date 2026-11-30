import ComposableArchitecture
import DesignSystem
import NetworkKit
import SwiftUI
import QuickNotesCore

/// The 日课 tab, in two parts:
/// - 我的记录: 善本 / 宽两秒 / 黄庭禅观察表. Local, private to the account.
/// - 打卡圈: the 十年持志 每日打卡. It lives on the server and the circle is public, so it is kept
///   apart from the private records and says so.
@Reducer
public struct QuickNotesFeature {
    @Reducer(state: .equatable, action: .equatable)
    public enum Path {
        case deed(DeedFeature)
        case deedHistory(DeedHistoryFeature)
        case deedEdit(DeedEditorFeature)
        case deedWeekly(DeedWeeklyFeature)
        case shanbenWeb(ShanbenWebFeature)
        case wait(WaitFeature)
        case waitHistory(WaitHistoryFeature)
        case observation(ObservationFeature)
        case observationHistory(ObservationHistoryFeature)
        case alarms(AlarmListFeature)
        case practice(PracticeFeature)
        case practiceMonth(PracticeMonthFeature)
        case customize(HubLayoutFeature)
    }

    @ObservableState
    public struct State: Equatable {
        public var path = StackState<Path.State>()
        /// Which parts the settings switches turn on (the app shell keeps these up to date).
        public var showsNotes = true
        public var showsCheckIn = false
        public var deedStats = NoteStats()
        public var waitStats = NoteStats()
        public var waitStage: WaitStage = .wide
        public var observationStats = NoteStats()
        public var checkIn = CheckInStats.Summary()
        public var practiceScore = 0
        public var layout = HubLayout.default
        public var alarmsOn = 0
        public var alarmsTotal = 0

        public init() {}
    }

    public enum Action: Equatable {
        case onAppear
        case flagsChanged(notes: Bool, checkIn: Bool)
        case deedStatsLoaded(NoteStats)
        case waitStatsLoaded(NoteStats)
        case waitStageLoaded(WaitStage)
        case observationStatsLoaded(NoteStats)
        case checkInLoaded(CheckInStats.Summary)
        case alarmsLoaded(on: Int, total: Int)
        case practiceScoreLoaded(Int)
        case layoutLoaded(HubLayout)
        case customizeTapped
        case deedTapped
        case waitTapped
        case observationTapped
        case alarmsTapped
        case practiceTapped
        /// A widget (or any `htznext://quicknotes/…` link) asked for a page.
        case open(QuickNotesLink)
        case path(StackActionOf<Path>)
    }

    private enum CancelID { case checkIn }

    @Dependency(\.deedStore) var deedStore
    @Dependency(\.waitStore) var waitStore
    @Dependency(\.observationStore) var observationStore
    @Dependency(\.alarmStore) var alarmStore
    @Dependency(\.practiceStore) var practiceStore
    @Dependency(\.hubLayout) var hubLayout
    @Dependency(\.library) var library
    @Dependency(\.date.now) var now

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .onAppear:
                return .merge(
                    .send(.deedStatsLoaded(DeedLogic.stats(deedStore.all(), now: now))),
                    .send(.waitStatsLoaded(WaitLogic.stats(waitStore.all(), now: now))),
                    .send(.waitStageLoaded(waitStore.stage() ?? .wide)),
                    .send(.observationStatsLoaded(ObservationSchema.stats(observationStore.all(), now: now))),
                    .send(alarmsLoaded()),
                    .send(practiceScoreLoaded()),
                    .send(.layoutLoaded(hubLayout.load())),
                    loadCheckIn(state)
                )

            case let .flagsChanged(notes, checkIn):
                let turnedOnCheckIn = checkIn && !state.showsCheckIn
                state.showsNotes = notes
                state.showsCheckIn = checkIn
                return turnedOnCheckIn ? loadCheckIn(state) : .none

            case let .deedStatsLoaded(stats):
                state.deedStats = stats
                return .none

            case let .waitStatsLoaded(stats):
                state.waitStats = stats
                return .none

            case let .waitStageLoaded(stage):
                state.waitStage = stage
                return .none

            case let .observationStatsLoaded(stats):
                state.observationStats = stats
                return .none

            case let .layoutLoaded(layout):
                state.layout = layout
                return .none

            case .customizeTapped:
                state.path.append(.customize(HubLayoutFeature.State(showsNotes: state.showsNotes, showsCheckIn: state.showsCheckIn)))
                return .none

            case let .practiceScoreLoaded(score):
                state.practiceScore = score
                return .none

            case let .alarmsLoaded(on, total):
                state.alarmsOn = on
                state.alarmsTotal = total
                return .none

            case let .checkInLoaded(summary):
                state.checkIn = summary
                return .none

            case .deedTapped:
                state.path.append(.deed(DeedFeature.State()))
                return .none

            case .path(.element(_, .deed(.delegate(.openHistory)))):
                state.path.append(.deedHistory(DeedHistoryFeature.State()))
                return .none

            case .path(.element(_, .deed(.delegate(.openWeekly)))):
                state.path.append(.deedWeekly(DeedWeeklyFeature.State()))
                return .none

            case .path(.element(_, .deed(.delegate(.openCircle)))):
                state.path.append(.shanbenWeb(ShanbenWebFeature.State(page: .circle)))
                return .none

            case .path(.element(_, .deed(.delegate(.openPaper)))):
                state.path.append(.shanbenWeb(ShanbenWebFeature.State(page: .paper)))
                return .none

            case let .path(.element(_, .deed(.delegate(.edit(entry))))),
                 let .path(.element(_, .deedHistory(.delegate(.edit(entry))))):
                state.path.append(.deedEdit(DeedEditorFeature.State(editing: entry)))
                return .none

            case let .path(.element(id, .deedEdit(.delegate(.finished(_))))):
                state.path.pop(from: id)
                return .none

            case .waitTapped:
                state.path.append(.wait(WaitFeature.State()))
                return .none

            case .path(.element(_, .wait(.delegate(.openHistory)))):
                state.path.append(.waitHistory(WaitHistoryFeature.State()))
                return .none

            case .observationTapped:
                state.path.append(.observation(ObservationFeature.State()))
                return .none

            case .path(.element(_, .observation(.delegate(.openHistory)))):
                state.path.append(.observationHistory(ObservationHistoryFeature.State()))
                return .none

            case .practiceTapped:
                state.path.append(.practice(PracticeFeature.State()))
                return .none

            case .path(.element(_, .practice(.delegate(.openMonth)))):
                state.path.append(.practiceMonth(PracticeMonthFeature.State()))
                return .none

            case .alarmsTapped:
                state.path.append(.alarms(AlarmListFeature.State()))
                return .none

            case let .open(link):
                // 如果已经在目标页面（且就在日课根的下一层），保留现有页面并刷新数据；
                // 避免同一帧 removeAll + append 同类型 destination 时 SwiftUI NavigationStack 复用视图、
                // 不再触发 onAppear，导致页面显示成全新的空 State。
                if state.path.count == 1, let id = state.path.ids.first {
                    switch (link, state.path[id: id]) {
                    case (.deed, .deed):
                        return .send(.path(.element(id: id, action: .deed(.onAppear))))
                    case (.practice, .practice):
                        return .send(.path(.element(id: id, action: .practice(.onAppear))))
                    case (.wait, .wait):
                        return .send(.path(.element(id: id, action: .wait(.onAppear))))
                    default:
                        break
                    }
                }
                // Start from the 日课 root so the back button always lands somewhere familiar,
                // wherever the student was when they tapped the widget.
                state.path.removeAll()
                switch link {
                case .deed:
                    state.path.append(.deed(DeedFeature.State()))
                    if let id = state.path.ids.last {
                        return .send(.path(.element(id: id, action: .deed(.onAppear))))
                    }
                case .practice:
                    state.path.append(.practice(PracticeFeature.State()))
                    if let id = state.path.ids.last {
                        return .send(.path(.element(id: id, action: .practice(.onAppear))))
                    }
                case .wait:
                    state.path.append(.wait(WaitFeature.State()))
                    if let id = state.path.ids.last {
                        return .send(.path(.element(id: id, action: .wait(.onAppear))))
                    }
                }
                return .none

            case .path:
                return .none
            }
        }
        .forEach(\.path, action: \.path)
    }

    /// Today's 养气功课 score. The widget uses the very same function (`PracticeReader`), so the two
    /// cannot show different numbers.
    private func practiceScoreLoaded() -> Action {
        .practiceScoreLoaded(
            PracticeReader.today(
                days: practiceStore.all(),
                waitEntries: waitStore.all(),
                stage: waitStore.stage() ?? .wide,
                now: now
            ).score
        )
    }

    private func alarmsLoaded() -> Action {
        let alarms = alarmStore.all()
        return .alarmsLoaded(on: alarms.filter(\.isOn).count, total: alarms.count)
    }

    /// Reads the 十年持志 days from the server, only while the check-in part is switched on.
    private func loadCheckIn(_ state: State) -> Effect<Action> {
        guard state.showsCheckIn else { return .none }
        return .run { send in
            let summary = await CheckInStats.load(unionid: AuthManager.shared.unionid ?? "", library: library)
            await send(.checkInLoaded(summary))
        }
        .cancellable(id: CancelID.checkIn, cancelInFlight: true)
    }
}

// MARK: - View

public struct QuickNotesView: View {
    @Perception.Bindable var store: StoreOf<QuickNotesFeature>

    public init(store: StoreOf<QuickNotesFeature>) {
        self.store = store
    }

    public var body: some View {
        WithPerceptionTracking {
            NavigationStack(path: $store.scope(state: \.path, action: \.path)) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        header
                        cards
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 120)
                    .htzReadableWidth(720)
                }
                .refreshable { await store.send(.onAppear).finish() }
                .htzTabRoot()
                .toolbar(.hidden, for: .navigationBar)
                .onAppear { store.send(.onAppear) }
            } destination: { store in
                switch store.case {
                case let .deed(store): DeedView(store: store)
                case let .deedHistory(store): DeedHistoryView(store: store)
                case let .deedEdit(store): DeedEditView(store: store)
                case let .deedWeekly(store): DeedWeeklyView(store: store)
                case let .shanbenWeb(store): ShanbenWebView(store: store)
                case let .wait(store): WaitView(store: store)
                case let .waitHistory(store): WaitHistoryView(store: store)
                case let .observation(store): ObservationView(store: store)
                case let .observationHistory(store): ObservationHistoryView(store: store)
                case let .alarms(store): AlarmListView(store: store)
                case let .practice(store): PracticeView(store: store)
                case let .practiceMonth(store): PracticeMonthView(store: store)
                case let .customize(store): HubLayoutView(store: store)
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text("日课")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(HTZColor.navTitle)
                Text("每天的小功课，想起来就做一点。")
                    .font(.system(size: 13))
                    .foregroundColor(HTZColor.hint)
                Text(privacyNote)
                    .font(.system(size: 12))
                    .foregroundColor(HTZColor.hint)
            }
            Spacer()
            Button { store.send(.customizeTapped) } label: {
                Text("编辑")
                    .font(.system(size: 14))
                    .foregroundColor(HTZColor.statsAccent)
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .background(Capsule().fill(HTZColor.statsAccent.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
            .accessibilityLabel("自定义日课")
        }
        .padding(.horizontal, 4)
        .padding(.top, 20)
        .padding(.bottom, 4)
    }

    private var privacyNote: String {
        if store.showsCheckIn && store.showsNotes { return "记录只有你自己看得到，打卡圈的内容是公开的。" }
        return store.showsCheckIn ? "打卡圈的内容是公开的。" : "记录只有你自己看得到。"
    }

    // MARK: cards

    /// The cards in the student's order, minus the ones they hid.
    @ViewBuilder
    private var cards: some View {
        let items = store.layout.visible(showsNotes: store.showsNotes, showsCheckIn: store.showsCheckIn)
        if items.isEmpty {
            VStack(spacing: 10) {
                Text("日课里的项目都藏起来了")
                    .font(.system(size: 15))
                    .foregroundColor(HTZColor.secondary)
                Button("去打开") { store.send(.customizeTapped) }
                    .buttonStyle(HTZPillButtonStyle())
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
            .background(HTZColor.card)
            .clipShape(RoundedRectangle(cornerRadius: HTZRadius.lg, style: .continuous))
        } else {
            ForEach(items, id: \.self) { item in
                card(for: item)
            }
        }
    }

    @ViewBuilder
    private func card(for item: HubItem) -> some View {
        switch item {
        case .practice:
            RecordCard(
                icon: item.icon,
                tint: HTZColor.statsAccent,
                title: item.title,
                hint: "一日七项，满分 100",
                stats: NoteStats(today: store.practiceScore, total: 0),
                unit: "分",
                goal: 100,
                caption: ScoreCopy.phrase(for: store.practiceScore)
            ) { store.send(.practiceTapped) }
        case .deed:
            RecordCard(
                icon: item.icon,
                tint: HTZColor.trial,
                title: item.title,
                hint: "记下做过的一件好事",
                stats: store.deedStats,
                unit: "条"
            ) { store.send(.deedTapped) }
        case .wait:
            RecordCard(
                icon: item.icon,
                tint: HTZColor.statsAccent,
                title: item.title,
                hint: "\(store.waitStage.title) · \(WaitContent.goalShort(store.waitStage))",
                stats: store.waitStats,
                unit: "次",
                goal: store.waitStage.dailyGoal
            ) { store.send(.waitTapped) }
        case .observation:
            RecordCard(
                icon: item.icon,
                tint: HTZColor.orange,
                title: item.title,
                hint: "看看此刻心里有什么",
                stats: store.observationStats,
                unit: "次"
            ) { store.send(.observationTapped) }
        case .alarms:
            ToolCard(
                icon: item.icon,
                tint: HTZColor.secondary,
                title: item.title,
                hint: store.alarmsTotal == 0 ? "按间隔响铃，最多 9 个" : "已开启 \(store.alarmsOn) 个，共 \(store.alarmsTotal) 个"
            ) { store.send(.alarmsTapped) }
        case .checkIn:
            NavigationLink {
                CheckInPage()
            } label: {
                CheckInCard(summary: store.checkIn)
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Pieces

/// A tool (not a record): icon, name, one line and the way in.
private struct ToolCard: View {
    let icon: String
    let tint: Color
    let title: String
    let hint: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundColor(tint)
                    .frame(width: 44, height: 44)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(HTZColor.title)
                    Text(hint)
                        .font(.system(size: 12))
                        .foregroundColor(HTZColor.hint)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12))
                    .foregroundColor(HTZColor.stroke)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(HTZColor.card)
            .clipShape(RoundedRectangle(cornerRadius: HTZRadius.lg, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// A thin bar for the day's goal.
private struct GoalBar: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(HTZColor.statsTrack)
                Capsule().fill(tint).frame(width: proxy.size.width * fraction)
            }
        }
        .accessibilityHidden(true)
    }
}

/// One of the private modules: what it is on the left, today's and the running count on the right.
private struct RecordCard: View {
    let icon: String
    let tint: Color
    let title: String
    let hint: String
    let stats: NoteStats
    let unit: String
    var goal: Int?
    var caption: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundColor(tint)
                    .frame(width: 44, height: 44)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(HTZColor.title)
                    Text(hint)
                        .font(.system(size: 12))
                        .foregroundColor(HTZColor.hint)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(stats.today)")
                            .font(.system(size: 26, weight: .light))
                            .foregroundColor(HTZColor.navTitle)
                            .monospacedDigit()
                        Text(goal.map { "/ \($0) \(unit)" } ?? unit)
                            .font(.system(size: 11))
                            .foregroundColor(HTZColor.hint)
                    }
                    Text(caption ?? "今日 · 累计 \(stats.total)")
                        .font(.system(size: 11))
                        .foregroundColor(HTZColor.hint)
                        .monospacedDigit()
                    if let goal {
                        GoalBar(fraction: goal > 0 ? min(Double(stats.today) / Double(goal), 1) : 0, tint: tint)
                            .frame(width: 64, height: 4)
                            .padding(.top, 2)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 12))
                    .foregroundColor(HTZColor.stroke)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(HTZColor.card)
            .clipShape(RoundedRectangle(cornerRadius: HTZRadius.lg, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// 每日打卡: the 十年持志 numbers and the last seven days, with the way in to the circle.
private struct CheckInCard: View {
    let summary: CheckInStats.Summary

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Image(systemName: "calendar")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(HTZColor.statsAccent)
                Text("每日打卡")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(HTZColor.title)
                Text("公开")
                    .font(.system(size: 10))
                    .foregroundColor(HTZColor.hint)
                    .padding(.horizontal, 6)
                    .frame(height: 16)
                    .overlay(Capsule().stroke(HTZColor.stroke))
                Spacer()
                if summary.checkedInToday {
                    Label("今日已打卡", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(HTZColor.statsAccent)
                } else {
                    HStack(spacing: 2) {
                        Text("去打卡")
                        Image(systemName: "chevron.right").font(.system(size: 10))
                    }
                    .font(.system(size: 13))
                    .foregroundColor(HTZColor.statsAccent)
                }
            }

            HStack {
                number(summary.continuousDays, "连续打卡", highlight: true)
                number(summary.monthDays, "本月打卡")
                number(summary.totalDays, "累计打卡")
            }

            HStack {
                ForEach(summary.recent) { day in
                    VStack(spacing: 6) {
                        Circle()
                            .fill(day.checked ? HTZColor.statsAccent : HTZColor.statsTrack)
                            .frame(width: 10, height: 10)
                        Text(day.label)
                            .font(.system(size: 11))
                            .foregroundColor(HTZColor.hint)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 10)
            .background(HTZColor.page.opacity(0.6), in: RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
        }
        .padding(16)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.lg, style: .continuous))
    }

    private func number(_ value: Int, _ caption: String, highlight: Bool = false) -> some View {
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(value)")
                    .font(.system(size: 26, weight: .light))
                    .foregroundColor(highlight ? HTZColor.statsAccent : HTZColor.navTitle)
                    .monospacedDigit()
                Text("天")
                    .font(.system(size: 11))
                    .foregroundColor(HTZColor.hint)
            }
            Text(caption)
                .font(.system(size: 12))
                .foregroundColor(HTZColor.hint)
        }
        .frame(maxWidth: .infinity)
    }
}
