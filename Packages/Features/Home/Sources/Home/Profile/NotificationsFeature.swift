import ComposableArchitecture
import DesignSystem
import NetworkKit
import SwiftUI
import UserNotifications

@Reducer
public struct NotificationsFeature {
    @ObservableState
    public struct State: Equatable {
        var inbox = NoticeInbox()
        var owner: NoticeAccount?
        var pendingKey: String?
        public var isLoading = false
        var marking: Set<NoticeSource> = []
        public var selected: NoticeItem?
        public var toast: String?

        public init() {}
        var items: [NoticeItem] { inbox.items }
    }

    public enum Action: BindableAction, Equatable {
        case binding(BindingAction<State>)
        case onAppear, more, retry
        case loaded(NoticeAccount, [NoticeSource: Int], NoticeBatch)
        case open(NoticeItem)
        case markAllRead
        case marked(NoticeAccount, NoticeSource, [String]?, Bool)
        case delegate(Delegate)

        public enum Delegate: Equatable {
            case unreadChanged([NoticeSource: Int])
        }
    }

    @Dependency(\.noticeClient) var client
    public init() {}

    public var body: some ReducerOf<Self> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding, .delegate:
                return .none

            case .onAppear, .more, .retry:
                guard let owner = NoticeAccount.current else { state = State(); return .none }
                if let previous = state.owner, owner != previous { state = State() }
                state.owner = owner
                guard !state.isLoading, state.marking.isEmpty else { return .none }
                let requests = action == .more ? state.inbox.next : action == .retry ? state.inbox.retry : NoticeInbox.first
                guard !requests.isEmpty else { return .none }
                state.isLoading = true
                return .run { send in
                    let result = await NoticeBatch.load(requests, account: owner, client: client)
                    await send(.loaded(owner, requests, result))
                }

            case let .loaded(owner, requests, batch):
                guard owner == state.owner, owner == NoticeAccount.current else { return .none }
                state.isLoading = false
                state.inbox.apply(batch, requests: requests)
                let update = Action.delegate(.unreadChanged(state.inbox.counts))
                if let key = state.pendingKey {
                    if let item = state.items.first(where: { $0.key == key }) {
                        state.pendingKey = nil
                        return .merge(
                            .send(update),
                            .run { send in
                                // 等外层 NavigationStack 推入系统通知页的动画结束，再推详情/网页，避免双过渡冲突卡死。
                                try? await Task.sleep(for: .milliseconds(350))
                                await send(.open(item))
                            }
                        )
                    } else if let source = NoticeCatalog.sources.first(where: { key.hasPrefix($0.rawValue + ":") }),
                              batch.pages[source] != nil {
                        // 只翻目标来源，加载失败时保留 pendingKey 供点击重试。
                        if let next = state.inbox.next[source] {
                            state.isLoading = true
                            return .merge(.send(update), .run { send in
                                let request = [source: next]
                                let page = await NoticeBatch.load(request, account: owner, client: client)
                                await send(.loaded(owner, request, page))
                            })
                        }
                        state.pendingKey = nil
                        state.toast = "未找到这条互动，可能已撤回"
                    }
                }
                return .send(update)

            case let .open(item):
                guard let owner = state.owner, owner == NoticeAccount.current,
                      let row = state.items.first(where: { $0.key == item.key }) else { return .none }
                state.selected = row
                guard !row.isRead, !state.marking.contains(row.source) else { return .none }
                state.marking.insert(row.source)
                return mark(owner, row.source, [row.id])

            case .markAllRead:
                guard let owner = state.owner, owner == NoticeAccount.current,
                      state.marking.isEmpty, !state.isLoading else { return .none }
                let ids = state.items.filter { $0.source == .system && !$0.isRead }.map(\.id)
                var effects: [Effect<Action>] = []
                for source in NoticeCatalog.sources where (state.inbox.counts[source] ?? 0) > 0 {
                    state.marking.insert(source)
                    effects.append(mark(owner, source, source == .system ? ids : nil))
                }
                return .merge(effects)

            case let .marked(owner, source, ids, success):
                guard owner == state.owner, owner == NoticeAccount.current else { return .none }
                state.marking.remove(source)
                guard success else {
                    state.toast = source.label + "标记已读失败，请重试"
                    return .none
                }
                state.inbox.mark(source, ids: ids)
                if state.marking.isEmpty && state.selected == nil && state.inbox.unread == 0 {
                    state.toast = "已全部标记为已读"
                }
                return .send(.delegate(.unreadChanged(state.inbox.counts)))
            }
        }
    }

    private func mark(_ owner: NoticeAccount, _ source: NoticeSource, _ ids: [String]?) -> Effect<Action> {
        .run { send in
            do {
                try await client.read(owner, source, ids)
                await send(.marked(owner, source, ids, true))
            } catch {
                await send(.marked(owner, source, ids, false))
            }
        }
    }
}

