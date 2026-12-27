import ComposableArchitecture
import DesignSystem
import NetworkKit
import PlayerFeature
import SwiftUI

@Reducer
public struct ProfileFeature {
    @Reducer(state: .equatable, action: .equatable)
    public enum Path {
        case userInfo(UserInfoFeature)
        case bindPhone(BindPhoneFeature)
        case favorites(FavoritesFeature)
        case history(HistoryFeature)
        case downloads(DownloadsFeature)
        case notifications(NotificationsFeature)
        case settings(SettingsFeature)
        case feedback(FeedbackFeature)
    }

    @ObservableState
    public struct State: Equatable {
        public var profile = UserProfile()
        public var noticeCounts: [NoticeSource: Int] = [:]
        public var unreadNotices: Int { noticeCounts.values.reduce(0, +) }
        public var interactionCount: Int {
            NoticeCatalog.interactionSources.reduce(0) { $0 + (noticeCounts[$1] ?? 0) }
        }
        var noticeOwner: NoticeAccount?
        var lastCheck: Date?
        public var study = HomeStats.study(durations: [:], completed: 0)
        public var path = StackState<Path.State>()
        public var didLogout = false

        public init() {}
    }

    public enum Action: Equatable {
        case onAppear
        case profileLoaded(UserProfile)
        case refreshNotices
        case noticeSessionEnded
        case unreadLoaded(NoticeAccount, NoticeBatch)
        case interactionTapped(String?)
        case studyLoaded(HomeStats.Study)
        case headerTapped
        case favoritesTapped
        case historyTapped
        case downloadsTapped
        case notificationsTapped
        case feedbackTapped
        case settingsTapped
        case logoutHandled
        case path(StackActionOf<Path>)
        case delegate(Delegate)

        public enum Delegate: Equatable {
            case logout
        }
    }

    @Dependency(\.library) var library
    @Dependency(\.noticeClient) var notices
    private enum CancelID { case unread }

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .onAppear:
                return .merge(
                    .run { send in
                        if let profile = try? await library.profile() {
                            await send(.profileLoaded(profile))
                        }
                    },
                    .send(.refreshNotices),
                    .run { send in
                        await send(.studyLoaded(await HomeStats.loadStudy(unionid: AuthManager.shared.unionid ?? "", library: library)))
                    }
                )

            case .logoutHandled:
                state.didLogout = false
                state.profile = UserProfile()
                return .send(.noticeSessionEnded)

            case .noticeSessionEnded:
                state.noticeCounts = [:]
                state.lastCheck = nil
                state.noticeOwner = nil
                state.path.removeAll()
                return .cancel(id: CancelID.unread)

            case let .profileLoaded(profile):
                state.profile = profile
                return .none

            case let .studyLoaded(study):
                state.study = study
                return .none

            case .feedbackTapped:
                state.path.append(.feedback(FeedbackFeature.State()))
                return .none

            case .refreshNotices:
                guard let owner = NoticeAccount.current else { return .none }
                if state.noticeOwner != owner {
                    state.noticeOwner = owner
                    state.noticeCounts = [:]
                    state.lastCheck = nil
                }
                if let id = state.path.ids.last, case let .notifications(inbox) = state.path[id: id] {
                    guard inbox.selected == nil else { return .none }
                    return .send(.path(.element(id: id, action: .notifications(.onAppear))))
                }
                if let last = state.lastCheck, (0..<300).contains(Date().timeIntervalSince(last)) { return .none }
                state.lastCheck = Date()
                return .run { send in
                    let batch = await NoticeBatch.load(NoticeInbox.first, account: owner, client: notices)
                    await send(.unreadLoaded(owner, batch))
                }
                .cancellable(id: CancelID.unread, cancelInFlight: true)

            case let .unreadLoaded(owner, batch):
                guard state.noticeOwner == owner, owner == NoticeAccount.current else { return .none }
                if !batch.failed.isEmpty { state.lastCheck = nil }
                for (source, page) in batch.pages { state.noticeCounts[source] = page.unread }
                return .run { _ in await InteractionAlerts.shared.notify(batch, account: owner) }

            case .headerTapped:
                state.path.append(.userInfo(UserInfoFeature.State(profile: state.profile)))
                return .none

            case .favoritesTapped:
                state.path.append(.favorites(FavoritesFeature.State()))
                return .none

            case .historyTapped:
                state.path.append(.history(HistoryFeature.State()))
                return .none

            case .downloadsTapped:
                state.path.append(.downloads(DownloadsFeature.State()))
                return .none

            case .notificationsTapped:
                return .send(.interactionTapped(nil))

            case let .interactionTapped(key):
                var inbox = NotificationsFeature.State()
                inbox.owner = NoticeAccount.current
                inbox.pendingKey = key
                state.lastCheck = nil
                state.path.removeAll()
                state.path.append(.notifications(inbox))
                return .cancel(id: CancelID.unread)

            case .settingsTapped:
                state.path.append(.settings(SettingsFeature.State()))
                return .none

            case let .path(.element(_, .userInfo(.delegate(.profileChanged(profile))))):
                state.profile = profile
                return .none

            case let .path(.element(_, .userInfo(.delegate(.bindPhone(phone))))):
                state.path.append(.bindPhone(BindPhoneFeature.State(phone: phone)))
                return .none

            case let .path(.element(_, .bindPhone(.delegate(.bound(phone))))):
                state.profile.mobile = phone
                for id in state.path.ids {
                    if case var .userInfo(info) = state.path[id: id] {
                        info.profile.mobile = phone
                        state.path[id: id] = .userInfo(info)
                    }
                }
                return .none

