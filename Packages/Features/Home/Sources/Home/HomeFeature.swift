import Foundation
import ComposableArchitecture
import DesignSystem
import NetworkKit
import PlayerFeature

@Reducer(state: .equatable, action: .equatable)
public enum LibraryPath {
    case albumDetail(AlbumDetailFeature)
    case history(HistoryFeature)
    case search(SearchFeature)
    case homeLayout(HomeLayoutFeature)
}

@Reducer
public struct HomeFeature {
    @ObservableState
    public struct State: Equatable {
        public var recommendations: [Recommendation] = []
        /// Latest recommendation payload; applied only after the library list is ready.
        public var pendingRecommendations: [Recommendation] = []
        public var albums: [Album] = []
        /// True after the first albums load attempt (success or failure).
        public var libraryReady = false
        public var recentHistories: [ListenHistoryItem] = []
        public var historyCovers: [String: String] = [:]
        public var historyDurations: [String: Int] = [:]
        public var study = HomeStats.study(durations: [:], completed: 0)
        /// 我的团队当日概况；失败时保留上次，未拉过则为空。
        public var groups: [GroupDailyStatus] = []
        /// 至少成功拉过一次（含空列表）后才显示空态文案。
        public var groupsReady = false
        /// 首页「最新善本圈」预览（最多 3 条）。
        public var shanbenCircle: [CirclePreview] = []
        public var shanbenCircleReady = false
        public var shanbenCircleFailed = false
        /// 首页「最新打卡圈」预览（最多 3 条）。
        public var checkInCircle: [CirclePreview] = []
        public var checkInCircleReady = false
        public var checkInCircleFailed = false
        public var isLoading = false
        public var errorMessage: String?
        /// One silent retry after cold-start / post-login network blips.
        public var didAutoRetryAlbumLoad = false
        public var toast: String?
        public var layout = HomeLayout.default
        public var path = StackState<LibraryPath.State>()

        public init() {}
    }

    public enum Action: BindableAction, Equatable {
        case binding(BindingAction<State>)
        case onAppear
        case refresh
        case recommendationsLoaded([Recommendation])
        case albumsLoaded([Album])
        case albumsFailed
        case historiesLoaded([ListenHistoryItem], covers: [String: String], durations: [String: Int])
        case historyChanged
        case refreshStudy
        case refreshStudyLocal
        case studyLoaded(HomeStats.Study)
        case groupsLoaded([GroupDailyStatus]?)
        case shanbenCircleLoaded([CirclePreview]?)
        case checkInCircleLoaded([CirclePreview]?)
        case albumTapped(Album)
        case recommendationTapped(Recommendation)
        case playHistory(ListenHistoryItem)
        case historyMoreTapped
        case searchTapped
        case groupTapped
        case customizeTapped(showsDailyCourse: Bool)
        case layoutLoaded(HomeLayout)
        case layoutReturned
        case path(StackActionOf<LibraryPath>)
    }

    @Dependency(\.library) var library
    @Dependency(\.playback) var playback
    @Dependency(\.homeLayout) var homeLayout

    public init() {}

    public var body: some ReducerOf<Self> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding:
                return .none

            case .onAppear:
                state.study = Self.withLocalTotals(state.study)
                state.layout = homeLayout.load()
                return .merge(
                    state.albums.isEmpty ? loadLibrary(state: &state) : .none,
                    loadDashboard(),
                    watchHistory(),
                    watchLibraryRefresh()
                )

            case .historyChanged:
                return loadRecentHistories()

            case .refresh:
                return .merge(loadLibrary(state: &state), loadDashboard(force: true))

            case let .recommendationsLoaded(items):
                state.pendingRecommendations = items
                Self.applyVisibleRecommendations(&state)
                return .none

            case let .albumsLoaded(albums):
                state.isLoading = false
                state.libraryReady = true
                state.didAutoRetryAlbumLoad = false
                state.errorMessage = nil
                let visible = albums.libraryVisible
                state.albums = visible
                Self.applyVisibleRecommendations(&state)
                HTZImageCache.prefetch(visible.compactMap { $0.imageUrl.flatMap(URL.init(string:)) })
                let ids = visible.map(\.id)
                return .run { [library] _ in
                    await library.prefetchItems(ids)
                }

