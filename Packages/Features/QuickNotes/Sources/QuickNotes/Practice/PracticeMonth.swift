import ComposableArchitecture
import DesignSystem
import QuickNotesCore
import SwiftUI

/// 养气功课 · 本月: calendar of daily scores, the month's total, days and average, and a day's detail.
@Reducer
public struct PracticeMonthFeature {
    @ObservableState
    public struct State: Equatable {
        public var now = Date()
        public var month = NoteCalendar.startOfDay(Date())
        public var selected: Date?
        public var days: [String: PracticeDay] = [:]
        public var waitEntries: [WaitEntry] = []
        public var stage: WaitStage = .wide

        public init() {}

        func record(on day: Date) -> DayRecord {
            PracticeLogic.record(days[NoteCalendar.dayKey(day)], on: day, waitEntries: waitEntries, currentStage: stage, now: now)
        }

        /// Score of a day; a day nothing was filled in for and without any 宽两秒 shows as 0.
        func score(on day: Date) -> Int {
            record(on: day).breakdown.displayTotal
        }

        var monthInterval: DateInterval? { NoteCalendar.calendar.dateInterval(of: .month, for: month) }

        /// Every day of the shown month up to today.
        var scoredDays: [Date] {
            guard let interval = monthInterval else { return [] }
            let today = NoteCalendar.startOfDay(now)
            var result: [Date] = []
            var day = interval.start
            while day < interval.end, day <= today {
                result.append(day)
                guard let next = NoteCalendar.calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
            return result
        }

        var stats: (total: Int, days: Int, average: Double) {
            PracticeLogic.monthStats(
                scores: scoredDays.map(score(on:)),
                elapsedDays: PracticeLogic.elapsedDays(inMonthOf: month, now: now)
            )
        }

        var canGoToNextMonth: Bool {
            guard let current = NoteCalendar.calendar.dateInterval(of: .month, for: now)?.start,
                  let shown = monthInterval?.start else { return false }
            return shown < current
        }
    }

    public enum Action: Equatable {
        case onAppear
        case loaded(days: [PracticeDay], waits: [WaitEntry], stage: WaitStage)
        case previousMonth
        case nextMonth
        case selected(Date)
    }

    @Dependency(\.practiceStore) var store
    @Dependency(\.waitStore) var waitStore
    @Dependency(\.date.now) var now

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .onAppear:
                state.now = now
                if state.selected == nil {
                    state.month = NoteCalendar.calendar.dateInterval(of: .month, for: now)?.start ?? NoteCalendar.startOfDay(now)
                    state.selected = NoteCalendar.startOfDay(now)
                }
                return .send(.loaded(days: store.all(), waits: waitStore.all(), stage: waitStore.stage() ?? .wide))

            case let .loaded(days, waits, stage):
                state.days = Dictionary(uniqueKeysWithValues: days.map { ($0.id, $0) })
                state.waitEntries = waits
                state.stage = stage
                return .none

            case .previousMonth:
                if let previous = NoteCalendar.calendar.date(byAdding: .month, value: -1, to: state.month) {
                    state.month = NoteCalendar.calendar.dateInterval(of: .month, for: previous)?.start ?? previous
                    state.selected = nil
                }
                return .none

            case .nextMonth:
                guard state.canGoToNextMonth,
                      let next = NoteCalendar.calendar.date(byAdding: .month, value: 1, to: state.month)
                else { return .none }
                state.month = NoteCalendar.calendar.dateInterval(of: .month, for: next)?.start ?? next
                state.selected = nil
                return .none

            case let .selected(day):
                state.selected = NoteCalendar.startOfDay(day)
                return .none
            }
        }
    }
}

public struct PracticeMonthView: View {
    let store: StoreOf<PracticeMonthFeature>

    public init(store: StoreOf<PracticeMonthFeature>) {
        self.store = store
    }

