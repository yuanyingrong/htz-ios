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
        case shanbenWeb(ShanbenWebFeature)
        case wait(WaitFeature)
        case waitHistory(WaitHistoryFeature)
        case observation(ObservationFeature)
        case observationHistory(ObservationHistoryFeature)
        case alarms(AlarmListFeature)
        case practice(PracticeFeature)
        case customize(HubLayoutFeature)
        case checkIn(CheckInFeature)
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
        case checkInTapped
        /// 首页快捷入口：回到日课根再打开对应页面。
        case openShortcut(HomeDailyShortcut)
        /// A widget (or any `htznext://quicknotes/…` link) asked for a page.
        case open(QuickNotesLink)
        case path(StackActionOf<Path>)
    }

    private enum CancelID { case checkIn }

    @Dependency(\.shanbenStats) var shanbenStats
    @Dependency(\.waitStore) var waitStore
    @Dependency(\.observationStore) var observationStore
    @Dependency(\.alarmStore) var alarmStore
    @Dependency(\.practiceStore) var practiceStore
    @Dependency(\.hubLayout) var hubLayout
    @Dependency(\.library) var library
    @Dependency(\.academy) var academy
    @Dependency(\.date.now) var now

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .onAppear:
                return .merge(
                    loadDeedStats(),
                    .send(.waitStatsLoaded(WaitLogic.stats(waitStore.all(), stage: waitStore.stage() ?? .wide, now: now))),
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
                state.path.append(.shanbenWeb(ShanbenWebFeature.State()))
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


            case .alarmsTapped:
                state.path.append(.alarms(AlarmListFeature.State(showsTimer: PracticeTimer.current.isPending)))
                return .none

            case .checkInTapped:
                guard state.showsCheckIn else { return .none }
                state.path.append(.checkIn(CheckInFeature.State()))
                return .none

            case let .openShortcut(shortcut):
                switch shortcut {
                case .checkIn:
                    guard state.showsCheckIn else { return .none }
                    state.path.removeAll()
                    state.path.append(.checkIn(CheckInFeature.State()))
                case .wait:
                    guard state.showsNotes else { return .none }
                    return .send(.open(.wait))
                case .practice:
                    guard state.showsNotes else { return .none }
                    return .send(.open(.practice))
                case .deed:
                    guard state.showsNotes else { return .none }
                    return .send(.open(.deed))
                }
                return .none

            case let .open(link):
                // 如果已经在目标页面（且就在日课根的下一层），保留现有页面并刷新数据；
                // 避免同一帧 removeAll + append 同类型 destination 时 SwiftUI NavigationStack 复用视图、
                // 不再触发 onAppear，导致页面显示成全新的空 State。
                if state.path.count == 1, let id = state.path.ids.first {
                    switch (link, state.path[id: id]) {
                    case (.deed, .shanbenWeb):
                        return .none
                    case (.practice, .practice):
                        return .send(.path(.element(id: id, action: .practice(.onAppear))))
                    case (.wait, .wait):
                        return .send(.path(.element(id: id, action: .wait(.onAppear))))
                    case (.timer, .alarms):
                        return .send(.path(.element(id: id, action: .alarms(.timerRequested))))
                    default:
                        break
                    }
                }
                // Start from the 日课 root so the back button always lands somewhere familiar,
                // wherever the student was when they tapped the widget.
                state.path.removeAll()
                switch link {
                case .deed:
                    state.path.append(.shanbenWeb(ShanbenWebFeature.State()))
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
                case .timer:
                    state.path.append(.alarms(AlarmListFeature.State(showsTimer: true)))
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
    /// 善本在服务端：回到日课首页时取一次今日 / 累计条数。取不到（没网、没登录）就保持原来显示的，不归零。
    private func loadDeedStats() -> Effect<Action> {
        .run { [shanbenStats] send in
            if let stats = await shanbenStats.load() {
                await send(.deedStatsLoaded(stats))
            }
        }
    }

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
            let summary = await CheckInStats.load(unionid: AuthManager.shared.unionid ?? "", academy: academy)
            await send(.checkInLoaded(summary))
        }
        .cancellable(id: CancelID.checkIn, cancelInFlight: true)
    }
}

// MARK: - View

public struct QuickNotesView: View {
    @Perception.Bindable var store: StoreOf<QuickNotesFeature>
    @State private var showsLevelInfo = false

