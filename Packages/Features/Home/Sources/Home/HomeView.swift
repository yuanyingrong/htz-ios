import SwiftUI
import ComposableArchitecture
import DesignSystem
import NetworkKit
import PlayerFeature

public struct HomeView: View {
    @Perception.Bindable var store: StoreOf<HomeFeature>
    var onShowAlbums: () -> Void
    var onShortcut: (HomeShortcut) -> Void
    /// 与安卓一致：日课/打卡开关关掉时不展示「我的团队」。
    @Shared(.quickNotesEnabled) private var quickNotesEnabled

    public init(
        store: StoreOf<HomeFeature>,
        onShowAlbums: @escaping () -> Void = {},
        onShortcut: @escaping (HomeShortcut) -> Void = { _ in }
    ) {
        self.store = store
        self.onShowAlbums = onShowAlbums
        self.onShortcut = onShortcut
    }

    public var body: some View {
        WithPerceptionTracking {
            NavigationStack(path: $store.scope(state: \.path, action: \.path)) {
                VStack(spacing: 0) {
                    LibrarySearchBar(onSearch: { store.send(.searchTapped) })
                    ScrollView {
                        VStack(alignment: .leading, spacing: HTZSpacing.cardGap) {
                            homeCards
                            if !store.layout.visible(showsDailyCourse: quickNotesEnabled).isEmpty {
                                editHomeButton
                            }
                        }
                        .padding(.horizontal, HTZSpacing.pageHorizontal)
                        .padding(.top, 8)
                        .padding(.bottom, 140)
                    }
                    .refreshable { store.send(.refresh) }
                }
                .htzTabRoot()
                .toolbar(.hidden, for: .navigationBar)
                .onAppear {
                    store.send(.onAppear)
                    store.send(.layoutReturned)
                }
                .htzToast($store.toast)
            } destination: { store in
                LibraryDestination(store: store)
            }
        }
    }

    /// 放在卡片末尾，用灰色文字，不跟搜索框和卡片抢视线。
    private var editHomeButton: some View {
        Button {
            store.send(.customizeTapped(showsDailyCourse: quickNotesEnabled))
        } label: {
            Text("编辑首页")
                .htzFont(HTZType.secondary)
                .foregroundColor(HTZColor.hint)
                .frame(maxWidth: .infinity)
                .frame(minHeight: HTZSpacing.minTap)
        }
        .buttonStyle(HTZPressButtonStyle())
        .accessibilityLabel("自定义首页")
    }

