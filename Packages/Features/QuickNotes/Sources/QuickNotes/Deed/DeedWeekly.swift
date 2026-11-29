import ComposableArchitecture
import DesignSystem
import Foundation
import SwiftUI
import QuickNotesCore

/// 每周善行小结: the week's entries, counts per tag, and a card the user can choose to share.
/// Nothing is sent anywhere unless the user taps share, and each entry can be left off the card.
@Reducer
public struct DeedWeeklyFeature {
    @ObservableState
    public struct State: Equatable {
        /// 0 = this week, -1 = last week, ...
        public var weekOffset = 0
        public var allEntries: [DeedEntry] = []
        public var weekStart = Date()
        public var weekEntries: [DeedEntry] = []
        /// Entries the user took off the card.
        public var excluded: Set<UUID> = []

        public init() {}

        public var isCurrentWeek: Bool { weekOffset == 0 }
        public var cardEntries: [DeedEntry] { weekEntries.filter { !excluded.contains($0.id) } }
    }

    public enum Action: Equatable {
        case onAppear
        case loaded([DeedEntry])
        case previousWeek
        case nextWeek
        case toggle(UUID)
    }

    @Dependency(\.deedStore) var store
    @Dependency(\.date.now) var now

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .onAppear:
                return .send(.loaded(store.all()))
            case let .loaded(entries):
                state.allEntries = entries
                recompute(&state)
                return .none
            case .previousWeek:
                state.weekOffset -= 1
                state.excluded = []
                recompute(&state)
                return .none
            case .nextWeek:
                guard state.weekOffset < 0 else { return .none }
                state.weekOffset += 1
                state.excluded = []
                recompute(&state)
                return .none
            case let .toggle(id):
                if state.excluded.contains(id) { state.excluded.remove(id) } else { state.excluded.insert(id) }
                return .none
            }
        }
    }

    private func recompute(_ state: inout State) {
        let anchor = NoteCalendar.calendar.date(byAdding: .weekOfYear, value: state.weekOffset, to: now) ?? now
        state.weekStart = NoteCalendar.startOfWeek(anchor)
        state.weekEntries = DeedLogic.entries(inWeekOf: anchor, in: state.allEntries)
    }
}

struct DeedCardPayload: Identifiable {
    let id = UUID()
    let image: UIImage
}

public struct DeedWeeklyView: View {
    let store: StoreOf<DeedWeeklyFeature>
    @State private var payload: DeedCardPayload?

    public init(store: StoreOf<DeedWeeklyFeature>) {
        self.store = store
    }