    private let interactionCount: Int
    private let openInteractions: () -> Void

    public init(store: StoreOf<QuickNotesFeature>, interactionCount: Int = 0, openInteractions: @escaping () -> Void = {}) {
        self.store = store
        self.interactionCount = interactionCount
        self.openInteractions = openInteractions
    }

    public var body: some View {
        WithPerceptionTracking {
            NavigationStack(path: $store.scope(state: \.path, action: \.path)) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        header
                        if interactionCount > 0 {
                            Button(action: openInteractions) {
                                HStack(spacing: 8) {
                                    Circle().fill(HTZColor.danger).frame(width: 8, height: 8)
                                    Text("打卡圈和善本圈有 \(interactionCount) 条未读互动").htzFont(14)
                                    Spacer()
                                    Image(systemName: "chevron.right").htzFont(12)
                                }
                                .foregroundColor(HTZColor.title)
                                .padding(14)
                                .background(HTZColor.card)
                                .clipShape(RoundedRectangle(cornerRadius: HTZRadius.lg))
                            }
                            .buttonStyle(.plain)
                        }
                        cards
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 120)
                    .htzReadableWidth(720)
                }
                .refreshable { await store.send(.onAppear).finish() }
                .sheet(isPresented: $showsLevelInfo) {
                    WithPerceptionTracking {
                        CheckInLevelSheet(info: store.checkIn.level)
                    }
                }
                .htzStatusBarBackdrop()
                .htzTabRoot()
                .toolbar(.hidden, for: .navigationBar)
                .onAppear { store.send(.onAppear) }
            } destination: { store in
                switch store.case {
                case let .shanbenWeb(store): ShanbenWebView(store: store)
                case let .wait(store): WaitView(store: store)
                case let .waitHistory(store): WaitHistoryView(store: store)
                case let .observation(store): ObservationView(store: store)
                case let .observationHistory(store): ObservationHistoryView(store: store)
                case let .alarms(store): AlarmListView(store: store)
                case let .practice(store): PracticeView(store: store)
                case let .customize(store): HubLayoutView(store: store)
                case .checkIn: CheckInPage()
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text("日课")
                    .htzFont(24, weight: .semibold)
                    .foregroundColor(HTZColor.navTitle)
                Text("每天的小功课，想起来就做一点。")
                    .htzFont(13)
                    .foregroundColor(HTZColor.hint)
            }
            Spacer()
            Button { store.send(.customizeTapped) } label: {
                Text("编辑")
                    .htzFont(14)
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

    // MARK: cards

    /// The cards in the student's order, minus the ones they hid.
    @ViewBuilder
    private var cards: some View {
        let items = store.layout.visible(showsNotes: store.showsNotes, showsCheckIn: store.showsCheckIn)
        if items.isEmpty {
            VStack(spacing: 10) {
                Text("日课里的项目都藏起来了")
                    .htzFont(15)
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
                tint: HTZColor.statsAccent,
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
                // 第一阶段的阶段名和卡片标题相同，不重复写。
                hint: store.waitStage.title == item.title
                    ? WaitContent.goalShort(store.waitStage)
                    : "\(store.waitStage.title) · \(WaitContent.goalShort(store.waitStage))",
                stats: store.waitStats,
                unit: "次",
                goal: store.waitStage.dailyGoal
            ) { store.send(.waitTapped) }
        case .observation:
            RecordCard(
                icon: item.icon,
                tint: HTZColor.statsAccent,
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
            CheckInCard(
                summary: store.checkIn,
                onOpen: { store.send(.checkInTapped) },
                onLevel: { showsLevelInfo = true }
            )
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
                    .htzFont(20, weight: .medium)
                    .foregroundColor(tint)
                    .frame(width: 44, height: 44)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .htzFont(16, weight: .medium)
                        .foregroundColor(HTZColor.title)
                    Text(hint)
                        .htzFont(12)
                        .foregroundColor(HTZColor.hint)
                }
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(HTZColor.card)
            .clipShape(RoundedRectangle(cornerRadius: HTZRadius.lg, style: .continuous))
        }
        .buttonStyle(HTZCardButtonStyle())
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
                    .htzFont(20, weight: .medium)
                    .foregroundColor(tint)
                    .frame(width: 44, height: 44)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .htzFont(16, weight: .medium)
                        .foregroundColor(HTZColor.title)
                    Text(hint)
                        .htzFont(12)
                        .foregroundColor(HTZColor.hint)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(stats.today)")
                            .htzFont(26, weight: .light)
                            .foregroundColor(HTZColor.navTitle)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: stats.today)
                        Text(goal.map { "/ \($0) \(unit)" } ?? unit)
                            .htzFont(11)
                            .foregroundColor(HTZColor.hint)
                    }
                    Text(caption ?? "今日 · 累计 \(stats.total)")
                        .htzFont(11)
                        .foregroundColor(HTZColor.hint)
                        .monospacedDigit()
                    if let goal {
                        GoalBar(fraction: goal > 0 ? min(Double(stats.today) / Double(goal), 1) : 0, tint: tint)
                            .frame(width: 64, height: 4)
                            .padding(.top, 2)
                            .animation(.spring(response: 0.5, dampingFraction: 0.8), value: stats.today)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(HTZColor.card)
            .clipShape(RoundedRectangle(cornerRadius: HTZRadius.lg, style: .continuous))
        }
        .buttonStyle(HTZCardButtonStyle())
        .accessibilityElement(children: .combine)
    }
}