            case .albumsFailed:
                state.isLoading = false
                state.libraryReady = true
                Self.applyVisibleRecommendations(&state)
                guard state.albums.isEmpty else { return .none }
                // Cold start / just-logged-in often fails once; retry once before showing an error.
                if !state.didAutoRetryAlbumLoad {
                    state.didAutoRetryAlbumLoad = true
                    state.errorMessage = nil
                    state.isLoading = true
                    return .run { send in
                        try await Task.sleep(nanoseconds: 800_000_000)
                        await send(.refresh)
                    }
                }
                state.errorMessage = "暂时无法加载专辑，请检查网络后重试"
                return .none

            case let .historiesLoaded(items, covers, durations):
                state.recentHistories = items
                state.historyDurations = durations
                state.historyCovers.merge(covers) { _, new in new }
                CoverLookup.prefetch(signed: covers, fallbacks: items.map(\.cover))
                return .none

            case .refreshStudyLocal:
                state.study = Self.withLocalTotals(state.study)
                return .none

            case .refreshStudy:
                // Show what this device has tallied right away; the server numbers follow when (if) they arrive.
                state.study = Self.withLocalTotals(state.study)
                return .run { send in
                    await send(.studyLoaded(await HomeStats.loadStudy(unionid: AuthManager.shared.unionid ?? "", library: library)))
                }

            case let .studyLoaded(study):
                state.study = study
                return .none

            case let .groupsLoaded(groups):
                // nil = 失败且无新数据，保留原样（对齐安卓 bindGroupStatus）。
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

            case let .albumTapped(album):
                state.path.append(.albumDetail(AlbumDetailFeature.State(album: album)))
                return .none

            case let .recommendationTapped(item):
                // Never invent a free Album from banner metadata — that skipped purchase flags.
                guard let album = state.albums.first(where: { $0.id == item.sutraId }) else {
                    return .none
                }
                state.path.append(.albumDetail(AlbumDetailFeature.State(album: album)))
                return .none

            case let .playHistory(item):
                let cover = state.historyCovers[item.sutraId]
                return .run { [library] _ in
                    let queue = await HistoryPlayback.queue(for: item, cover: cover, library: library)
                    await playback.play(queue.tracks, queue.index, true, Double(max(0, item.lastPositionSeconds)))
                }

            case .historyMoreTapped:
                state.path.append(.history(HistoryFeature.State()))
                return .none

            case .searchTapped:
                // 搜索状态挂在 path 上，避免 NavigationLink 在首页因历史刷新重建时丢掉结果。
                state.path.append(.search(SearchFeature.State()))
                return .none

            case .groupTapped:
                state.toast = "请先登录"
                return .none

            case let .customizeTapped(showsDailyCourse):
                state.path.append(.homeLayout(HomeLayoutFeature.State(showsDailyCourse: showsDailyCourse)))
                return .none

            case let .layoutLoaded(layout):
                state.layout = layout
                return .none

            case .layoutReturned:
                state.layout = homeLayout.load()
                return .none

