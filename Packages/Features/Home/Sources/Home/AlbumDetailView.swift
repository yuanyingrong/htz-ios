import SwiftUI
import ComposableArchitecture
import DesignSystem
import NetworkKit
import PlayerFeature

public struct AlbumDetailView: View {
    @Perception.Bindable var store: StoreOf<AlbumDetailFeature>
    @Environment(\.playerStore) private var playerStore
    @State private var showPicker = false
    @State private var showSearch = false
    /// 挂在专辑详情 @State 上，避免 navigationDestination 随父视图刷新重建时丢掉搜索结果。
    @State private var searchStore: StoreOf<SearchFeature>?
    @State private var showShare = false
    @Shared(.hidesBottomChrome) private var hidesChrome

    public init(store: StoreOf<AlbumDetailFeature>) {
        self.store = store
    }

    public var body: some View {
        WithPerceptionTracking {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 8) {
                        VStack(spacing: 0) {
                            header
                            if !store.isSelecting, let resume = store.resume {
                                resumeBar(resume)
                            }
                        }
                        .background(HTZColor.card)
                        VStack(spacing: 0) {
                            if !store.isSelecting {
                                actionBar
                                HTZDivider()
                            }
                            episodeList
                        }
                        .background(HTZColor.card)
                    }
                    .padding(.bottom, store.isSelecting ? 80 : 120)
                }
                .sheet(isPresented: $showPicker) {
                    EpisodePicker(items: store.items) { id in
                        showPicker = false
                        withAnimation { proxy.scrollTo(id, anchor: .top) }
                    }
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
                    .modifier(PlaylistCorners())
                }
            }
            .safeAreaInset(edge: .bottom) {
                if store.isSelecting { selectionBar }
            }
            .htzPage(store.album.name) { trailingItems }
            // Keep chrome tint stable; system default flashes toolbar icons gray while
            // onAppear fans out items/purchase/favorites/downloads updates.
            .tint(HTZColor.title)
            .navigationDestination(isPresented: $showSearch) {
                if let searchStore {
                    SearchView(store: searchStore)
                }
            }
            .htzToast($store.toast)
            .sheet(isPresented: $showShare) {
                ShareSheet(
                    content: ShareContent.album(
                        id: store.album.id,
                        title: store.album.name,
                        description: store.album.description,
                        imageURL: store.album.imageUrl.flatMap(URL.init(string:))
                    ),
                    onWeChat: { store.send(.shareToWeChat($0)) }
                )
                .modifier(PlaylistCorners())
            }
            .task(id: store.album.id) {
                // `.task` cancels if the user pops quickly; start loads immediately so cache-miss
                // albums are not delayed. Nav jitter is addressed by stable tab pages + UIKit title.
                store.send(.onAppear)
            }
            // 多选时底部有「下载」操作栏，收起迷你播放条避免盖住它。
            .onChange(of: store.isSelecting) { selecting in
                $hidesChrome.withLock { $0 = selecting }
            }
            .onDisappear { $hidesChrome.withLock { $0 = false } }
        }
    }

    @ViewBuilder
    private var trailingItems: some View {
        if store.isSelecting {
            Button("取消") { store.send(.cancelSelecting) }
        } else {
            Button {
                if searchStore == nil {
                    searchStore = Store(initialState: SearchFeature.State(initialAlbum: store.album.name)) {
                        SearchFeature()
                    }
                }
                showSearch = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .frame(width: 32, height: 44)
                    .contentShape(Rectangle())
            }
            Button { showShare = true } label: {
                Image(systemName: "square.and.arrow.up")
                    .frame(width: 32, height: 44)
                    .contentShape(Rectangle())
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            HTZRemoteImage(store.album.imageUrl, radius: HTZRadius.thumbnail)
                .frame(width: 96, height: 96)
                .shadow(color: .black.opacity(0.12), radius: 8, y: 4)

            VStack(alignment: .leading, spacing: 8) {
                Text(store.album.name)
                    .htzFont(18, weight: .semibold)
                    .foregroundColor(HTZColor.navTitle)
                    .lineLimit(2)
                Text(store.album.description ?? "")
                    .htzFont(13)
                    .foregroundColor(HTZColor.hint)
                    .lineSpacing(3)
                    .lineLimit(3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .transaction { $0.animation = nil }
    }

    /// 列表工具条：左边集数，右边排序、选集、下载。
    private var actionBar: some View {
        HStack(spacing: 18) {
            Text(store.items.isEmpty ? "" : "共 \(store.items.count) 集")
                .htzFont(13)
                .foregroundColor(HTZColor.hint)
                .lineLimit(1)
            Spacer(minLength: 0)
            actionButton(HTZImage.sort(ascending: store.isAscending), store.isAscending ? "正序" : "倒序") {
                store.send(.toggleSort)
            }
            actionButton(HTZImage.menu, "选集") { showPicker = true }
            actionButton(HTZImage.download, "下载") { store.send(.startSelecting) }
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .transaction { $0.animation = nil }
    }

    private func actionButton(_ icon: Image, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                icon.resizable().scaledToFit().frame(width: 16, height: 16)
                Text(title)
                    .htzFont(13)
                    .lineLimit(1)
            }
            .foregroundColor(HTZColor.title)
            .fixedSize()
            .frame(minHeight: HTZSpacing.minTap)
            .contentShape(Rectangle())
        }
        .buttonStyle(HTZPressButtonStyle())
    }

    private func resumeBar(_ resume: ListenHistoryItem) -> some View {
        let playingTitle: String? = {
            guard playerStore.isPlaying, let current = playerStore.currentItem else { return nil }
            let isThisAlbum = current.sutraId == store.album.id || current.id == resume.itemId
            return isThisAlbum ? current.title : nil
        }()
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(playingTitle != nil ? "正在播放" : resumeCaption(resume))
                    .htzFont(11)
                    .foregroundColor(HTZColor.statsAccent)
                    .lineLimit(1)
                Text(playingTitle ?? resume.title)
                    .htzFont(14, weight: .medium)
                    .foregroundColor(HTZColor.title)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if playingTitle != nil {
                Button("暂停") { playerStore.send(.pauseButtonTapped) }
                    .buttonStyle(HTZPillButtonStyle())
            } else {
                Button("续播") { store.send(.resumeTapped) }
                    .buttonStyle(HTZPillButtonStyle())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(HTZColor.statsAccent.opacity(0.09), in: RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .contentShape(Rectangle())
        .onTapGesture {
            if playingTitle != nil {
                playerStore.send(.openFullPlayer)
            } else {
                store.send(.resumeTapped)
            }
        }
    }

    private func resumeCaption(_ resume: ListenHistoryItem) -> String {
        let seconds = resume.lastPositionSeconds
        return seconds > 0 ? "上次听到 \(MediaTime.clock(seconds))" : "上次听到"
    }

    @ViewBuilder
    private var episodeList: some View {
        if store.isLoading && store.items.isEmpty {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
        } else if let error = store.errorMessage, store.items.isEmpty {
            HTZEmptyView(error, icon: "exclamationmark.triangle")
        } else if store.items.isEmpty {
            HTZEmptyView()
        } else {
            LazyVStack(spacing: 0) {
                ForEach(store.items) { item in
                    EpisodeRow(
                        item: item,
                        progress: store.progress[item.id],
                        isCurrent: playerStore.currentItem?.id == item.id,
                        isPlaying: playerStore.currentItem?.id == item.id && playerStore.isPlaying,
                        download: store.downloads[item.id],
                        selection: store.isSelecting ? store.selection.contains(item.id) : nil
                    )
                    .onTapGesture { store.send(.trackTapped(item)) }
                    .contextMenu {
                        Button {
                            store.send(.favoriteTapped(item))
                        } label: {
                            Label {
                                Text(store.favorites[item.id] != nil ? "取消收藏" : "收藏")
                            } icon: {
                                store.favorites[item.id] != nil ? HTZImage.favorited : HTZImage.favorite
                            }
                        }
                        Button {
                            store.send(.downloadTapped(item))
                        } label: {
                            Label {
                                Text("下载")
                            } icon: {
                                HTZImage.download
                            }
                        }
                    }
                    .id(item.id)
                    HTZDivider()
                }
            }
        }
    }

    private var selectionBar: some View {
        HStack(spacing: 16) {
            Button(store.selection.isEmpty ? "全选" : "全选/取消") { store.send(.selectAll) }
                .htzFont(15)
                .foregroundColor(HTZColor.title)
            Spacer()
            Button("下载（\(store.selection.count)）") { store.send(.downloadSelected) }
                .buttonStyle(HTZPillButtonStyle())
                .disabled(store.selection.isEmpty)
                .opacity(store.selection.isEmpty ? 0.5 : 1)
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .background(HTZColor.card.shadow(.drop(color: .black.opacity(0.08), radius: 4, y: -2)))
    }
}

private struct EpisodeRow: View {
    let item: SutraItem
    let progress: Int?
    /// This episode is the one loaded in the player (playing or paused).
    let isCurrent: Bool
    /// …and it is actually producing sound right now (drives the bar animation).
    let isPlaying: Bool
    let download: DownloadRecord.State?
    let selection: Bool?

    var body: some View {
        HStack(spacing: 12) {
            if let selection {
                Image(systemName: selection ? "checkmark.circle.fill" : "circle")
                    .htzFont(20)
                    .foregroundColor(selection ? HTZColor.ctaStart : HTZColor.hint)
            }
            // 整张专辑共用一张封面，逐行重复只添杂乱，这里只留标题和时长。
            VStack(alignment: .leading, spacing: 6) {
                Text(item.title ?? "未命名")
                    .htzFont(15, weight: isCurrent ? .semibold : .regular)
                    .foregroundColor(isCurrent ? HTZColor.statsAccent : HTZColor.title)
                    .lineLimit(2)
                HStack(spacing: 10) {
                    Label { Text("\(item.playedCount ?? 0)") } icon: { HTZImage.playCount.resizable().scaledToFit().frame(width: 10, height: 10) }
                    Label { Text(MediaTime.clock(item.durationSeconds)) } icon: { HTZImage.time.resizable().scaledToFit().frame(width: 10, height: 10) }
                    if let remain = Self.remaining(duration: item.durationSeconds, progress: progress) {
                        Text(remain).foregroundColor(HTZColor.secondary)
                    }
                }
                .labelStyle(CompactLabelStyle())
                .htzFont(10)
                .foregroundColor(HTZColor.hint)
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
        .opacity(selection != nil && download == .finished ? 0.45 : 1)
    }

    /// Right-hand cluster: animated bars + download state (no lock / trial badge — teasers omit paid rows).
    private var trailing: some View {
        HStack(spacing: 10) {
            if isCurrent {
                HTZAnimatedBars(isAnimating: isPlaying, color: HTZColor.statsAccent)
                    .frame(width: 24, height: 24)
            }
            if case let .downloading(fraction) = download {
                ProgressView().scaleEffect(0.7).frame(width: 18, height: 18)
                Text("\(Int(fraction * 100))%")
                    .htzFont(10)
                    .foregroundColor(HTZColor.hint)
            } else if download == .finished {
                Image(systemName: "checkmark.circle.fill")
                    .htzFont(17)
                    .foregroundColor(Color(red: 192 / 255, green: 138 / 255, blue: 75 / 255))
            }
        }
    }

    static func remaining(duration: Int, progress: Int?) -> String? {
        // Same as Android: only for a started, unfinished episode (within 5s of the end counts as done).
        guard let progress, progress > 0, duration > 0 else { return nil }
        let left = duration - progress
        guard left > 5 else { return nil }
        return "剩余\((left + 59) / 60)分钟"
    }
}

private struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon
            configuration.title
        }
    }
}

private struct EpisodePicker: View {
    let items: [SutraItem]
    let onPick: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            Text("选集")
                .htzFont(18, weight: .bold)
                .foregroundColor(Color(red: 58 / 255, green: 51 / 255, blue: 45 / 255))
                .padding(.top, 22)
                .padding(.bottom, 14)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(groups, id: \.start) { group in
                        Button {
                            if items.indices.contains(group.start) {
                                onPick(items[group.start].id)
                            }
                        } label: {
                            Text("\(group.start + 1)-\(group.end)")
                                .htzFont(14, weight: .medium)
                                .foregroundColor(Color(red: 58 / 255, green: 51 / 255, blue: 45 / 255))
                                .frame(maxWidth: .infinity)
                                .frame(height: 40)
                                .background(
                                    Color(red: 247 / 255, green: 243 / 255, blue: 236 / 255),
                                    in: RoundedRectangle(cornerRadius: 10)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(Color(red: 230 / 255, green: 221 / 255, blue: 208 / 255), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
        }
        .background(Color.white)
    }

    private var groups: [(start: Int, end: Int)] {
        stride(from: 0, to: items.count, by: 50).map { start in
            (start, min(start + 50, items.count))
        }
    }
}