    public var body: some View {
        WithPerceptionTracking {
            let stats = store.stats
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    monthHeader
                    HStack(spacing: 10) {
                        statCard("\(stats.total)", "总分")
                        statCard("\(stats.days)", "天数")
                        statCard(stats.days == 0 ? "—" : PracticeView.formatScore(stats.average), "平均分")
                    }
                    calendar
                    detail
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 40)
            }
            .htzPage("本月功课")
            .onAppear { store.send(.onAppear) }
        }
    }

    private var monthTitle: String {
        let parts = NoteCalendar.calendar.dateComponents([.year, .month], from: store.month)
        return "\(parts.year ?? 0) 年 \(parts.month ?? 0) 月"
    }

    private var monthHeader: some View {
        HStack {
            Button { store.send(.previousMonth) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            Spacer()
            Text(monthTitle)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(HTZColor.title)
            Spacer()
            Button { store.send(.nextMonth) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }
            .disabled(!store.canGoToNextMonth)
            .opacity(store.canGoToNextMonth ? 1 : 0.25)
        }
        .foregroundColor(HTZColor.title)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    private func statCard(_ value: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 26, weight: .light))
                .foregroundColor(HTZColor.navTitle)
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(label)
                .font(.system(size: 12))
                .foregroundColor(HTZColor.hint)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    // MARK: calendar

    private var calendar: some View {
        let cells = gridDays
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        return VStack(spacing: 8) {
            HStack {
                ForEach(["日", "一", "二", "三", "四", "五", "六"], id: \.self) { name in
                    Text(name)
                        .font(.system(size: 11))
                        .foregroundColor(HTZColor.hint)
                        .frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, date in
                    if let date { cell(date) } else { Color.clear.frame(height: 48) }
                }
            }
        }
        .padding(12)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    private var gridDays: [Date?] {
        guard let interval = store.monthInterval else { return [] }
        let leading = NoteCalendar.calendar.component(.weekday, from: interval.start) - 1
        var result: [Date?] = Array(repeating: nil, count: leading)
        var day = interval.start
        while day < interval.end {
            result.append(day)
            guard let next = NoteCalendar.calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result
    }

    private func cell(_ date: Date) -> some View {
        let number = NoteCalendar.calendar.component(.day, from: date)
        let isFuture = date > NoteCalendar.startOfDay(store.now)
        let score = isFuture ? 0 : store.state.score(on: date)
        let isSelected = store.selected.map { NoteCalendar.isSameDay($0, date) } ?? false
        let isToday = NoteCalendar.isSameDay(date, store.now)
        return Button { store.send(.selected(date)) } label: {
            VStack(spacing: 2) {
                Text("\(number)")
                    .font(.system(size: 11, weight: isToday ? .bold : .regular))
                    .foregroundColor(isToday ? HTZColor.statsAccent : HTZColor.hint)
                Text(score > 0 ? "\(score)" : " ")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(HTZColor.navTitle)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(
                RoundedRectangle(cornerRadius: HTZRadius.sm, style: .continuous)
                    .fill(isSelected ? HTZColor.statsAccent.opacity(0.14) : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: day detail

    @ViewBuilder
    private var detail: some View {
        if let selected = store.selected {
            let record = store.state.record(on: selected)
            let breakdown = record.breakdown
            VStack(alignment: .leading, spacing: 10) {
                Text("\(PracticeView.dayLabel(selected))  \(breakdown.displayTotal)")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(HTZColor.navTitle)
                if breakdown.displayTotal == 0 {
                    Text("这一日还没记")
                        .font(.system(size: 13))
                        .foregroundColor(HTZColor.hint)
                } else {
                    ForEach(PracticeKind.allCases) { kind in
                        HStack {
                            Text(kind.title)
                                .foregroundColor(HTZColor.title)
                            Spacer()
                            Text("\(PracticeView.formatScore(breakdown.points(for: kind))) / \(PracticeView.formatScore(kind.maxScore))")
                                .foregroundColor(HTZColor.statsAccent)
                                .monospacedDigit()
                        }
                        .font(.system(size: 14))
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HTZColor.card)
            .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
        }
    }
}