    public var body: some View {
        WithPerceptionTracking {
            ScrollView {
                VStack(spacing: 10) {
                    weekHeader
                    summary
                    if !store.weekEntries.isEmpty {
                        list
                        Button("生成卡片") { makeCard() }
                            .buttonStyle(HTZPrimaryButtonStyle())
                            .disabled(store.cardEntries.isEmpty)
                            .opacity(store.cardEntries.isEmpty ? 0.4 : 1)
                        Text("卡片只在你点分享时才会发出去；取消勾选的条目不会出现在卡片上。")
                            .font(.system(size: 12))
                            .foregroundColor(HTZColor.hint)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 40)
            }
            .htzPage("每周善行小结")
            .onAppear { store.send(.onAppear) }
            .sheet(item: $payload) { payload in
                DeedCardSheet(image: payload.image)
            }
        }
    }

    private var rangeText: String {
        let end = NoteCalendar.calendar.date(byAdding: .day, value: 6, to: store.weekStart) ?? store.weekStart
        return "\(Self.dayText(store.weekStart)) – \(Self.dayText(end))"
    }

    static func dayText(_ date: Date) -> String {
        let parts = NoteCalendar.calendar.dateComponents([.month, .day], from: date)
        return "\(parts.month ?? 0)月\(parts.day ?? 0)日"
    }

    private var weekHeader: some View {
        HStack {
            Button { store.send(.previousWeek) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            Spacer()
            Text(store.isCurrentWeek ? "本周 \(rangeText)" : rangeText)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(HTZColor.title)
            Spacer()
            Button { store.send(.nextWeek) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }
            .disabled(store.isCurrentWeek)
            .opacity(store.isCurrentWeek ? 0.25 : 1)
        }
        .foregroundColor(HTZColor.title)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    private var summary: some View {
        VStack(spacing: 8) {
            if store.weekEntries.isEmpty {
                Text("这一周还没有记录。")
                    .font(.system(size: 14))
                    .foregroundColor(HTZColor.hint)
                    .padding(.vertical, 12)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(store.weekEntries.count)")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundColor(HTZColor.navTitle)
                    Text("条")
                        .font(.system(size: 13))
                        .foregroundColor(HTZColor.hint)
                }
                let counts = DeedLogic.kindCounts(store.weekEntries)
                if !counts.isEmpty {
                    Text(counts.map { "\($0.kind.title) \($0.count)" }.joined(separator: " · "))
                        .font(.system(size: 13))
                        .foregroundColor(HTZColor.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(Array(store.weekEntries.enumerated()), id: \.element.id) { index, entry in
                if index > 0 { HTZDivider() }
                Button { store.send(.toggle(entry.id)) } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: store.excluded.contains(entry.id) ? "circle" : "checkmark.circle.fill")
                            .font(.system(size: 20))
                            .foregroundColor(store.excluded.contains(entry.id) ? HTZColor.stroke : HTZColor.statsAccent)
                            .padding(.top, 12)
                        DeedRow(entry: entry, showsDay: true)
                            .padding(.leading, -4)
                    }
                    .padding(.leading, 16)
                }
                .buttonStyle(.plain)
            }
        }
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    @MainActor
    private func makeCard() {
        let card = DeedShareCard(
            range: rangeText,
            entries: store.cardEntries.sorted { $0.occurredAt < $1.occurredAt },
            totalThisWeek: store.weekEntries.count
        )
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        if let image = renderer.uiImage {
            payload = DeedCardPayload(image: image)
        }
    }
}

// MARK: - Card

struct DeedShareCard: View {
    let range: String
    let entries: [DeedEntry]
    let totalThisWeek: Int

    private let limit = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("每周善行小结")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(Color(red: 0.2, green: 0.2, blue: 0.2))
                Text(range)
                    .font(.system(size: 13))
                    .foregroundColor(Color(red: 0.55, green: 0.55, blue: 0.55))
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(entries.count)")
                    .font(.system(size: 44, weight: .medium))
                    .foregroundColor(Color(red: 0.75, green: 0.54, blue: 0.29))
                Text("条善行")
                    .font(.system(size: 15))
                    .foregroundColor(Color(red: 0.4, green: 0.4, blue: 0.4))
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(entries.prefix(limit)) { entry in
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(Color(red: 0.75, green: 0.54, blue: 0.29))
                            .frame(width: 5, height: 5)
                            .padding(.top, 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.content)
                                .font(.system(size: 15))
                                .foregroundColor(Color(red: 0.3, green: 0.3, blue: 0.3))
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                            if let kind = entry.kind {
                                Text(kind.title)
                                    .font(.system(size: 11))
                                    .foregroundColor(Color(red: 0.75, green: 0.54, blue: 0.29))
                            }
                        }
                    }
                }
                if entries.count > limit {
                    Text("还有 \(entries.count - limit) 条")
                        .font(.system(size: 13))
                        .foregroundColor(Color(red: 0.55, green: 0.55, blue: 0.55))
                }
            }
            Spacer(minLength: 4)
            Text("黄庭书院 · 善本")
                .font(.system(size: 12))
                .foregroundColor(Color(red: 0.6, green: 0.6, blue: 0.6))
        }
        .padding(24)
        .frame(width: 360, alignment: .leading)
        .background(
            LinearGradient(
                colors: [Color(red: 0.96, green: 0.93, blue: 0.88), .white],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }
}

struct DeedCardSheet: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            ScrollView {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .shadow(color: Color.black.opacity(0.08), radius: 16, y: 8)
                    .padding(24)
            }
            .background(HTZColor.page.ignoresSafeArea())
            .navigationTitle("善行小结卡片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    ShareLink(
                        item: Image(uiImage: image),
                        preview: SharePreview("每周善行小结", image: Image(uiImage: image))
                    ) {
                        Text("分享")
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}