struct NotificationsView: View {
    @Perception.Bindable var store: StoreOf<NotificationsFeature>
    @State private var canRequestAlerts = false

    var body: some View {
        WithPerceptionTracking {
            List {
                if canRequestAlerts, !NoticeCatalog.interactionSources.isEmpty {
                    Button("开启互动提醒") {
                        Task {
                            let center = UNUserNotificationCenter.current()
                            _ = try? await center.requestAuthorization(options: [.alert, .sound])
                            canRequestAlerts = await center.notificationSettings().authorizationStatus == .notDetermined
                        }
                    }
                    .htzFont(14)
                }
                if !store.inbox.retry.isEmpty {
                    let names = NoticeCatalog.sources.filter { store.inbox.retry[$0] != nil }.map(\.label)
                    Button(names.joined(separator: "、") + "加载失败，点此重试") { store.send(.retry) }
                        .htzFont(13)
                }
                ForEach(store.items, id: \.key) { item in
                    Button { store.send(.open(item)) } label: { NoticeRow(item: item) }
                        .buttonStyle(.plain)
                        .disabled(store.isLoading || store.marking.contains(item.source))
                        .listRowInsets(EdgeInsets())
                }
                if !store.inbox.next.isEmpty {
                    Button("加载更多") { store.send(.more) }
                        .disabled(store.isLoading || !store.marking.isEmpty)
                }
            }
            .listStyle(.plain)
            .overlay {
                if store.isLoading && store.items.isEmpty {
                    ProgressView()
                } else if store.items.isEmpty && store.inbox.retry.isEmpty {
                    HTZEmptyView("暂无通知", image: HTZImage.notification)
                }
            }
            .refreshable { await store.send(.onAppear).finish() }
            .htzPage("系统通知") {
                Button("全部已读") { store.send(.markAllRead) }
                    .disabled(store.inbox.unread == 0 || store.isLoading || !store.marking.isEmpty)
            }
            .navigationDestination(isPresented: Binding(
                get: { store.selected != nil },
                set: { if !$0 { store.send(.binding(.set(\.selected, nil))) } }
            )) {
                if let item = store.selected {
                    if let url = item.destination?.url, let owner = store.owner, let page = NoticePages.interactionPage {
                        page(url, item.source, owner)
                    } else {
                        NoticeDetailView(item: item)
                    }
                }
            }
            .htzToast($store.toast)
            .task {
                canRequestAlerts = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .notDetermined
            }
            .onAppear { store.send(.onAppear) }
        }
    }
}

private struct NoticeRow: View {
    let item: NoticeItem

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(item.isRead ? Color.clear : HTZColor.danger)
                .frame(width: 8, height: 8)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(item.title.isEmpty ? "系统通知" : item.title)
                        .htzFont(15, weight: item.isRead ? .regular : .medium)
                        .foregroundColor(HTZColor.title)
                        .lineLimit(1)
                    Spacer()
                    Text(NoticeDate.short(item.createdAt))
                        .htzFont(11)
                        .foregroundColor(HTZColor.hint)
                }
                Text(item.message)
                    .htzFont(13)
                    .foregroundColor(HTZColor.hint)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(HTZColor.card)
        .contentShape(Rectangle())
    }
}

struct NoticeDetailView: View {
    let item: NoticeItem

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(item.title.isEmpty ? "系统通知" : item.title)
                    .htzFont(18, weight: .semibold)
                    .foregroundColor(HTZColor.title)
                if !item.createdAt.isEmpty {
                    Text(NoticeDate.full(item.createdAt))
                        .htzFont(12)
                        .foregroundColor(HTZColor.hint)
                }
                Text(item.message)
                    .htzFont(15)
                    .foregroundColor(HTZColor.secondary)
                    .lineSpacing(5)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(HTZColor.card, in: RoundedRectangle(cornerRadius: 12))
            .padding(12)
        }
        .htzPage("通知详情")
    }
}

enum NoticeDate {
    /// `created_at` arrives as epoch seconds/milliseconds or an ISO-like string.
    static func date(_ raw: String) -> Date? {
        if let value = Double(raw) {
            return Date(timeIntervalSince1970: value > 10_000_000_000 ? value / 1000 : value)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SSSZ", "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: raw) { return date }
        }
        return nil
    }

    static func short(_ raw: String) -> String {
        guard let date = date(raw) else { return String(raw.prefix(10)) }
        let formatter = DateFormatter()
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "MM-dd"
        return formatter.string(from: date)
    }

    static func full(_ raw: String) -> String {
        guard let date = date(raw) else { return raw }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}