    @ViewBuilder
    private var homeCards: some View {
        let items = store.layout.visible(showsDailyCourse: quickNotesEnabled)
        if items.isEmpty {
            VStack(spacing: 10) {
                Text("首页上的卡片都藏起来了")
                    .htzFont(HTZType.body)
                    .foregroundColor(HTZColor.secondary)
                Button("去打开") { store.send(.customizeTapped(showsDailyCourse: quickNotesEnabled)) }
                    .buttonStyle(HTZPressButtonStyle())
                    .htzFont(HTZType.secondary)
                    .foregroundColor(HTZColor.hint)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        } else {
            ForEach(items, id: \.self) { item in
                homeCard(item)
            }
        }
    }

    @ViewBuilder
    private func homeCard(_ item: HomeItem) -> some View {
        switch item {
        case .shortcuts:
            shortcutCard
        case .recommendations:
            recommendations
        case .history:
            if !store.recentHistories.isEmpty { historyCard }
        case .group:
            groupCard
        case .shanbenCircle:
            shanbenCircleCard
        case .checkInCircle:
            checkInCircleCard
        case .study:
            studyCard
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
                                store.send(.groupTapped)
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

    private var recommendations: some View {
        WithPerceptionTracking {
            HTZCard {
                VStack(alignment: .leading, spacing: 12) {
                    HTZCardHeader(
                        title: "推荐专辑",
                        icon: HTZImage.waveTitle
                            .renderingMode(.template)
                            .resizable()
                            .scaledToFit()
                            .foregroundColor(HTZColor.statsAccent),
                        actionTitle: "更多",
                        action: onShowAlbums
                    )

                    if store.isLoading && store.albums.isEmpty && store.recommendations.isEmpty {
                        Text("正在加载推荐内容…")
                            .htzFont(HTZType.secondary)
                            .foregroundColor(HTZColor.hint)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 28)
                    } else if let error = store.errorMessage, store.albums.isEmpty {
                        VStack(spacing: 12) {
                            Text(error)
                                .htzFont(HTZType.secondary)
                                .foregroundColor(HTZColor.hint)
                            Button("重试") { store.send(.refresh) }
                                .buttonStyle(HTZPillButtonStyle())
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    } else if !store.recommendations.isEmpty {
                        ForEach(Array(store.recommendations.enumerated()), id: \.element.id) { index, item in
                            Button {
                                store.send(.recommendationTapped(item))
                            } label: {
                                RecommendationBanner(title: item.name, imageUrl: item.imageUrl, index: index)
                            }
                            .buttonStyle(HTZPressButtonStyle())
                        }
                    } else if !store.albums.isEmpty {
                        ForEach(Array(store.albums.prefix(3).enumerated()), id: \.element.id) { index, album in
                            Button {
                                store.send(.albumTapped(album))
                            } label: {
                                RecommendationBanner(title: album.name, imageUrl: nil, index: index)
                            }
                            .buttonStyle(HTZPressButtonStyle())
                        }
                    } else {
                        Text("暂无推荐内容，下拉可刷新")
                            .htzFont(HTZType.secondary)
                            .foregroundColor(HTZColor.hint)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 28)
                    }
                }
                .padding(.horizontal, HTZSpacing.cardInner)
                .padding(.top, 8)
                .padding(.bottom, HTZSpacing.cardInner)
            }
        }
    }

    private var historyCard: some View {
        WithPerceptionTracking {
            let items = store.recentHistories
            let covers = store.historyCovers
            let durations = store.historyDurations
            HTZCard {
                VStack(alignment: .leading, spacing: 4) {
                    HTZCardHeader(
                        title: "收听历史",
                        icon: Image(systemName: "clock").htzFont(16, weight: .medium).foregroundColor(HTZColor.statsAccent),
                        actionTitle: "更多"
                    ) { store.send(.historyMoreTapped) }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        Button {
                            store.send(.playHistory(item))
                        } label: {
                            HomeHistoryRow(
                                label: HomeHistoryLabel(item, duration: durations[item.itemId]),
                                cover: CoverLookup.url(covers[item.sutraId], fallback: item.cover)
                            )
                        }
                        .buttonStyle(HTZPressButtonStyle())
                        if index < items.count - 1 { HTZDivider(leading: 56) }
                    }
                }
                .padding(.horizontal, HTZSpacing.cardInner)
                .padding(.vertical, 8)
            }
        }
    }

    private var groupCard: some View {
        WithPerceptionTracking {
            let card = groupCardBody
            Group {
                if AuthManager.shared.unionid != nil {
                    NavigationLink {
                        TenYearsGroupPage()
                    } label: {
                        card
                    }
                    .buttonStyle(HTZPressButtonStyle())
                } else {
                    Button {
                        store.send(.groupTapped)
                    } label: {
                        card
                    }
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
                        if index < groups.count - 1 {
                            HTZDivider(leading: 0)
                        }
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
                headerURL: WebPage.shanbenCircle,
                rowURL: { _ in WebPage.shanbenCircle }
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
                headerURL: WebPage.checkInCircle(date: firstDate),
                rowURL: { post in WebPage.checkInCircle(date: post.date, reportId: post.id) }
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
                        HTZCardHeader(
                            title: title,
                            icon: icon,
                            actionTitle: "去看看"
                        )
                    }
                    .buttonStyle(HTZPressButtonStyle())
                } else {
                    Button { store.send(.groupTapped) } label: {
                        HTZCardHeader(
                            title: title,
                            icon: icon,
                            actionTitle: "去看看"
                        )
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
                            } label: {
                                row
                            }
                            .buttonStyle(HTZPressButtonStyle())
                        } else {
                            Button { store.send(.groupTapped) } label: {
                                row
                            }
                            .buttonStyle(HTZPressButtonStyle())
                        }

                        if index < posts.count - 1 {
                            HTZDivider(leading: 0)
                        }
                    }
                }
            }
            .padding(.horizontal, HTZSpacing.cardInner)
            .padding(.vertical, 8)
        }
    }

    private var studyCard: some View {
        // ScrollView's escaping content closure loses the outer tracking scope; re-wrap
        // so accesses to `store.study` stay observable.
        WithPerceptionTracking {
            let study = store.study
            HTZCard {
                VStack(alignment: .leading, spacing: 12) {
                    HTZCardHeader(
                        title: "学习统计",
                        icon: Image(systemName: "chart.bar").htzFont(16, weight: .medium).foregroundColor(HTZColor.statsAccent)
                    )
                    HStack {
                        let parts = study.totalParts
                        StatNumber(value: parts.0, unit: parts.1, caption: "累计学习时长", tint: HTZColor.statsAccent)
                        Rectangle().fill(HTZColor.divider).frame(width: 1, height: 36)
                        StatNumber(value: "\(study.completedLessons)", unit: "课", caption: "累计完成课程", tint: HTZColor.statsAccent)
                    }
                    HTZDivider(leading: 0)
                    HStack {
                        period("今日", study.todayText)
                        period("本周", study.weekText)
                        period("本月", study.monthText)
                    }
                    Text("近七日学习时长")
                        .htzFont(12)
                        .foregroundColor(HTZColor.hint)
                    HStack(alignment: .bottom) {
                        let peak = max(study.bars.map(\.milliseconds).max() ?? 0, 3_600_000)
                        ForEach(Array(study.bars.enumerated()), id: \.element.id) { index, bar in
                            VStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(index == study.bars.count - 1 ? HTZColor.statsAccent : HTZColor.statsTrack)
                                    .frame(width: 14, height: barHeight(bar.milliseconds, peak: peak))
                                Text(bar.label)
                                    .htzFont(12)
                                    .foregroundColor(HTZColor.hint)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .frame(height: 78, alignment: .bottom)
                }
                .padding(.horizontal, HTZSpacing.cardInner)
                .padding(.vertical, 8)
            }
        }
    }

    private func barHeight(_ milliseconds: Int, peak: Int) -> CGFloat {
        guard milliseconds > 0 else { return 2 }
        return max(8, 48 * CGFloat(milliseconds) / CGFloat(peak))
    }

    private func period(_ title: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .htzFont(12)
                .foregroundColor(HTZColor.hint)
            Text(value)
                .htzFont(14, weight: .bold)
                .foregroundColor(HTZColor.title)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity)
    }
}