            case .path:
                return .none
            }
        }
        .forEach(\.path, action: \.path)
    }

    /// Re-derives the study numbers with this device's latest play-time tally (cheap, no network).
    static func withLocalTotals(_ study: HomeStats.Study) -> HomeStats.Study {
        let durations = study.durations.merging(StudyTimeTracker.shared.totals()) { max($0, $1) }
        return HomeStats.study(durations: durations, completed: study.completedLessons)
    }

    /// Banners stay hidden until the library list is ready, then only free / purchased albums remain.
    static func applyVisibleRecommendations(_ state: inout State) {
        guard state.libraryReady else {
            state.recommendations = []
            return
        }
        let allowed = Set(state.albums.map(\.id))
        state.recommendations = Array(
            state.pendingRecommendations.filter { allowed.contains($0.sutraId) }.prefix(3)
        )
    }

    private func loadLibrary(state: inout State) -> Effect<Action> {
        if state.albums.isEmpty, let cached = library.cachedAlbums()?.libraryVisible, !cached.isEmpty {
            state.albums = cached
            state.libraryReady = true
        }
        state.isLoading = state.albums.isEmpty
        state.errorMessage = nil
        return .merge(
            .run { send in
                do {
                    await send(.albumsLoaded(try await library.albums()))
                } catch {
                    await send(.albumsFailed)
                }
            },
            .run { send in
                if let items = try? await library.recommendations() {
                    await send(.recommendationsLoaded(items))
                }
            }
        )
    }

    /// 历史接口已经把本地待同步记录和服务端记录按最近收听顺序合并。
    /// 先过滤不可听的集，再按专辑取第一条。同名但不同 ID 的专辑不能合并。
    static func recentAlbums(_ histories: [ListenHistoryItem], gate: LibraryEpisodeGate?) -> [ListenHistoryItem] {
        var recent: [ListenHistoryItem] = []
        for item in histories {
            if let gate, !gate.allowsEpisode(sutraId: item.sutraId, itemId: item.itemId) { continue }
            let duplicate = recent.contains { other in
                if !item.sutraId.isEmpty, !other.sutraId.isEmpty { return item.sutraId == other.sutraId }
                return !item.sutraName.isEmpty && item.sutraName == other.sutraName
            }
            if duplicate { continue }
            recent.append(item)
            if recent.count == 3 { break }
        }
        return recent
    }

    private func loadRecentHistories() -> Effect<Action> {
        .run { [library] send in
            let albums = (try? await library.albums()) ?? library.cachedAlbums()
            // 请求失败时保留现有卡片，成功返回空列表才清空。
            guard let histories = try? await library.histories() else { return }
            let gate: LibraryEpisodeGate?
            if let albums {
                gate = await LibraryVisibility.gate(albums: albums) { id in
                    (try? await library.items(id)) ?? library.cachedItems(id) ?? []
                }
            } else {
                gate = nil
            }
            let recent = Self.recentAlbums(histories, gate: gate)
            let covers = await CoverLookup.signed(for: Set(recent.map(\.sutraId)), library: library)
            // 不为百分比单独请求整张专辑。缓存尚未就绪时显示已听时间。
            var durations: [String: Int] = [:]
            for item in recent where !item.sutraId.isEmpty {
                if let episode = library.cachedItems(item.sutraId)?.first(where: { $0.id == item.itemId }) {
                    durations[item.itemId] = episode.durationSeconds
                }
            }
            try Task.checkCancellation()
            await send(.historiesLoaded(recent, covers: covers, durations: durations))
        }
        .cancellable(id: HomeHistoryWatchID.load, cancelInFlight: true)
    }

    /// Refresh the history card whenever a listen-history entry is written (playback started/paused/switched).
    private func watchHistory() -> Effect<Action> {
        .run { send in
            for await _ in NotificationCenter.default.notifications(named: .htzHistoryDidChange) {
                await send(.historyChanged)
            }
        }
        .cancellable(id: HomeHistoryWatchID.id, cancelInFlight: true)
    }

    private func watchLibraryRefresh() -> Effect<Action> {
        .run { send in
            for await _ in NotificationCenter.default.notifications(named: .htzLibraryShouldRefresh) {
                await send(.refresh)
            }
        }
        .cancellable(id: HomeLibraryWatchID.id, cancelInFlight: true)
    }

    private func loadDashboard(force: Bool = false) -> Effect<Action> {
        .merge(
            loadRecentHistories(),
            .run { send in
                await send(.studyLoaded(await HomeStats.loadStudy(unionid: AuthManager.shared.unionid ?? "", library: library)))
            },
            .run { send in
                let unionid = AuthManager.shared.unionid ?? ""
                await send(.groupsLoaded(await library.groupsDailyStatus(unionid)))
            },
            .run { send in
                await send(.shanbenCircleLoaded(await library.shanbenCirclePreviews(force)))
            },
            .run { send in
                await send(.checkInCircleLoaded(await library.checkInCirclePreviews(force)))
            }
        )
    }
}

enum HomeHistoryWatchID: Hashable { case id, load }
enum HomeLibraryWatchID: Hashable { case id }
enum AlbumsHistoryWatchID: Hashable { case id }
enum AlbumsLibraryWatchID: Hashable { case id }

@Reducer
public struct AlbumsFeature {
    @ObservableState
    public struct State: Equatable {
        public var albums: [Album] = []
        public var recent: ListenHistoryItem?
        public var isLoading = false
        public var errorMessage: String?
        public var didAutoRetryAlbumLoad = false
        public var path = StackState<LibraryPath.State>()