/// 每日打卡: the 十年持志 numbers and the last seven days, with the way in to the circle.
private struct CheckInCard: View {
    let summary: CheckInStats.Summary
    let onOpen: () -> Void
    let onLevel: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Button(action: onOpen) { overview }
                .buttonStyle(HTZPressButtonStyle())
            if summary.totalDays > 0 { growthTable }
            Button(action: onOpen) { recentDays }
                .buttonStyle(HTZPressButtonStyle())
        }
        .padding(16)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.lg, style: .continuous))
    }

    /// 本月 / 今年的长养、精进、累乘。累乘等级（历史最高、只升不降，只在自己的打卡页显示）
    /// 放在累乘表头上，点整张表看说明；没到 1 级只放说明图标，不写「0 级」。
    private var growthTable: some View {
        Button(action: onLevel) {
            VStack(spacing: 8) {
                HStack(spacing: 0) {
                    Color.clear.frame(width: 40, height: 1)
                    columnTitle("长养")
                    columnTitle("精进")
                    HStack(spacing: 4) {
                        Text("累乘")
                            .htzFont(11)
                            .foregroundColor(HTZColor.hint)
                        if summary.level.level >= 1 {
                            Text(CheckInLevel.name(for: summary.level.level))
                                .htzFont(10, weight: .semibold)
                                .foregroundColor(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(HTZColor.statsAccent))
                        } else {
                            Image(systemName: "info.circle")
                                .htzFont(11)
                                .foregroundColor(HTZColor.hint)
                        }
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                }
                growthRow("本月", summary.monthGrowth)
                growthRow("今年", summary.yearGrowth)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .background(HTZColor.page.opacity(0.6), in: RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(HTZPressButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(
            CheckInGrowth.line(summary.monthGrowth, label: "本月") + "；"
                + CheckInGrowth.line(summary.yearGrowth, label: "今年")
                + (summary.level.level >= 1 ? "；累乘等级 \(CheckInLevel.name(for: summary.level.level))" : "；累乘等级说明")
        )
    }

    private func columnTitle(_ title: String) -> some View {
        Text(title)
            .htzFont(11)
            .foregroundColor(HTZColor.hint)
            .frame(maxWidth: .infinity)
    }

    private func growthRow(_ label: String, _ period: CheckInGrowth.Period) -> some View {
        HStack(spacing: 0) {
            Text(label)
                .htzFont(12)
                .foregroundColor(HTZColor.hint)
                .frame(width: 40, alignment: .leading)
            if period.checked == 0 {
                Text("今天走出第一步")
                    .htzFont(12)
                    .foregroundColor(HTZColor.statsAccent)
                    .frame(maxWidth: .infinity)
            } else {
                growthCell("\(period.growthDays)", unit: "天")
                growthCell(period.advanceDays > 0 ? "\(period.advanceDays)" : "—", unit: period.advanceDays > 0 ? "天" : "")
                // 累乘低于 1 不报数字。
                growthCell(period.factor >= 1 ? "×" + CheckInGrowth.factorText(period.factor) : "—", unit: "", highlight: true)
            }
        }
    }

    private func growthCell(_ value: String, unit: String, highlight: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text(value)
                .htzFont(15, weight: .medium)
                .foregroundColor(highlight ? HTZColor.statsAccent : HTZColor.title)
                .monospacedDigit()
            Text(unit)
                .htzFont(10)
                .foregroundColor(HTZColor.hint)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity)
    }

    private var overview: some View {
        VStack(spacing: 14) {
            HStack {
                Image(systemName: "calendar")
                    .htzFont(16, weight: .medium)
                    .foregroundColor(HTZColor.statsAccent)
                Text("每日打卡")
                    .htzFont(16, weight: .medium)
                    .foregroundColor(HTZColor.title)
                Text("公开")
                    .htzFont(10)
                    .foregroundColor(HTZColor.hint)
                    .padding(.horizontal, 6)
                    .frame(height: 16)
                    .overlay(Capsule().stroke(HTZColor.stroke))
                Spacer()
                if summary.checkedInToday {
                    Label("今日已打卡", systemImage: "checkmark.circle.fill")
                        .htzFont(12)
                        .foregroundColor(HTZColor.statsAccent)
                } else {
                    HStack(spacing: 2) {
                        Text("去打卡")
                        Image(systemName: "chevron.right").htzFont(10)
                    }
                    .htzFont(13)
                    .foregroundColor(HTZColor.statsAccent)
                }
            }

            HStack(alignment: .bottom, spacing: 0) {
                number(summary.continuousDays, "连续打卡", highlight: true)
                number(summary.monthDays, "本月打卡")
                number(summary.totalDays, "累计打卡")
            }
        }
        .contentShape(Rectangle())
    }

    private var recentDays: some View {
        HStack(spacing: 0) {
            ForEach(summary.recent) { day in
                VStack(spacing: 6) {
                    Circle()
                        .fill(day.checked ? HTZColor.statsAccent : HTZColor.statsTrack)
                        .frame(width: 10, height: 10)
                    Text(day.label)
                        .htzFont(11)
                        .foregroundColor(HTZColor.hint)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 10)
        .background(HTZColor.page.opacity(0.6), in: RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
        .contentShape(Rectangle())
    }

    private func number(_ value: Int, _ caption: String, highlight: Bool = false) -> some View {
        VStack(alignment: .center, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(value)")
                    .htzFont(26, weight: .light)
                    .foregroundColor(highlight ? HTZColor.statsAccent : HTZColor.navTitle)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text("天")
                    .htzFont(11)
                    .foregroundColor(HTZColor.hint)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            Text(caption)
                .htzFont(12)
                .foregroundColor(HTZColor.hint)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

/// 累乘等级说明：六级各自的条件，点亮的往上说；等级取历史最高、只升不降。
private struct CheckInLevelSheet: View {
    let info: CheckInLevel.Info

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("累乘等级")
                    .htzFont(17, weight: .semibold)
                    .foregroundColor(HTZColor.navTitle)
                    .padding(.top, 24)
                Text("按一年的长养累乘点亮等级。等级取历史上达到过的最高一级，新的一年累乘重新开始，已点亮的等级会一直保留。")
                    .htzFont(13)
                    .foregroundColor(HTZColor.hint)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                    .padding(.bottom, 8)
                ForEach(CheckInLevel.rules()) { rule in
                    let on = rule.level <= info.level
                    HStack(alignment: .center, spacing: 12) {
                        Text("\(rule.level)")
                            .htzFont(13, weight: .medium)
                            .foregroundColor(on ? .white : HTZColor.hint)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(on ? HTZColor.statsAccent : HTZColor.statsTrack))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(rule.name)
                                .htzFont(15, weight: .medium)
                                .foregroundColor(on ? HTZColor.title : HTZColor.hint)
                            Text(rule.rule)
                                .htzFont(12)
                                .foregroundColor(HTZColor.hint)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        if on {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(HTZColor.statsAccent)
                        }
                    }
                    .padding(.vertical, 10)
                    .accessibilityElement(children: .combine)
                    HTZDivider(leading: 0)
                }
                if info.thisYearFactor > 1 {
                    Text("今年的累乘 ×\(CheckInGrowth.factorText(info.thisYearFactor))")
                        .htzFont(13)
                        .foregroundColor(HTZColor.statsAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 14)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HTZColor.card.ignoresSafeArea())
        .presentationDetents([.medium, .large])
    }
}