/// 首页和专辑页共用的搜索入口。胶囊搜索框，左右落在页面外沿线上。
struct LibrarySearchBar: View {
    var onSearch: () -> Void

    var body: some View {
        Button(action: onSearch) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .htzFont(15, weight: .medium)
                Text("搜索专辑、原文、讲解")
                    .htzFont(HTZType.body)
                Spacer(minLength: 0)
            }
            .foregroundColor(HTZColor.secondary)
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(HTZColor.searchFill, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(HTZPressButtonStyle())
        .padding(.horizontal, HTZSpacing.pageHorizontal)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .accessibilityLabel("搜索")
    }
}

struct LibraryDestination: View {
    let store: StoreOf<LibraryPath>

    var body: some View {
        switch store.case {
        case let .albumDetail(store):
            AlbumDetailView(store: store)
        case let .history(store):
            HistoryView(store: store)
        case let .search(store):
            SearchView(store: store)
        case let .homeLayout(store):
            HomeLayoutView(store: store)
        }
    }
}

private struct RecommendationBanner: View {
    let title: String
    let imageUrl: String?
    let index: Int

    /// Android loads `recommendation_background_url` and falls back to the bundled painting `home_listview_bg_<n>`.
    private var background: some View {
        let fallback = HTZImage.homeBanner(index).resizable().scaledToFill()
        return Group {
            if let url = imageUrl.flatMap(URL.init(string:)), url.host != nil {
                AsyncImage(url: url) { phase in
                    if case let .success(image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        fallback
                    }
                }
            } else {
                fallback
            }
        }
    }