        public init() {}

        public var recentAlbum: Album? {
            guard let recent else { return nil }
            return albums.first { $0.id == recent.sutraId }
        }
    }

    public enum Action: Equatable {
        case onAppear
        case historyChanged
        case refresh
        case albumsLoaded([Album])
        case albumsFailed
        case recentLoaded(ListenHistoryItem?)
        case albumTapped(Album)
        case resumeRecent
        case historyTapped
        case searchTapped
        case path(StackActionOf<LibraryPath>)
    }

    @Dependency(\.library) var library
    @Dependency(\.playback) var playback

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .onAppear:
                return .merge(
                    state.albums.isEmpty ? .send(.refresh) : loadRecent(),
                    .run { send in
                        for await _ in NotificationCenter.default.notifications(named: .htzHistoryDidChange) {
                            await send(.historyChanged)
                        }
                    }
                    .cancellable(id: AlbumsHistoryWatchID.id, cancelInFlight: true),
                    .run { send in
                        for await _ in NotificationCenter.default.notifications(named: .htzLibraryShouldRefresh) {
                            await send(.refresh)
                        }
                    }
                    .cancellable(id: AlbumsLibraryWatchID.id, cancelInFlight: true)
                )

            case .historyChanged:
                return loadRecent()

            case .refresh:
                if state.albums.isEmpty, let cached = library.cachedAlbums()?.libraryVisible, !cached.isEmpty {
                    state.albums = cached
                }
                state.isLoading = state.albums.isEmpty
                state.errorMessage = nil
                return .merge(
                    .run { send in
                        do {
                            await send(.albumsLoaded(try await library.albums()))
                        } catch {
                            await send(.albumsFailed)
                        }
                    },
                    loadRecent()
                )

            case let .albumsLoaded(albums):
                state.isLoading = false
                state.didAutoRetryAlbumLoad = false
                state.errorMessage = nil
                let visible = albums.libraryVisible
                state.albums = visible
                HTZImageCache.prefetch(visible.compactMap { $0.imageUrl.flatMap(URL.init(string:)) })
                let ids = visible.map(\.id)
                return .run { [library] _ in
                    await library.prefetchItems(ids)
                }

            case .albumsFailed:
                state.isLoading = false
                guard state.albums.isEmpty else { return .none }
                if !state.didAutoRetryAlbumLoad {
                    state.didAutoRetryAlbumLoad = true
                    state.errorMessage = nil
                    state.isLoading = true
                    return .run { send in
                        try await Task.sleep(nanoseconds: 800_000_000)
                        await send(.refresh)
                    }
                }
                state.errorMessage = "暂时无法加载专辑，请检查网络后重试"
                return .none

            case let .recentLoaded(item):
                state.recent = item
                return .none

            case let .albumTapped(album):
                state.path.append(.albumDetail(AlbumDetailFeature.State(album: album)))
                return .none

            case .resumeRecent:
                guard let recent = state.recent else { return .none }
                let cover = state.recentAlbum?.imageUrl
                return .run { [library] _ in
                    let queue = await HistoryPlayback.queue(for: recent, cover: cover, library: library)
                    await playback.play(queue.tracks, queue.index, true, Double(recent.lastPositionSeconds))
                }

            case .historyTapped:
                state.path.append(.history(HistoryFeature.State()))
                return .none

            case .searchTapped:
                state.path.append(.search(SearchFeature.State()))
                return .none

            case .path:
                return .none
            }
        }
        .forEach(\.path, action: \.path)
    }

    private func loadRecent() -> Effect<Action> {
        .run { send in
            let albums = try? await library.albums()
            let histories = (try? await library.histories()) ?? []
            let first: ListenHistoryItem?
            if let albums {
                let gate = await LibraryVisibility.gate(albums: albums) { id in
                    (try? await library.items(id)) ?? library.cachedItems(id) ?? []
                }
                first = histories.first { gate.allowsEpisode(sutraId: $0.sutraId, itemId: $0.itemId) }
            } else {
                first = histories.first
            }
            await send(.recentLoaded(first))
        }
    }
}
