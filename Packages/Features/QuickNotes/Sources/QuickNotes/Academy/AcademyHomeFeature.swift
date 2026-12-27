import AcademyNetwork
import ComposableArchitecture
import DesignSystem
import Foundation
import NetworkKit
import SwiftUI

public enum HomeShortcut: String, Equatable, Sendable, CaseIterable {
    case checkIn, wait, practice, deed

    public var title: String {
        switch self {
        case .checkIn: return "每日打卡"
        case .wait: return "宽两秒"
        case .practice: return "养气功课"
        case .deed: return "善本"
        }
    }

    public var icon: String {
        switch self {
        case .checkIn: return "calendar"
        case .wait: return "hand.tap"
        case .practice: return "sparkles"
        case .deed: return "leaf"
        }
    }
}

@Reducer
struct AcademyHomeFeature {
    @ObservableState
    struct State: Equatable {
        var groups: [GroupDailyStatus] = []
        var groupsReady = false
        var shanbenCircle: [CirclePreview] = []
        var shanbenCircleReady = false
        var shanbenCircleFailed = false
        var checkInCircle: [CirclePreview] = []
        var checkInCircleReady = false
        var checkInCircleFailed = false
        var toast: String?
    }

    enum Action: BindableAction, Equatable {
        case binding(BindingAction<State>)
        case onAppear
        case refresh
        case groupsLoaded([GroupDailyStatus]?)
        case shanbenCircleLoaded([CirclePreview]?)
        case checkInCircleLoaded([CirclePreview]?)
        case loginRequired
        case shortcut(HomeShortcut)
    }

    @Dependency(\.academy) var academy

    var body: some ReducerOf<Self> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding, .shortcut:
                return .none
            case .onAppear:
                return load(force: false)
            case .refresh:
                return load(force: true)
            case let .groupsLoaded(groups):
                guard let groups else { return .none }
                state.groups = groups
                state.groupsReady = true
                return .none
            case let .shanbenCircleLoaded(posts):
                if let posts {
                    state.shanbenCircle = posts
                    state.shanbenCircleReady = true
                    state.shanbenCircleFailed = false
                } else if !state.shanbenCircleReady {
                    state.shanbenCircleFailed = true
                }
                return .none
            case let .checkInCircleLoaded(posts):
                if let posts {
                    state.checkInCircle = posts
                    state.checkInCircleReady = true
                    state.checkInCircleFailed = false
                } else if !state.checkInCircleReady {
                    state.checkInCircleFailed = true
                }
                return .none
            case .loginRequired:
                state.toast = "请先登录"
                return .none
            }
        }
    }

    private func load(force: Bool) -> Effect<Action> {
        .merge(
            .run { send in
                let unionid = AuthManager.shared.unionid ?? ""
                await send(.groupsLoaded(await academy.groupsDailyStatus(unionid)))
            },
            .run { send in
                await send(.shanbenCircleLoaded(await academy.shanbenCirclePreviews(force)))
            },
            .run { send in
                await send(.checkInCircleLoaded(await academy.checkInCirclePreviews(force)))
            }
        )
    }
}

/// 首页附加卡片共用的加载、刷新和提示。
struct AcademyHomeHost: View {
    let store: StoreOf<AcademyHomeFeature>
    let content: () -> AnyView
    @Shared(.quickNotesEnabled) private var quickNotesEnabled

    var body: some View {
        WithPerceptionTracking {
            let _ = quickNotesEnabled
            content()
                .htzToast(Binding(
                    get: { store.toast },
                    set: { store.send(.binding(.set(\.toast, $0))) }
                ))
                .onAppear { store.send(.onAppear) }
                .onReceive(NotificationCenter.default.publisher(for: .htzHomeAcademyRefresh)) { _ in
                    store.send(.refresh)
                }
        }
    }
}

struct AcademyHomeCard: View {
    let store: StoreOf<AcademyHomeFeature>
    let id: String
    var onShortcut: (HomeShortcut) -> Void
    @Shared(.quickNotesEnabled) private var quickNotesEnabled

    var body: some View {
        WithPerceptionTracking {
            switch id {
            case "shortcuts":
                if quickNotesEnabled { shortcutCard }
            case "group":
                if quickNotesEnabled { groupCard }
            case "shanbenCircle":
                shanbenCircleCard
            case "checkInCircle":
                if quickNotesEnabled { checkInCircleCard }
            default:
                EmptyView()
            }
        }
    }