    var body: some View {
        ZStack(alignment: .leading) {
            background
                .frame(height: 70)
                .frame(maxWidth: .infinity)
                .clipped()

            Text(title)
                .htzFont(HTZType.body, weight: .semibold)
                .foregroundColor(HTZColor.title)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous)
                        .fill(Color.white.opacity(0.55))
                        .overlay(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous).stroke(Color.white.opacity(0.7), lineWidth: 1))
                )
                .padding(.leading, 13)
                .padding(.trailing, 48)
        }
        .frame(height: 70)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
        .contentShape(Rectangle())
    }
}

struct HomeHistoryLabel: Equatable {
    let title: String
    let episode: String
    let progress: String

    init(_ item: ListenHistoryItem, duration: Int?) {
        title = item.sutraName.isEmpty ? (item.title.isEmpty ? "未命名章节" : item.title) : item.sutraName
        let name = item.title == title ? "" : item.title
        let seconds = item.lastPositionSeconds
        let finished = seconds < 0 || (duration.map { $0 > 0 && seconds >= $0 } ?? false)
        if finished {
            episode = name.isEmpty ? "已听完" : "已听完：\(name)"
            progress = ""
        } else {
            episode = name.isEmpty ? "" : "听到：\(name)"
            if seconds <= 0 {
                progress = ""
            } else if let duration, duration > 0, Double(seconds) * 100 >= Double(duration) {
                progress = "已播 \(Int(Double(seconds) * 100 / Double(duration)))%"
            } else {
                progress = "已播 \(MediaTime.clock(seconds))"
            }
        }
    }
}

private struct HomeHistoryRow: View {
    @Environment(\.htzFontScale) private var scale
    let label: HomeHistoryLabel
    let cover: URL?

    var body: some View {
        HStack(spacing: 12) {
            HTZRemoteImage(cover, radius: 4)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(label.title)
                    .htzFont(14, weight: .bold)
                    .foregroundColor(HTZColor.title)
                    .lineLimit(1)
                if !label.episode.isEmpty || !label.progress.isEmpty {
                    Group {
                        if scale == .xlarge && !label.episode.isEmpty && !label.progress.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(label.episode).lineLimit(2)
                                Text(label.progress).lineLimit(1)
                            }
                        } else {
                            HStack(spacing: 4) {
                                if !label.episode.isEmpty { Text(label.episode).lineLimit(2) }
                                if !label.progress.isEmpty {
                                    Text(label.episode.isEmpty ? label.progress : "· " + label.progress)
                                        .lineLimit(1).layoutPriority(1)
                                }
                            }
                        }
                    }
                    .htzFont(12)
                    .foregroundColor(HTZColor.hint)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "play.circle.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(Color.white, Color(hex: 0x43C56A))
                .htzFont(18)
        }
        .frame(minHeight: 60)
        .contentShape(Rectangle())
    }
}

struct StatNumber: View {
    let value: String
    let unit: String
    let caption: String
    let tint: Color

    var body: some View {
        VStack(spacing: 2) {
            HStack(alignment: .lastTextBaseline, spacing: 2) {
                Text(value)
                    .htzFont(24, weight: .bold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(unit)
                    .htzFont(12, weight: .medium)
                    .lineLimit(1)
            }
            .foregroundColor(tint)
            Text(caption)
                .htzFont(12)
                .foregroundColor(HTZColor.hint)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}
