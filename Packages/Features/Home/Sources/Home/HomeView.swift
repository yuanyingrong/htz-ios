import SwiftUI
import ComposableArchitecture
import DesignSystem
import NetworkKit
import PlayerFeature

public struct HomeView: View {
    @Perception.Bindable var store: StoreOf<HomeFeature>
    var onShowAlbums: () -> Void

    public init(
        store: StoreOf<HomeFeature>,
        onShowAlbums: @escaping () -> Void = {}
    ) {
        self.store = store
        self.onShowAlbums = onShowAlbums
    }

    public var body: some View {
        WithPerceptionTracking {
            NavigationStack(path: $store.scope(state: \.path, action: \.path)) {
                VStack(spacing: 0) {
                    LibrarySearchBar(onSearch: { store.send(.searchTapped) })
                    hostedHomeContent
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

    private var homeContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HTZSpacing.cardGap) {
                homeCards
                if !store.layout.visible().isEmpty {
                    editHomeButton
                }
            }
            .padding(.horizontal, HTZSpacing.pageHorizontal)
            .padding(.top, 8)
            .padding(.bottom, 140)
        }
        .refreshable {
            store.send(.refresh)
            NotificationCenter.default.post(name: .htzHomeAcademyRefresh, object: nil)
        }
    }

    @ViewBuilder
    private var hostedHomeContent: some View {
        if let host = HomeAcademySlot.host {
            host { AnyView(homeContent) }
        } else {
            homeContent
        }
    }

    /// 放在卡片末尾，用灰色文字，不跟搜索框和卡片抢视线。
    private var editHomeButton: some View {
        Button {
            store.send(.customizeTapped)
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
        let items = store.layout.visible()
        if items.isEmpty {
            VStack(spacing: 10) {
                Text("首页上的卡片都藏起来了")
                    .htzFont(HTZType.body)
                    .foregroundColor(HTZColor.secondary)
                Button("去打开") { store.send(.customizeTapped) }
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
        case .recommendations:
            recommendations
        case .history:
            if !store.recentHistories.isEmpty { historyCard }
        case .study:
            studyCard
        default:
            if let card = HomeAcademySlot.card {
                card(item)
            }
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
                            .buttonStyle(HTZCardButtonStyle())
                        }
                    } else if !store.albums.isEmpty {
                        ForEach(Array(store.albums.prefix(3).enumerated()), id: \.element.id) { index, album in
                            Button {
                                store.send(.albumTapped(album))
                            } label: {
                                RecommendationBanner(title: album.name, imageUrl: nil, index: index)
                            }
                            .buttonStyle(HTZCardButtonStyle())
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

    private var studyCard: some View {
        // ScrollView's escaping content closure loses the outer tracking scope; re-wrap
        // so accesses to `store.study` stay observable.
        WithPerceptionTracking {
            let study = store.study
            let total = study.totalParts
            HTZCard {
                VStack(spacing: 14) {
                    HTZCardHeader(
                        title: "学习统计",
                        icon: Image(systemName: "chart.bar").htzFont(16, weight: .medium).foregroundColor(HTZColor.statsAccent)
                    )
                    .padding(.bottom, -8)
                    HStack {
                        period("今日", study.todayMilliseconds)
                        period("本周", study.weekMilliseconds)
                        period("本月", study.monthMilliseconds)
                    }
                    WeekBars(bars: study.bars)
                    HTZDivider(leading: 0)
                    Text("累计学习 \(total.0) \(total.1) · 完成 \(study.completedLessons) 课")
                        .htzFont(12)
                        .foregroundColor(HTZColor.hint)
                }
                .padding(.horizontal, HTZSpacing.cardInner)
                .padding(.top, 8)
                .padding(.bottom, 14)
            }
        }
    }

    private func period(_ title: String, _ milliseconds: Int) -> some View {
        let parts = HomeStats.durationParts(milliseconds)
        return VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(parts.0)
                    .htzFont(22, weight: .semibold)
                    .foregroundColor(HTZColor.title)
                    .monospacedDigit()
                Text(parts.1)
                    .htzFont(11)
                    .foregroundColor(HTZColor.hint)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            Text(title)
                .htzFont(12)
                .foregroundColor(HTZColor.hint)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// 近七日学习时长。首次出现时从底部依次长出来。
private struct WeekBars: View {
    let bars: [HomeStats.Bar]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = false

    var body: some View {
        let peak = max(bars.map(\.milliseconds).max() ?? 0, 3_600_000)
        HStack(alignment: .bottom) {
            ForEach(Array(bars.enumerated()), id: \.element.id) { index, bar in
                VStack(spacing: 6) {
                    Capsule()
                        .fill(index == bars.count - 1 ? HTZColor.statsAccent : HTZColor.statsTrack)
                        .frame(width: 8, height: grown ? height(bar.milliseconds, peak: peak) : 4)
                        .animation(
                            reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.75).delay(Double(index) * 0.04),
                            value: grown
                        )
                    Text(bar.label)
                        .htzFont(11)
                        .foregroundColor(index == bars.count - 1 ? HTZColor.statsAccent : HTZColor.hint)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 58, alignment: .bottom)
        .onAppear { grown = true }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("近七日学习时长")
    }

    private func height(_ milliseconds: Int, peak: Int) -> CGFloat {
        // 学过的日子最矮也是一根短柱，和没学的圆点分得开。
        guard milliseconds > 0 else { return 4 }
        return 14 + 22 * CGFloat(milliseconds) / CGFloat(peak)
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
                .frame(height: 76)
                .frame(maxWidth: .infinity)
                .clipped()

            // 左侧一层渐隐的白，标题直接落在画上。
            LinearGradient(
                stops: [
                    .init(color: .white.opacity(0.85), location: 0),
                    .init(color: .white.opacity(0.6), location: 0.45),
                    .init(color: .white.opacity(0), location: 0.8)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )

            Text(title)
                .htzFont(HTZType.cardTitle, weight: .semibold)
                .foregroundColor(HTZColor.navTitle)
                .lineLimit(1)
                .padding(.leading, 16)
                .padding(.trailing, 48)
        }
        .frame(height: 76)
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
                .foregroundStyle(Color.white, HTZColor.ctaStart)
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