    private var shortcutCard: some View {
        HTZCard {
            VStack(alignment: .leading, spacing: 4) {
                HTZCardHeader(
                    title: "快捷入口",
                    icon: Image(systemName: "square.grid.2x2")
                        .htzFont(16, weight: .medium)
                        .foregroundColor(HTZColor.statsAccent)
                )
                HStack(spacing: 0) {
                    ForEach(HomeShortcut.allCases, id: \.self) { shortcut in
                        Button {
                            if AuthManager.shared.unionid == nil {
                                store.send(.loginRequired)
                            } else {
                                onShortcut(shortcut)
                            }
                        } label: {
                            VStack(spacing: 8) {
                                Image(systemName: shortcut.icon)
                                    .htzFont(18, weight: .medium)
                                    .foregroundColor(HTZColor.statsAccent)
                                    .frame(width: 44, height: 44)
                                    .background(
                                        HTZColor.statsAccent.opacity(0.12),
                                        in: RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous)
                                    )
                                Text(shortcut.title)
                                    .htzFont(HTZType.caption)
                                    .foregroundColor(HTZColor.title)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: HTZSpacing.minTap)
                        }
                        .buttonStyle(HTZPressButtonStyle())
                    }
                }
                .padding(.bottom, 8)
            }
            .padding(.horizontal, HTZSpacing.cardInner)
            .padding(.vertical, 8)
        }
    }

    private var groupCard: some View {
        WithPerceptionTracking {
            let card = groupCardBody
            Group {
                if AuthManager.shared.unionid != nil {
                    NavigationLink { TenYearsGroupPage() } label: { card }
                        .buttonStyle(HTZPressButtonStyle())
                } else {
                    Button { store.send(.loginRequired) } label: { card }
                        .buttonStyle(HTZPressButtonStyle())
                }
            }
        }
    }

    private var groupCardBody: some View {
        let groups = store.groups
        let ready = store.groupsReady
        return HTZCard {
            VStack(alignment: .leading, spacing: 4) {
                HTZCardHeader(
                    title: "我的团队",
                    icon: Image(systemName: "person.2").htzFont(16, weight: .medium).foregroundColor(HTZColor.statsAccent),
                    actionTitle: "去查看"
                )
                if ready, groups.isEmpty {
                    Text("还没有加入团队，点击去查看")
                        .htzFont(13)
                        .foregroundColor(HTZColor.hint)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 6)
                        .padding(.bottom, 4)
                } else {
                    ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                        HStack(spacing: 8) {
                            Text(group.displayName)
                                .htzFont(14)
                                .foregroundColor(HTZColor.title)
                                .lineLimit(1)
                            if group.isOwner {
                                Text("组长")
                                    .htzFont(11)
                                    .foregroundColor(HTZColor.statsAccent)
                            }
                            Spacer(minLength: 8)
                            Text("已打卡 \(group.checkedIn)/\(group.total)")
                                .htzFont(13)
                                .foregroundColor(HTZColor.statsAccent)
                        }
                        .padding(.vertical, 8)
                        if index < groups.count - 1 { HTZDivider(leading: 0) }
                    }
                }
            }
            .padding(.horizontal, HTZSpacing.cardInner)
            .padding(.vertical, 8)
        }
    }

    private var shanbenCircleCard: some View {
        WithPerceptionTracking {
            circlePreviewCard(
                title: "最新善本圈",
                icon: Image(systemName: "leaf").htzFont(16, weight: .medium).foregroundColor(HTZColor.statsAccent),
                posts: store.shanbenCircle,
                ready: store.shanbenCircleReady,
                failed: store.shanbenCircleFailed,
                emptyText: "还没有善本分享，去善本圈看看",
                failedText: "暂时没拉到最新善本，下拉试试",
                source: .shanben,
                headerURL: AcademyWebPage.shanbenCircle,
                rowURL: { _ in AcademyWebPage.shanbenCircle }
            )
        }
    }

    private var checkInCircleCard: some View {
        WithPerceptionTracking {
            let firstDate = store.checkInCircle.first?.date
            circlePreviewCard(
                title: "最新打卡圈",
                icon: Image(systemName: "checkmark.seal").htzFont(16, weight: .medium).foregroundColor(HTZColor.statsAccent),
                posts: store.checkInCircle,
                ready: store.checkInCircleReady,
                failed: store.checkInCircleFailed,
                emptyText: "近几天还没有公开打卡，去打卡圈看看",
                failedText: "暂时没拉到最新打卡，下拉试试",
                source: .checkIn,
                headerURL: AcademyWebPage.checkInCircle(date: firstDate),
                rowURL: { post in AcademyWebPage.checkInCircle(date: post.date, reportId: post.id) }
            )
        }
    }

    private func circlePreviewCard<Icon: View>(
        title: String,
        icon: Icon,
        posts: [CirclePreview],
        ready: Bool,
        failed: Bool,
        emptyText: String,
        failedText: String,
        source: NoticeSource,
        headerURL: URL,
        rowURL: @escaping (CirclePreview) -> URL
    ) -> some View {
        let loggedIn = AuthManager.shared.unionid != nil
        return HTZCard {
            VStack(alignment: .leading, spacing: 4) {
                if loggedIn {
                    NavigationLink {
                        TenYearsGroupPage(interactionURL: headerURL, source: source)
                    } label: {
                        HTZCardHeader(title: title, icon: icon, actionTitle: "去看看")
                    }
                    .buttonStyle(HTZPressButtonStyle())
                } else {
                    Button { store.send(.loginRequired) } label: {
                        HTZCardHeader(title: title, icon: icon, actionTitle: "去看看")
                    }
                    .buttonStyle(HTZPressButtonStyle())
                }

                if posts.isEmpty {
                    if ready || failed {
                        Text(failed ? failedText : emptyText)
                            .htzFont(13)
                            .foregroundColor(HTZColor.hint)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 6)
                            .padding(.bottom, 4)
                    }
                } else {
                    ForEach(Array(posts.enumerated()), id: \.element.id) { index, post in
                        let row = VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(post.name)
                                    .htzFont(14, weight: .medium)
                                    .foregroundColor(HTZColor.title)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                if !post.timeLabel.isEmpty {
                                    Text(post.timeLabel)
                                        .htzFont(11)
                                        .foregroundColor(HTZColor.hint)
                                }
                            }
                            Text(post.content)
                                .htzFont(13)
                                .foregroundColor(HTZColor.secondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())

                        if loggedIn {
                            NavigationLink {
                                TenYearsGroupPage(interactionURL: rowURL(post), source: source)
                            } label: { row }
                            .buttonStyle(HTZPressButtonStyle())
                        } else {
                            Button { store.send(.loginRequired) } label: { row }
                                .buttonStyle(HTZPressButtonStyle())
                        }

                        if index < posts.count - 1 { HTZDivider(leading: 0) }
                    }
                }
            }
            .padding(.horizontal, HTZSpacing.cardInner)
            .padding(.vertical, 8)
        }
    }
}