            case let .path(.element(_, .notifications(.delegate(.unreadChanged(count))))):
                state.noticeCounts.merge(count) { _, new in new }
                let owner = state.noticeOwner
                return .run { @MainActor _ in
                    guard owner == NoticeAccount.current else { return }
                    for source in NoticeCatalog.interactionSources where count[source] == 0 {
                        InteractionAlerts.shared.clear(source)
                    }
                }

            case .path(.element(_, .settings(.delegate(.logout)))):
                state.path.removeAll()
                state.didLogout = true
                return .send(.delegate(.logout))

            case .path, .delegate:
                return .none
            }
        }
        .forEach(\.path, action: \.path)
    }
}

public struct ProfileView: View {
    @Perception.Bindable var store: StoreOf<ProfileFeature>
    private let onLogout: () -> Void

    public init(store: StoreOf<ProfileFeature>, onLogout: @escaping () -> Void = {}) {
        self.store = store
        self.onLogout = onLogout
    }

    public var body: some View {
        WithPerceptionTracking {
            NavigationStack(path: $store.scope(state: \.path, action: \.path)) {
                ScrollView {
                    VStack(spacing: HTZSpacing.cardGap) {
                        // 资料和学习概览合成一张卡。
                        VStack(spacing: 0) {
                            header
                            HTZDivider()
                                .padding(.trailing, HTZSpacing.cardInner)
                            studyStrip
                        }
                        .background(HTZColor.card)
                        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.card, style: .continuous))
                        VStack(spacing: 0) {
                            menu("star", "我的收藏") { store.send(.favoritesTapped) }
                            HTZDivider(leading: 52)
                            menu("clock", "播放历史") { store.send(.historyTapped) }
                            HTZDivider(leading: 52)
                            menu("arrow.down.circle", "下载管理") { store.send(.downloadsTapped) }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.card, style: .continuous))
                        VStack(spacing: 0) {
                            menu("bell", "系统通知", dot: store.unreadNotices > 0) { store.send(.notificationsTapped) }
                            HTZDivider(leading: 52)
                            menu("text.bubble", "意见反馈") { store.send(.feedbackTapped) }
                            HTZDivider(leading: 52)
                            menu("gearshape", "系统设置") { store.send(.settingsTapped) }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.card, style: .continuous))
                        footer
                    }
                    .padding(.horizontal, HTZSpacing.pageHorizontal)
                    .padding(.top, 8)
                    .padding(.bottom, 120)
                }
                .htzStatusBarBackdrop()
                .htzTabRoot()
                .toolbar(.hidden, for: .navigationBar)
                .onAppear { store.send(.onAppear) }
                .onChange(of: store.didLogout) { didLogout in
                    guard didLogout else { return }
                    store.send(.logoutHandled)
                    onLogout()
                }
            } destination: { store in
                switch store.case {
                case let .userInfo(store): UserInfoView(store: store)
                case let .bindPhone(store): BindPhoneView(store: store)
                case let .favorites(store): FavoritesView(store: store)
                case let .history(store): HistoryView(store: store)
                case let .downloads(store): DownloadsView(store: store)
                case let .notifications(store): NotificationsView(store: store)
                case let .settings(store): SettingsView(store: store)
                case let .feedback(store): FeedbackView(store: store)
                }
            }
        }
    }

    private var header: some View {
        Button {
            store.send(.headerTapped)
        } label: {
            HStack(spacing: 14) {
                Avatar(url: store.profile.avatar, size: 60)
                VStack(alignment: .leading, spacing: 6) {
                    Text(store.profile.nickname.isEmpty ? "未设置昵称" : store.profile.nickname)
                        .htzFont(18, weight: .semibold)
                        .foregroundColor(HTZColor.navTitle)
                    Text(store.profile.signature.isEmpty ? "签名" : store.profile.signature)
                        .htzFont(14)
                        .foregroundColor(HTZColor.hint)
                        .lineLimit(1)
                }
                Spacer()
                HTZChevron()
            }
            .padding(.horizontal, HTZSpacing.cardInner)
            .padding(.vertical, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(HTZPressButtonStyle())
    }

    /// 学习概览: the three numbers a student looks for first, taken from the same study record as the home page.
    private var studyStrip: some View {
        let total = store.study.totalParts
        let month = store.study.monthParts
        return HStack(spacing: 0) {
            StatNumber(value: total.0, unit: total.1, caption: "累计学习", tint: HTZColor.title)
            Rectangle().fill(HTZColor.divider).frame(width: 0.5, height: 34)
            StatNumber(value: "\(store.study.completedLessons)", unit: "课", caption: "完成课程", tint: HTZColor.title)
            Rectangle().fill(HTZColor.divider).frame(width: 0.5, height: 34)
            StatNumber(value: month.0, unit: month.1, caption: "本月学习", tint: HTZColor.title)
        }
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        VStack(spacing: 6) {
            Text("黄庭书院")
                .htzFont(14, weight: .medium)
                .foregroundColor(HTZColor.secondary)
            Text("直指人心 清净本性")
                .htzFont(12)
                .foregroundColor(HTZColor.hint)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 36)
        .padding(.bottom, 8)
    }

    private func menu(_ icon: String, _ title: String, dot: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HTZMenuRow(icon: icon, title: title, showsDot: dot)
        }
        .buttonStyle(HTZPressButtonStyle())
    }
}
