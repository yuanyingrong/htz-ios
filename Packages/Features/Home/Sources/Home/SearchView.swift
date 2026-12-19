import Foundation
import SwiftUI
import ComposableArchitecture
import DesignSystem
import NetworkKit
import PlayerFeature

/// 搜索范围（对齐安卓 `SearchScope`）。
public enum SearchScope: String, Equatable, CaseIterable, Sendable {
    case all
    case title
    case similar

    public var titleOnly: Bool { self == .title }
    public var similar: Bool { self == .similar }

    public var label: String {
        switch self {
        case .all: return "全部"
        case .title: return "音频标题"
        case .similar: return "模糊匹配"
        }
    }
}

@Reducer
public struct SearchFeature {
    @ObservableState
    public struct State: Equatable {
        public var query = ""
        public var keyword = ""
        /// 全部 / 音频标题 / 模糊匹配；切换后按当前关键词重搜。
        public var searchScope: SearchScope = .all
        /// Raw (unfiltered) lyric hits loaded so far.
        public var hits: [SearchHit] = []
        public var matchedAlbums: [Album] = []
        /// 书架可见专辑（筛选 / 本地名匹配用）。
        public var allAlbums: [Album] = []
        /// 全量专辑（含未上架可见的），搜索点播放时按名解析。
        public var catalogAlbums: [Album] = []
        /// Set after the first albums fetch so empty `allAlbums` means "none visible", not "not loaded".
        public var albumsReady = false
        /// Trial episode ids for unpaid paid (teaser) albums — other hits from those albums are hidden.
        public var teaserItemIDs: Set<String> = []
        /// 搜索行封面：专辑名 / 去书名号后的名字 → 封面 URL（用全量专辑建索引，不限可见书架）。
        public var hitCovers: [String: String] = [:]
        /// 同上键 → 专辑 id，封面缺失时再按 id 去签一轮。
        public var coverAlbumIDs: [String: String] = [:]
        public var recent: [String] = SearchHistoryStore.load()
        public var isLoading = false
        public var isLoadingMore = false
        public var hasMore = false
        public var offset = 0
        public var autoFillPages = 0
        /// Album name chosen in the filter bar; empty = all albums.
        public var filterAlbum = ""
        /// 当前筛选专辑的「纯标题 → 集数」；选定专辑后按集数升序（对齐安卓专辑详情默认顺序）。
        public var lessonOrderAlbum = ""
        public var lessonByTitle: [String: Int] = [:]
        /// Albums that hit the current keyword across search pages (Android `SearchAlbumsTask`).
        public var albumHitNames: [String] = []
        public var albumHitsKeyword = ""
        /// 专辑统计是按哪个搜索范围扫的；范围变了要重扫。
        public var albumHitsTitleOnly = false
        public var albumHitsLoading = false
        /// 结果比书架先到时先放这里（已按范围筛过），书架好了再按可见性过滤上屏，不用重搜一遍。
        var pendingHits: [SearchHit]?
        /// 「找相似」排除的源行条目 id，发一次请求后清空。
        public var similarExcludeItemIds: [String] = []
        public var toast: String?

        public init(initialAlbum: String? = nil) {
            filterAlbum = initialAlbum ?? ""
        }

        public var isSearching: Bool { !keyword.isEmpty }

        /// 搜索框占位，随范围和专辑筛选变化（对齐安卓 `searchHint`）。
        public var searchPrompt: String {
            switch searchScope {
            case .similar:
                return "描述意思，找相近的原文或讲解"
            case .title:
                return filterAlbum.isEmpty
                    ? "搜索音频标题"
                    : "在「\(filterAlbum)」中搜索音频标题"
            case .all:
                return filterAlbum.isEmpty
                    ? "搜索专辑、原文、讲解"
                    : "在「\(filterAlbum)」中搜索"
            }
        }

        /// Android: the server can't scope a search to one album, so filtering happens on the client.
        /// 模糊匹配没有专辑维度，不做客户端专辑过滤。
        /// 选定专辑后按本地集数升序，同一集再按命中时间升序；本地还没有集数时保持服务端相关度顺序。
        public var visibleHits: [SearchHit] {
            if searchScope.similar || filterAlbum.isEmpty { return hits }
            let filtered = hits.filter { $0.sutraTitle == filterAlbum }
            let lessons = lessonOrderAlbum == filterAlbum ? lessonByTitle : [:]
            return SearchFeature.sortByLessonAscending(filtered, lessons: lessons)
        }

        /// 本地专辑名匹配只在「全部」里展示。
        public var visibleAlbums: [Album] {
            searchScope == .all && filterAlbum.isEmpty ? matchedAlbums : []
        }

        /// 专辑筛选只在全部 / 音频标题显示。
        public var showsAlbumFilter: Bool { !searchScope.similar }

        var requestSize: Int { filterAlbum.isEmpty ? SearchFeature.pageSize : SearchFeature.filterPageSize }

        /// Albums in the filter sheet. Prefer the background scan (full keyword coverage);
        /// fall back to currently loaded hits so the sheet is usable before the scan finishes.
        public var filterOptions: [String] {
            var hitCounts: [String: Int] = [:]
            var hitOrder: [String] = []
            for hit in hits where !hit.sutraTitle.isEmpty {
                if hitCounts[hit.sutraTitle] == nil { hitOrder.append(hit.sutraTitle) }
                hitCounts[hit.sutraTitle, default: 0] += 1
            }

            let scanned = (albumHitsKeyword == keyword && albumHitsTitleOnly == searchScope.titleOnly) ? albumHitNames : []
            if scanned.isEmpty {
                var order = hitOrder
                if !filterAlbum.isEmpty, hitCounts[filterAlbum] == nil { order.append(filterAlbum) }
                return order.enumerated()
                    .sorted { lhs, rhs in
                        let l = hitCounts[lhs.element] ?? 0, r = hitCounts[rhs.element] ?? 0
                        return l != r ? l > r : lhs.offset < rhs.offset
                    }
                    .map(\.element)
            }

            // Android `withLoadedHits`: scanned order first, then extras only in loaded hits.
            var result = scanned
            let seen = Set(scanned)
            result.append(contentsOf: hitOrder
                .filter { !seen.contains($0) }
                .sorted { (hitCounts[$0] ?? 0) > (hitCounts[$1] ?? 0) })
            if !filterAlbum.isEmpty, !result.contains(filterAlbum) {
                result.append(filterAlbum)
            }
            return result
        }
    }

    public enum Action: BindableAction, Equatable {
        case binding(BindingAction<State>)
        case onAppear
        case onDisappear
        case albumsLoaded([Album], trialItemIDs: Set<String>)
        case liveSearch
        case submit
        case useRecent(String)
        case deleteRecent(String)
        case selectScope(SearchScope)
        case selectFilter(String)
        /// 打开「筛选专辑」弹窗：此时才开始统计命中专辑（最多翻 10 页），不在每次搜索时白跑。
        case filterOpened
        case loadMore
        case page(keyword: String, hits: [SearchHit], rawCount: Int, reset: Bool, titleOnly: Bool)
        case similarLoaded(keyword: String, hits: [SearchHit])
        case albumHits(keyword: String, names: [String], done: Bool, titleOnly: Bool)
        case lessonOrderLoaded(album: String, lessons: [String: Int])
        case coversLoaded([String: String])
        case failed(keyword: String, message: String)
        case hitTapped(SearchHit)
        case findSimilar(SearchHit)
        case toast(String?)
    }

    static let pageSize = 20
    static let filterPageSize = 100
    static let maxAutoFillPages = 10
    /// Matches Android `SearchAlbumsTask`: walk search pages to list every hit album.
    static let albumHitsPageSize = 100
    static let albumHitsMaxPages = 10

    @Dependency(\.library) var library
    @Dependency(\.playback) var playback
    @Dependency(\.continuousClock) var clock

    public init() {}

    public var body: some ReducerOf<Self> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding(\.query):
                let trimmed = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.count > 1 {
                    // 退格回到已搜的词时，要把等待中的另一个词的防抖撤掉，否则它还会触发。
                    guard trimmed != state.keyword else { return .cancel(id: SearchDebounce.id) }
                    return .run { send in
                        try await clock.sleep(for: .milliseconds(350))
                        await send(.liveSearch)
                    }
                    .cancellable(id: SearchDebounce.id, cancelInFlight: true)
                }
                // Android: fewer than 2 characters falls back to the history list.
                state.keyword = ""
                state.hits = []
                state.matchedAlbums = []
                state.albumHitNames = []
                state.albumHitsKeyword = ""
                state.albumHitsTitleOnly = false
                state.albumHitsLoading = false
                state.pendingHits = nil
                state.lessonOrderAlbum = ""
                state.lessonByTitle = [:]
                state.isLoading = false
                state.isLoadingMore = false
                state.hasMore = false
                return .merge(
                    .cancel(id: SearchDebounce.id),
                    .cancel(id: SearchRequest.id),
                    .cancel(id: AlbumHitsRequest.id),
                    .cancel(id: LessonOrderRequest.id)
                )

            case .binding:
                return .none

            case .onAppear:
                return .merge(
                    state.allAlbums.isEmpty
                        ? .run { send in
                            // 先用上次拉到的书架出结果，再后台刷新；刷新失败不覆盖已有书架。
                            let cached = library.cachedAlbums() ?? []
                            if !cached.isEmpty {
                                await send(await Self.gated(cached, library: library))
                            }
                            if let fresh = await Self.fetchAlbums(library: library, keepOnFailure: !cached.isEmpty) {
                                await send(fresh)
                            }
                        }
                        : .none,
                    .run { send in
                        for await _ in NotificationCenter.default.notifications(named: .htzLibraryShouldRefresh) {
                            if let fresh = await Self.fetchAlbums(library: library, keepOnFailure: false) {
                                await send(fresh)
                            }
                        }
                    }
                    .cancellable(id: SearchLibraryWatch.id, cancelInFlight: true)
                )

            case .onDisappear:
                if state.isSearching {
                    SearchHistoryStore.add(state.keyword)
                    state.recent = SearchHistoryStore.load()
                }
                return .none

            case let .albumsLoaded(albums, trialItemIDs):
                state.albumsReady = true
                let visible = albums.libraryVisible
                state.catalogAlbums = albums
                state.allAlbums = visible
                state.teaserItemIDs = trialItemIDs
                let indexed = Self.coverIndex(albums)
                state.hitCovers.merge(indexed.covers) { _, new in new }
                state.coverAlbumIDs.merge(indexed.ids) { _, new in new }
                let index = Self.nameIndex(visible)
                state.hits = state.hits.filter { Self.allowsHit($0, index: index, trialItemIDs: trialItemIDs) }
                var effects: [Effect<Action>] = []
                if state.isSearching {
                    state.matchedAlbums = Self.match(visible, keyword: state.keyword)
                    // 结果比书架先到：现在按可见性过滤上屏（不再重搜一遍）。
                    if let pending = state.pendingHits {
                        state.pendingHits = nil
                        if state.searchScope.similar {
                            effects.append(applySimilar(&state, pending))
                        } else {
                            effects.append(applyPage(
                                &state,
                                keyword: state.keyword,
                                scoped: pending,
                                reset: true,
                                titleOnly: state.searchScope.titleOnly
                            ))
                        }
                    }
                }
                // 书架晚到时补拉筛选专辑的集数，才能按升序排。
                if !state.filterAlbum.isEmpty {
                    effects.append(loadLessonOrder(albumName: state.filterAlbum, albums: visible))
                }
                if !state.hits.isEmpty {
                    effects.append(prefetchMissingCovers(state))
                }
                return effects.isEmpty ? .none : .merge(effects)

            case let .coversLoaded(covers):
                guard !covers.isEmpty else { return .none }
                state.hitCovers.merge(covers) { _, new in new }
                return .none

            case let .useRecent(query):
                state.query = query
                return .send(.submit)

            case let .deleteRecent(item):
                SearchHistoryStore.remove(item)
                state.recent = SearchHistoryStore.load()
                return .none

            case .liveSearch:
                let keyword = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
                guard keyword.count > 1 else { return .none }
                return startSearch(&state, keyword: keyword)

            case .submit:
                let keyword = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !keyword.isEmpty else {
                    state.toast = "未输入任何内容"
                    return .none
                }
                guard keyword.count > 1 else {
                    state.toast = "输入内容过短"
                    return .none
                }
                SearchHistoryStore.add(keyword)
                state.recent = SearchHistoryStore.load()
                return .merge(.cancel(id: SearchDebounce.id), startSearch(&state, keyword: keyword))

            case let .selectScope(scope):
                guard scope != state.searchScope else { return .none }
                state.searchScope = scope
                guard state.isSearching else { return .none }
                return startSearch(&state, keyword: state.keyword)

            case let .selectFilter(album):
                guard album != state.filterAlbum else { return .none }
                state.filterAlbum = album
                if album.isEmpty {
                    state.lessonOrderAlbum = ""
                    state.lessonByTitle = [:]
                }
                guard state.isSearching else {
                    return album.isEmpty ? .none : loadLessonOrder(albumName: album, albums: state.allAlbums)
                }
                return startSearch(&state, keyword: state.keyword)

            case let .lessonOrderLoaded(album, lessons):
                guard album == state.filterAlbum else { return .none }
                state.lessonOrderAlbum = album
                state.lessonByTitle = lessons
                return .none

            case .loadMore:
                guard !state.searchScope.similar else { return .none }
                guard state.hasMore, !state.isLoading, !state.isLoadingMore, state.isSearching else { return .none }
                state.autoFillPages = 0
                state.isLoadingMore = true
                return fetch(
                    keyword: state.keyword,
                    offset: state.offset,
                    limit: state.requestSize,
                    reset: false,
                    titleOnly: state.searchScope.titleOnly
                )

            case let .page(keyword, hits, rawCount, reset, titleOnly):
                guard keyword == state.keyword,
                      !state.searchScope.similar,
                      titleOnly == state.searchScope.titleOnly else { return .none }
                // `offset` is a document offset: it advances by the requested size, not by the returned count.
                state.offset += state.requestSize
                // The server drops hits with empty highlights, so only an empty raw page means the end.
                state.hasMore = rawCount > 0
                // 「全部」只留讲解；「音频标题」服务端已按标题去重，原文/讲解都保留。
                let scoped = titleOnly
                    ? hits
                    : hits.filter { $0.lrcType.isEmpty || $0.lrcType == "explanation" }
                // 书架还没好：先存着（保持加载中），书架到了再过滤上屏，不重搜。
                guard state.albumsReady else {
                    state.pendingHits = scoped
                    return .none
                }
                return applyPage(&state, keyword: keyword, scoped: scoped, reset: reset, titleOnly: titleOnly)

            case let .similarLoaded(keyword, hits):
                guard keyword == state.keyword, state.searchScope.similar else { return .none }
                state.hasMore = false
                guard state.albumsReady else {
                    state.pendingHits = hits
                    return .none
                }
                return applySimilar(&state, hits)

            case .filterOpened:
                guard state.isSearching, !state.searchScope.similar else { return .none }
                let titleOnly = state.searchScope.titleOnly
                // 这个关键词和范围已经统计过（或正在统计）就不再重扫。
                guard state.albumHitsKeyword != state.keyword || state.albumHitsTitleOnly != titleOnly else {
                    return .none
                }
                state.albumHitNames = []
                state.albumHitsKeyword = state.keyword
                state.albumHitsTitleOnly = titleOnly
                state.albumHitsLoading = true
                return fetchAlbumHits(keyword: state.keyword, titleOnly: titleOnly)

            case let .albumHits(keyword, names, done, titleOnly):
                guard keyword == state.keyword,
                      !state.searchScope.similar,
                      titleOnly == state.searchScope.titleOnly else { return .none }
                state.albumHitsKeyword = keyword
                state.albumHitsTitleOnly = titleOnly
                state.albumHitNames = names
                if done { state.albumHitsLoading = false }
                return .none

            case let .failed(keyword, message):
                guard keyword == state.keyword else { return .none }
                state.pendingHits = nil
                state.isLoading = false
                state.isLoadingMore = false
                state.hasMore = false
                state.albumHitsLoading = false
                state.toast = message
                return .none

            case let .hitTapped(hit):
                // 播放列表用整张专辑；只把歌词命中时间当作起播点（seek）。
                let albums = state.catalogAlbums.isEmpty ? state.allAlbums : state.catalogAlbums
                let covers = state.hitCovers
                return .run { [library, playback] send in
                    guard let album = Self.album(named: hit.sutraTitle, in: albums) else {
                        await send(.toast("未找到对应专辑"))
                        return
                    }
                    let teaserOnly = album.isPaid && !album.isPurchased
                    let raw: [SutraItem]
                    if let cached = library.cachedItems(album.id), !cached.isEmpty {
                        raw = cached
                    } else {
                        raw = (try? await library.items(album.id)) ?? []
                    }
                    let items = AlbumDetailFeature.accessibleItems(
                        AlbumDetailFeature.sortedAscending(raw),
                        needsPurchase: teaserOnly
                    )
                    guard let matched = Self.matchItem(hit, in: items),
                          let startIndex = items.firstIndex(where: { $0.id == matched.id }) else {
                        await send(.toast("未找到对应章节"))
                        return
                    }
                    let cover = Self.coverURL(forAlbumNamed: hit.sutraTitle, covers: covers) ?? album.imageUrl
                    let tracks = items.enumerated().map { index, item in
                        QueueTrack(
                            item: item,
                            sutraId: album.id,
                            albumName: album.name,
                            cover: cover,
                            // 同一集已在播时，播放器只认 cueSeconds 才跳到歌词命中点。
                            cueSeconds: index == startIndex && hit.startSeconds > 1 ? hit.startSeconds : nil
                        )
                    }
                    await playback.play(tracks, startIndex, true, hit.startSeconds)
                }

            case let .findSimilar(hit):
                let key = String(Self.plainTitle(hit.content).prefix(200))
                guard !key.isEmpty else {
                    state.toast = "该条目没有可匹配的内容"
                    return .none
                }
                state.query = key
                state.searchScope = .similar
                state.similarExcludeItemIds = hit.itemId.isEmpty ? [] : [hit.itemId]
                return .merge(.cancel(id: SearchDebounce.id), startSearch(&state, keyword: key))

            case let .toast(message):
                state.toast = message
                return .none
            }
        }
    }

    private func startSearch(_ state: inout State, keyword: String) -> Effect<Action> {
        let scope = state.searchScope
        state.keyword = keyword
        state.hits = []
        state.pendingHits = nil
        state.offset = 0
        state.autoFillPages = 0
        state.isLoading = true
        state.isLoadingMore = false
        // 模糊匹配单页、无下一页；也不插本地专辑名匹配。
        state.hasMore = !scope.similar
        state.matchedAlbums = scope == .all ? Self.match(state.allAlbums, keyword: keyword) : []

        if scope.similar {
            state.albumHitNames = []
            state.albumHitsKeyword = ""
            state.albumHitsTitleOnly = false
            state.albumHitsLoading = false
            let exclude = state.similarExcludeItemIds
            state.similarExcludeItemIds = []
            return .merge(
                .cancel(id: AlbumHitsRequest.id),
                fetchSimilar(keyword: keyword, excludeItemIds: exclude)
            )
        }

        let titleOnly = scope.titleOnly
        // 关键词或搜索范围变了：旧的命中专辑统计作废。新的统计等用户打开筛选弹窗再扫（`filterOpened`），
        // 不在每次搜索（含输入中的实时搜索）时白翻最多 10 页。
        let list = fetch(keyword: keyword, offset: 0, limit: state.requestSize, reset: true, titleOnly: titleOnly)
        var effects: [Effect<Action>] = [list]
        if state.albumHitsKeyword != keyword || state.albumHitsTitleOnly != titleOnly {
            state.albumHitNames = []
            state.albumHitsKeyword = ""
            state.albumHitsTitleOnly = false
            state.albumHitsLoading = false
            effects.append(.cancel(id: AlbumHitsRequest.id))
        }
        if state.filterAlbum.isEmpty {
            state.lessonOrderAlbum = ""
            state.lessonByTitle = [:]
            effects.append(.cancel(id: LessonOrderRequest.id))
        } else if state.lessonOrderAlbum != state.filterAlbum || state.lessonByTitle.isEmpty {
            effects.append(loadLessonOrder(albumName: state.filterAlbum, albums: state.allAlbums))
        }
        return .merge(effects)
    }

    /// 一页结果上屏：按书架可见性过滤、合并、必要时继续自动翻页。
    private func applyPage(
        _ state: inout State,
        keyword: String,
        scoped: [SearchHit],
        reset: Bool,
        titleOnly: Bool
    ) -> Effect<Action> {
        state.isLoading = false
        state.isLoadingMore = false
        let index = Self.nameIndex(state.allAlbums)
        let kept = scoped.filter { Self.allowsHit($0, index: index, trialItemIDs: state.teaserItemIDs) }
        let merged = reset ? kept : state.hits + kept
        let deduped = titleOnly ? Self.dedupeByAlbumAndTitle(merged) : Self.dedupeHits(merged)
        state.hits = state.filterAlbum.isEmpty
            ? Self.prioritizeExactMatches(deduped, keyword: keyword)
            : deduped

        // Filtering may leave less than a screenful; keep paging (bounded) like Android.
        let visibleCount = state.visibleHits.count
        if state.hasMore, visibleCount < Self.pageSize, state.autoFillPages < Self.maxAutoFillPages {
            state.autoFillPages += 1
            state.isLoadingMore = true
            return .merge(
                fetch(
                    keyword: keyword,
                    offset: state.offset,
                    limit: state.requestSize,
                    reset: false,
                    titleOnly: titleOnly
                ),
                prefetchMissingCovers(state)
            )
        }
        if visibleCount == 0 {
            state.hasMore = false
            if state.visibleAlbums.isEmpty { state.toast = "未查询到数据" }
        }
        return prefetchMissingCovers(state)
    }

    private func applySimilar(_ state: inout State, _ hits: [SearchHit]) -> Effect<Action> {
        state.isLoading = false
        state.isLoadingMore = false
        let index = Self.nameIndex(state.allAlbums)
        state.hits = hits.filter { Self.allowsHit($0, index: index, trialItemIDs: state.teaserItemIDs) }
        if state.hits.isEmpty {
            state.toast = "未查询到数据"
        }
        return prefetchMissingCovers(state)
    }

    /// 结果行对不上书架封面时，按专辑 id 补签一轮（安卓用本地条目的 sutraId 取封面）。
    private func prefetchMissingCovers(_ state: State) -> Effect<Action> {
        let needed = Set(state.hits.map(\.sutraTitle)).filter {
            Self.coverURL(forAlbumNamed: $0, covers: state.hitCovers) == nil
        }
        let pairs: [(title: String, id: String)] = needed.compactMap { title in
            let id = state.coverAlbumIDs[title] ?? state.coverAlbumIDs[Self.normalizedAlbumName(title)]
            guard let id, !id.isEmpty else { return nil }
            return (title, id)
        }
        guard !pairs.isEmpty else { return .none }
        return .run { [library] send in
            var found: [String: String] = [:]
            await withTaskGroup(of: (String, String)?.self) { group in
                for pair in pairs {
                    group.addTask {
                        guard let url = await library.coverURL(pair.id), !url.isEmpty else { return nil }
                        return (pair.title, url)
                    }
                }
                for await entry in group {
                    guard let entry else { continue }
                    found[entry.0] = entry.1
                    found[Self.normalizedAlbumName(entry.0)] = entry.1
                }
            }
            await send(.coversLoaded(found))
        }
        .cancellable(id: SearchCoverRequest.id, cancelInFlight: false)
    }

    /// 本地专辑条目的集数映射；查不到时返回空表，列表保持服务端相关度顺序。
    private func loadLessonOrder(albumName: String, albums: [Album]) -> Effect<Action> {
        .run { [library] send in
            guard let album = albums.first(where: { $0.name == albumName }) else {
                await send(.lessonOrderLoaded(album: albumName, lessons: [:]))
                return
            }
            var items = library.cachedItems(album.id) ?? []
            if items.isEmpty {
                items = (try? await library.items(album.id)) ?? []
            }
            var map: [String: Int] = [:]
            for item in items {
                let title = (item.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { continue }
                let lesson = item.lesson ?? Self.titleNumber(title)
                if let existing = map[title] {
                    map[title] = min(existing, lesson)
                } else {
                    map[title] = lesson
                }
            }
            await send(.lessonOrderLoaded(album: albumName, lessons: map))
        }
        .cancellable(id: LessonOrderRequest.id, cancelInFlight: true)
    }

    private func fetch(keyword: String, offset: Int, limit: Int, reset: Bool, titleOnly: Bool) -> Effect<Action> {
        .run { [library] send in
            do {
                let hits = titleOnly
                    ? try await library.searchTitle(keyword, offset, limit)
                    : try await library.search(keyword, offset, limit)
                await send(.page(keyword: keyword, hits: hits, rawCount: hits.count, reset: reset, titleOnly: titleOnly))
            } catch {
                await send(.failed(keyword: keyword, message: "搜索失败，请检查网络"))
            }
        }
        .cancellable(id: SearchRequest.id, cancelInFlight: true)
    }

    private func fetchSimilar(keyword: String, excludeItemIds: [String]) -> Effect<Action> {
        .run { [library] send in
            do {
                let hits = try await library.searchSimilar(keyword, SearchFeature.pageSize, excludeItemIds)
                await send(.similarLoaded(keyword: keyword, hits: hits))
            } catch {
                let message = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
                await send(.failed(
                    keyword: keyword,
                    message: message.isEmpty ? "模糊匹配暂不可用，请稍后再试" : message
                ))
            }
        }
        .cancellable(id: SearchRequest.id, cancelInFlight: true)
    }

    /// Walk search pages and collect every hit album (Android `SearchAlbumsTask`).
    /// 「全部」只统计讲解；「音频标题」统计服务端返回的全部行。
    private func fetchAlbumHits(keyword: String, titleOnly: Bool) -> Effect<Action> {
        .run { [library] send in
            var counts: [String: Int] = [:]
            var firstSeen: [String] = []
            for page in 0..<Self.albumHitsMaxPages {
                let offset = page * Self.albumHitsPageSize
                let pageHits: [SearchHit]
                do {
                    pageHits = titleOnly
                        ? try await library.searchTitle(keyword, offset, Self.albumHitsPageSize)
                        : try await library.search(keyword, offset, Self.albumHitsPageSize)
                } catch {
                    break
                }
                if pageHits.isEmpty { break }
                for hit in pageHits {
                    if !titleOnly, !(hit.lrcType.isEmpty || hit.lrcType == "explanation") { continue }
                    let name = hit.sutraTitle
                    guard !name.isEmpty else { continue }
                    if counts[name] == nil { firstSeen.append(name) }
                    counts[name, default: 0] += 1
                }
                let sorted = firstSeen.sorted { (counts[$0] ?? 0) > (counts[$1] ?? 0) }
                await send(.albumHits(keyword: keyword, names: sorted, done: false, titleOnly: titleOnly))
            }
            let sorted = firstSeen.sorted { (counts[$0] ?? 0) > (counts[$1] ?? 0) }
            await send(.albumHits(keyword: keyword, names: sorted, done: true, titleOnly: titleOnly))
        }
        .cancellable(id: AlbumHitsRequest.id, cancelInFlight: true)
    }

    static func match(_ albums: [Album], keyword: String) -> [Album] {
        let needle = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        return albums
            .filter { $0.name.localizedCaseInsensitiveContains(needle) }
            .enumerated()
            .sorted { lhs, rhs in
                let lRank = albumMatchRank(lhs.element.name, keyword: needle)
                let rRank = albumMatchRank(rhs.element.name, keyword: needle)
                return lRank != rRank ? lRank < rRank : lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    private static func albumMatchRank(_ name: String, keyword: String) -> Int {
        let norm = normalizedAlbumName(name)
        if name.caseInsensitiveCompare(keyword) == .orderedSame
            || norm.caseInsensitiveCompare(keyword) == .orderedSame {
            return 0
        }
        if name.lowercased().hasPrefix(keyword.lowercased())
            || norm.lowercased().hasPrefix(keyword.lowercased()) {
            return 1
        }
        return 2
    }

    /// 精确匹配排前面（稳定排序）：纯标题精确匹配 > 标题含完整词 > 摘要含完整词 > 其余分词命中。
    static func prioritizeExactMatches(_ hits: [SearchHit], keyword: String) -> [SearchHit] {
        let needle = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hits.count > 1, !needle.isEmpty else { return hits }
        return hits.enumerated()
            .sorted { lhs, rhs in
                let lRank = hitMatchRank(lhs.element, keyword: needle)
                let rRank = hitMatchRank(rhs.element, keyword: needle)
                return lRank != rRank ? lRank < rRank : lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    private static func hitMatchRank(_ hit: SearchHit, keyword: String) -> Int {
        let title = plainTitle(hit.title)
        if title.caseInsensitiveCompare(keyword) == .orderedSame { return 0 }
        if title.localizedCaseInsensitiveContains(keyword) { return 1 }
        if stripTags(hit.content).localizedCaseInsensitiveContains(keyword) { return 2 }
        return 3
    }

    /// 搜索列表可见性：对齐安卓（结果页不过本地书架门禁，点播时再拦）。
    /// - 本地还没有这张专辑：仍展示（筛选弹窗里的专辑名来自搜索索引，不要求先在书架里）。
    /// - 免费 / 已购：全展示。
    /// - 未购有试听：只留能对上试听集 id 的行；搜索没带条目 id 时先展示，点播再拦。
    static func allowsHit(_ hit: SearchHit, albums: [Album], trialItemIDs: Set<String>) -> Bool {
        allowsHit(hit, index: nameIndex(albums), trialItemIDs: trialItemIDs)
    }

    /// 专辑名 → 专辑；同名取第一个（和原来的 `first(where:)` 一致）。
    static func nameIndex(_ albums: [Album]) -> [String: Album] {
        Dictionary(albums.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
    }

    static func allowsHit(_ hit: SearchHit, index: [String: Album], trialItemIDs: Set<String>) -> Bool {
        guard let album = index[hit.sutraTitle] else { return true }
        if album.showsAllEpisodes { return true }
        if hit.itemId.isEmpty { return true }
        return trialItemIDs.contains(hit.itemId)
    }

    /// 选定专辑后按集数升序；同一集再按命中时间升序；对不上集数的排后面。
    /// 没有本地集数时保持服务端相关度顺序（同一标题内仍按时间升序）。
    static func sortByLessonAscending(_ hits: [SearchHit], lessons: [String: Int]) -> [SearchHit] {
        guard hits.count > 1 else { return hits }
        let keyed = hits.enumerated().map { offset, hit in
            (
                offset: offset,
                lesson: lessons[plainTitle(hit.title)] ?? Int.max,
                time: hit.startSeconds,
                title: plainTitle(hit.title),
                hit: hit
            )
        }
        if lessons.isEmpty {
            // 没有集数：不同标题保持原相对顺序，同一标题内按时间升序。
            var titleOrder: [String: Int] = [:]
            for item in keyed where titleOrder[item.title] == nil {
                titleOrder[item.title] = item.offset
            }
            return keyed
                .sorted { lhs, rhs in
                    let leftGroup = titleOrder[lhs.title] ?? lhs.offset
                    let rightGroup = titleOrder[rhs.title] ?? rhs.offset
                    if leftGroup != rightGroup { return leftGroup < rightGroup }
                    if lhs.time != rhs.time { return lhs.time < rhs.time }
                    return lhs.offset < rhs.offset
                }
                .map(\.hit)
        }
        return keyed
            .sorted { lhs, rhs in
                if lhs.lesson != rhs.lesson { return lhs.lesson < rhs.lesson }
                if lhs.time != rhs.time { return lhs.time < rhs.time }
                return lhs.offset < rhs.offset
            }
            .map(\.hit)
    }

    static func titleNumber(_ title: String) -> Int {
        let digits = title.prefix { $0.isNumber }
        return Int(digits) ?? Int.max
    }

    /// 去掉书名号等标点，避免搜索索引名「张庆祥讲《道德经》」对不上书架「张庆祥讲道德经」。
    static func normalizedAlbumName(_ name: String) -> String {
        name
            .replacingOccurrences(of: "《", with: "")
            .replacingOccurrences(of: "》", with: "")
            .replacingOccurrences(of: "〈", with: "")
            .replacingOccurrences(of: "〉", with: "")
            .replacingOccurrences(of: "「", with: "")
            .replacingOccurrences(of: "」", with: "")
            .replacingOccurrences(of: "『", with: "")
            .replacingOccurrences(of: "』", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func album(named name: String, in albums: [Album]) -> Album? {
        if let exact = albums.first(where: { $0.name == name }) { return exact }
        let norm = normalizedAlbumName(name)
        return albums.first { normalizedAlbumName($0.name) == norm }
    }

    /// 条目 id 优先；标题带高亮时用纯标题；原文行可能是歌词 / 音频文件 id（对齐安卓 `resolveSutraItem`）。
    static func matchItem(_ hit: SearchHit, in items: [SutraItem]) -> SutraItem? {
        if !hit.itemId.isEmpty, let byId = items.first(where: { $0.id == hit.itemId }) {
            return byId
        }
        let plain = plainTitle(hit.title)
        if let byTitle = items.first(where: { $0.title == hit.title || $0.title == plain }) {
            return byTitle
        }
        if !hit.id.isEmpty {
            return items.first(where: {
                $0.id == hit.id
                    || $0.originalLyricId == hit.id
                    || $0.explanationLyricId == hit.id
                    || $0.audioId == hit.id
            })
        }
        return nil
    }

    static func coverIndex(_ albums: [Album]) -> (covers: [String: String], ids: [String: String]) {
        var covers: [String: String] = [:]
        var ids: [String: String] = [:]
        for album in albums {
            ids[album.name] = album.id
            let norm = normalizedAlbumName(album.name)
            if ids[norm] == nil { ids[norm] = album.id }
            guard let url = album.imageUrl, !url.isEmpty else { continue }
            covers[album.name] = url
            if covers[norm] == nil { covers[norm] = url }
        }
        return (covers, ids)
    }

    static func coverURL(forAlbumNamed name: String, covers: [String: String]) -> String? {
        if let url = covers[name], !url.isEmpty { return url }
        let norm = normalizedAlbumName(name)
        if let url = covers[norm], !url.isEmpty { return url }
        return nil
    }

    /// 翻页后同一专辑同一标题可能再出现；标题搜索再收一次（对齐安卓 `dedupeByAlbumAndTitle`）。
    static func dedupeByAlbumAndTitle(_ hits: [SearchHit]) -> [SearchHit] {
        var seen = Set<String>()
        var unique: [SearchHit] = []
        unique.reserveCapacity(hits.count)
        for hit in hits {
            let key = hit.sutraTitle + "\u{0}" + plainTitle(hit.title)
            if seen.insert(key).inserted { unique.append(hit) }
        }
        return unique
    }

    /// 全部搜索翻页（尤其按专辑筛选自动翻页）时，服务端可能返回完全相同的命中行；按专辑+条目/标题+时间+正文去重。
    static func dedupeHits(_ hits: [SearchHit]) -> [SearchHit] {
        var seen = Set<String>()
        var unique: [SearchHit] = []
        unique.reserveCapacity(hits.count)
        for hit in hits {
            let identity = hit.itemId.isEmpty ? plainTitle(hit.title) : hit.itemId
            let key = [
                hit.sutraTitle,
                identity,
                hit.displayTime,
                stripTags(hit.content).trimmingCharacters(in: .whitespacesAndNewlines)
            ].joined(separator: "\u{0}")
            if seen.insert(key).inserted { unique.append(hit) }
        }
        return unique
    }

    static func plainTitle(_ raw: String) -> String {
        stripTags(raw).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 等价于去掉正则 `<[^>]+>`，但不编正则、不分配中间字符串；排序、去重、高亮每行都在用。
    static func stripTags(_ raw: String) -> String {
        guard raw.contains("<") else { return raw }
        var out = ""
        out.reserveCapacity(raw.utf8.count)
        var i = raw.startIndex
        while i < raw.endIndex {
            let next = raw.index(after: i)
            if raw[i] == "<", let close = raw[next...].firstIndex(of: ">"), close != next {
                i = raw.index(after: close)
                continue
            }
            out.append(raw[i])
            i = next
        }
        return out
    }

    /// 拉书架并算试听集 id。`keepOnFailure`：已经有可用书架时，刷新失败就别用空书架盖掉它（返回 `nil`）。
    static func fetchAlbums(library: LibraryClient, keepOnFailure: Bool) async -> Action? {
        let albums: [Album]
        do {
            albums = try await library.albums()
        } catch {
            return keepOnFailure ? nil : .albumsLoaded([], trialItemIDs: [])
        }
        return await gated(albums, library: library)
    }

    /// 未购但带试听的专辑要知道哪些是试听集：并行取章节，**先用缓存**（`ItemsCache` 7 天），缺的才走网络。
    static func gated(_ albums: [Album], library: LibraryClient) async -> Action {
        let teasers = albums.filter { $0.isPaid && !$0.isPurchased && $0.hasTrial }
        var trialIDs = Set<String>()
        await withTaskGroup(of: [String].self) { group in
            for album in teasers {
                group.addTask {
                    var items = library.cachedItems(album.id) ?? []
                    if items.isEmpty { items = (try? await library.items(album.id)) ?? [] }
                    return items.filter(\.isTrialItem).map(\.id)
                }
            }
            for await ids in group { trialIDs.formUnion(ids) }
        }
        return .albumsLoaded(albums, trialItemIDs: trialIDs)
    }
}

private enum SearchRequest: Hashable { case id }
private enum SearchDebounce: Hashable { case id }
private enum SearchLibraryWatch: Hashable { case id }
private enum AlbumHitsRequest: Hashable { case id }
private enum LessonOrderRequest: Hashable { case id }
private enum SearchCoverRequest: Hashable { case id }

enum SearchHistoryStore {
    private static let key = "htz.search.history"

    static func load() -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func add(_ query: String) {
        var items = load().filter { $0 != query }
        items.insert(query, at: 0)
        UserDefaults.standard.set(Array(items.prefix(10)), forKey: key)
    }

    static func remove(_ query: String) {
        UserDefaults.standard.set(load().filter { $0 != query }, forKey: key)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

// MARK: - Highlighting

enum SearchHighlight {
    struct Segment: Equatable {
        var text: String
        var highlighted: Bool
    }

    /// Elasticsearch uses `<span style="color:red">`; keep `<em>` / `<font color>` for older payloads.
    private static let markOpen = try! NSRegularExpression(
        pattern: #"<(span)\s+style\s*=\s*"\s*color\s*:\s*red\s*"\s*>|<(em)>|<(font)\s+color\s*=\s*['\"]?#?(?:ff0000|red)['\"]?\s*>"#,
        options: .caseInsensitive
    )

    /// Splits `raw` into plain / highlighted runs. Server marks win (same HTML Android feeds to
    /// `Html.fromHtml`). Without marks, the keyword itself is highlighted (album names matched
    /// locally). Other tags are stripped.
    static func segments(_ raw: String, keyword: String) -> [Segment] {
        // 行视图每次重绘都会取一遍；同一 (原文, 关键词) 只解析一次。
        let key = (keyword + "\u{0}" + raw) as NSString
        if let cached = cache.object(forKey: key) { return cached.segments }
        let parsed = parse(raw, keyword: keyword)
        cache.setObject(SegmentBox(parsed), forKey: key)
        return parsed
    }

    private final class SegmentBox {
        let segments: [Segment]
        init(_ segments: [Segment]) { self.segments = segments }
    }

    private static let cache: NSCache<NSString, SegmentBox> = {
        let cache = NSCache<NSString, SegmentBox>()
        cache.countLimit = 2000
        return cache
    }()

    private static func parse(_ raw: String, keyword: String) -> [Segment] {
        if let marked = segmentsFromServerMarks(raw) {
            return marked
        }

        var result: [Segment] = []
        func append(_ text: Substring, _ highlighted: Bool) {
            let clean = SearchFeature.stripTags(String(text))
            guard !clean.isEmpty else { return }
            result.append(Segment(text: clean, highlighted: highlighted))
        }

        var rest = raw[...]
        guard !keyword.isEmpty else {
            append(rest, false)
            return result
        }
        while let range = rest.range(of: keyword, options: .caseInsensitive) {
            append(rest[..<range.lowerBound], false)
            append(rest[range], true)
            rest = rest[range.upperBound...]
        }
        append(rest, false)
        return result
    }

    /// Lyric hits: Android shows whatever HTML the server returned; parse those marks here.
    private static func segmentsFromServerMarks(_ raw: String) -> [Segment]? {
        var result: [Segment] = []
        func append(_ text: Substring, _ highlighted: Bool) {
            let clean = SearchFeature.stripTags(String(text))
            guard !clean.isEmpty else { return }
            result.append(Segment(text: clean, highlighted: highlighted))
        }

        let ns = raw as NSString
        var cursor = 0
        var foundMark = false
        while cursor < ns.length {
            let search = NSRange(location: cursor, length: ns.length - cursor)
            guard let match = markOpen.firstMatch(in: raw, options: [], range: search) else { break }
            foundMark = true
            if match.range.location > cursor,
               let plain = Range(NSRange(location: cursor, length: match.range.location - cursor), in: raw) {
                append(raw[plain], false)
            }
            let closeTag: String
            if match.range(at: 1).location != NSNotFound {
                closeTag = "</span>"
            } else if match.range(at: 2).location != NSNotFound {
                closeTag = "</em>"
            } else {
                closeTag = "</font>"
            }
            let afterOpen = match.range.location + match.range.length
            let closeSearch = NSRange(location: afterOpen, length: ns.length - afterOpen)
            let closeRange = ns.range(of: closeTag, options: .caseInsensitive, range: closeSearch)
            if closeRange.location != NSNotFound,
               let highlighted = Range(NSRange(location: afterOpen, length: closeRange.location - afterOpen), in: raw) {
                append(raw[highlighted], true)
                cursor = closeRange.location + closeRange.length
            } else if let rest = Range(NSRange(location: afterOpen, length: ns.length - afterOpen), in: raw) {
                append(raw[rest], true)
                cursor = ns.length
            } else {
                cursor = ns.length
            }
        }
        guard foundMark else { return nil }
        if cursor < ns.length, let rest = Range(NSRange(location: cursor, length: ns.length - cursor), in: raw) {
            append(raw[rest], false)
        }
        return result
    }

    static func text(
        _ raw: String,
        keyword: String,
        size: CGFloat,
        color: Color,
        weight: Font.Weight = .regular
    ) -> some View {
        SearchHighlightLabel(raw: raw, keyword: keyword, size: size, color: color, weight: weight)
    }
}

/// 高亮片段字体跟应用内三档字号走（AttributedString 读不到 `.htzFont`）。
private struct SearchHighlightLabel: View {
    let raw: String
    let keyword: String
    let size: CGFloat
    let color: Color
    var weight: Font.Weight = .regular
    @Environment(\.htzFontScale) private var scale

    var body: some View {
        Text(attributed)
    }

    private var attributed: AttributedString {
        var attributed = AttributedString()
        for segment in SearchHighlight.segments(raw, keyword: keyword) {
            var piece = AttributedString(segment.text)
            piece.font = HTZFont.system(size, weight: weight, scale: scale)
            piece.foregroundColor = segment.highlighted ? Color(hex: 0xFF0000) : color
            attributed += piece
        }
        return attributed
    }
}

// MARK: - Views

public struct SearchView: View {
    @Perception.Bindable var store: StoreOf<SearchFeature>
    @State private var showFilter = false
    @FocusState private var fieldFocused: Bool

    public init(store: StoreOf<SearchFeature> = Store(initialState: SearchFeature.State()) { SearchFeature() }) {
        self.store = store
    }

    /// Entry from an album page: search is preselected to that album (Android `sutra_name`).
    public init(albumName: String) {
        store = Store(initialState: SearchFeature.State(initialAlbum: albumName)) { SearchFeature() }
    }

    public var body: some View {
        WithPerceptionTracking {
            VStack(spacing: 0) {
                // 搜索框做在页内（跟其他页同一套 htzPage），不用系统导航栏 `.searchable`，
                // 避免 push 时系统返回键和搜索框不同步滑动造成抖动。
                // 搜索框是独立子视图：每敲一个字只重绘它，不带动下面整个结果列表。
                SearchField(store: store, focused: $fieldFocused)
                if store.isSearching {
                    scopeBar
                    if store.showsAlbumFilter {
                        filterBar
                    }
                }
                List {
                    if store.isSearching {
                        results
                    } else {
                        recentRows
                    }
                }
                .listStyle(.plain)
                .scrollDismissesKeyboard(.immediately)
                .overlay {
                    if store.isLoading && store.visibleHits.isEmpty && store.visibleAlbums.isEmpty {
                        ProgressView()
                    }
                }
            }
            .htzPage("搜索")
            .htzToast($store.toast)
            .onAppear {
                store.send(.onAppear)
                // 已有结果时不要抢焦点，避免从播放器返回时键盘顶掉列表观感。
                if !store.isSearching { fieldFocused = true }
            }
            .onDisappear { store.send(.onDisappear) }
            .sheet(isPresented: $showFilter) {
                WithPerceptionTracking {
                    AlbumFilterSheet(
                        options: store.filterOptions,
                        selection: store.filterAlbum,
                        isLoading: store.albumHitsLoading
                    ) { album in
                        store.send(.selectFilter(album))
                    }
                }
            }
        }
    }

    // MARK: Scope + filter bars

    /// 搜索范围：全部 / 音频标题（对齐安卓）。
    private var scopeBar: some View {
        HStack(spacing: 4) {
            Text("搜索范围：")
                .htzFont(13)
                .foregroundColor(HTZColor.secondary)
            ForEach(SearchScope.allCases, id: \.self) { scope in
                let selected = store.searchScope == scope
                Button {
                    fieldFocused = false
                    store.send(.selectScope(scope))
                } label: {
                    Text(scope.label)
                        .htzFont(13, weight: selected ? .semibold : .regular)
                        .foregroundColor(selected ? HTZColor.statsAccent : HTZColor.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(HTZColor.card)
        .overlay(alignment: .bottom) { Rectangle().fill(HTZColor.divider).frame(height: 0.5) }
        .accessibilityIdentifier("search-scope")
    }

    private var filterBar: some View {
        Button {
            fieldFocused = false
            // 打开弹窗时才开始统计命中专辑。
            store.send(.filterOpened)
            showFilter = true
        } label: {
            HStack(spacing: 6) {
                Text("筛选专辑：")
                    .htzFont(13)
                    .foregroundColor(HTZColor.secondary)
                Text(store.filterAlbum.isEmpty ? "全部专辑" : store.filterAlbum)
                    .htzFont(13, weight: .medium)
                    .foregroundColor(HTZColor.title)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text("▼")
                    .htzFont(10)
                    .foregroundColor(HTZColor.hint)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(HTZColor.card)
            .overlay(alignment: .bottom) { Rectangle().fill(HTZColor.divider).frame(height: 0.5) }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("search-album-filter")
    }

    // MARK: History

    @ViewBuilder
    private var recentRows: some View {
        ForEach(store.recent, id: \.self) { item in
            HStack(spacing: 10) {
                Image(systemName: "clock")
                    .htzFont(15)
                    .foregroundColor(HTZColor.hint)
                    .frame(width: 18)
                Text(item)
                    .htzFont(15)
                    .foregroundColor(.black)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button("删除") { store.send(.deleteRecent(item)) }
                    .htzFont(13)
                    .foregroundColor(.blue)
                    .buttonStyle(.borderless)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .onTapGesture {
                fieldFocused = false
                store.send(.useRecent(item))
            }
        }
    }

    // MARK: Results

    private var results: some View {
        let keyword = store.keyword
        let covers = store.hitCovers
        // 只算一次：带专辑筛选时 `visibleHits` 要过滤 + 排序，不能每行 onAppear 都重算。
        let visible = store.visibleHits
        let lastID = visible.last?.id
        return Group {
            ForEach(store.visibleAlbums) { album in
                albumRow(album, keyword: keyword)
            }
            ForEach(visible) { hit in
                hitRow(
                    hit,
                    keyword: keyword,
                    cover: SearchFeature.coverURL(forAlbumNamed: hit.sutraTitle, covers: covers)
                )
                .onAppear {
                    if hit.id == lastID { store.send(.loadMore) }
                }
            }
            footer
        }
    }

    private func albumRow(_ album: Album, keyword: String) -> some View {
        ZStack {
            NavigationLink {
                AlbumDetailView(store: Store(initialState: AlbumDetailFeature.State(album: album)) {
                    AlbumDetailFeature()
                })
            } label: {
                EmptyView()
            }
            .opacity(0)

            HStack(spacing: 12) {
                HTZRemoteImage(album.imageUrl, radius: 4).frame(width: 50, height: 50)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("专辑")
                            .htzFont(10)
                            .foregroundColor(Color(hex: 0x3F51B5))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color(hex: 0xEDEFF7), in: RoundedRectangle(cornerRadius: 2))
                        SearchHighlight.text(album.name, keyword: keyword, size: 15, color: HTZColor.title)
                            .lineLimit(1)
                    }
                    if let description = album.description, !description.isEmpty {
                        Text(description)
                            .htzFont(12)
                            .foregroundColor(HTZColor.hint)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, 4)
    }

    private func hitRow(_ hit: SearchHit, keyword: String, cover: String?) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                fieldFocused = false
                store.send(.hitTapped(hit))
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    HTZRemoteImage(cover, radius: 4).frame(width: 50, height: 50)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(hit.sutraTitle)
                            .htzFont(11)
                            .foregroundColor(HTZColor.hint)
                            .lineLimit(1)
                        SearchHighlight.text(hit.title, keyword: keyword, size: 15, color: HTZColor.title)
                            .lineLimit(1)
                        if !hit.content.isEmpty || !hit.displayTime.isEmpty {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                if !hit.displayTime.isEmpty {
                                    Text(hit.displayTime)
                                        .htzFont(11).monospacedDigit()
                                        .foregroundColor(HTZColor.hint)
                                }
                                if !hit.content.isEmpty {
                                    SearchHighlight.text(hit.content, keyword: keyword, size: 12, color: HTZColor.secondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 对齐安卓：有条目 id 才能排除源行，才显示「找相似」。
            if !hit.itemId.isEmpty {
                Button {
                    store.send(.findSimilar(hit))
                } label: {
                    Text("找相似")
                        .htzFont(12)
                        .foregroundColor(HTZColor.statsAccent)
                        .padding(6)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if store.isLoadingMore {
            HStack(spacing: 8) {
                ProgressView()
                Text("正在加载...")
            }
            .htzFont(14)
            .foregroundColor(HTZColor.hint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .listRowSeparator(.hidden)
        } else if !store.hasMore, !store.isLoading, !(store.visibleHits.isEmpty && store.visibleAlbums.isEmpty) {
            Text("没有更多数据了")
                .htzFont(14)
                .foregroundColor(HTZColor.hint)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .listRowSeparator(.hidden)
        }
    }
}

/// 搜索框。单独成视图，`store.query` 的变化只刷新这里。
private struct SearchField: View {
    @Perception.Bindable var store: StoreOf<SearchFeature>
    var focused: FocusState<Bool>.Binding

    var body: some View {
        WithPerceptionTracking {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .htzFont(14, weight: .semibold)
                    .foregroundColor(HTZColor.secondary)
                TextField(store.searchPrompt, text: $store.query)
                    .htzFont(15)
                    .foregroundColor(HTZColor.navTitle)
                    .focused(focused)
                    .submitLabel(.search)
                    .onSubmit {
                        focused.wrappedValue = false
                        store.send(.submit)
                    }
                if !store.query.isEmpty {
                    Button {
                        store.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .htzFont(16)
                            .foregroundColor(HTZColor.hint)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(HTZColor.field, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(HTZColor.card)
            .overlay(alignment: .bottom) { Rectangle().fill(HTZColor.divider).frame(height: 0.5) }
        }
    }
}

/// Bottom sheet listing albums to scope the search to (Android `dialog_list_search`).
struct AlbumFilterSheet: View {
    let options: [String]
    let selection: String
    var isLoading = false
    let onSelect: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var rows: [String] {
        guard !query.isEmpty else { return options }
        return options.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("选择专辑")
                .htzFont(16, weight: .bold)
                .foregroundColor(HTZColor.navTitle)
                .padding(.horizontal, 20)
                .padding(.top, 24)
                .padding(.bottom, 12)

            TextField("搜索专辑名称…", text: $query)
                .htzFont(14)
                .foregroundColor(HTZColor.navTitle)
                .padding(12)
                .background(HTZColor.card, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(HTZColor.stroke, lineWidth: 1))
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

            ScrollView {
                LazyVStack(spacing: 0) {
                    row("全部专辑", isSelected: selection.isEmpty) { pick("") }
                    if options.isEmpty, !isLoading {
                        placeholder("没有其他专辑包含该内容")
                    }
                    if options.isEmpty, isLoading {
                        placeholder("正在统计命中专辑…")
                    }
                    ForEach(rows, id: \.self) { name in
                        row(name, isSelected: name == selection) { pick(name) }
                    }
                    if isLoading, !options.isEmpty {
                        placeholder("正在加载更多专辑…")
                    }
                }
            }

            Button {
                dismiss()
            } label: {
                Text("取消")
                    .htzFont(15)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(HTZColor.cta, in: RoundedRectangle(cornerRadius: 22))
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 24)
        }
        .background(HTZColor.card)
        .presentationDetents([.fraction(0.7)])
        .presentationDragIndicator(.visible)
    }

    private func pick(_ name: String) {
        onSelect(name)
        dismiss()
    }

    private func row(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(title)
                    .htzFont(15, weight: isSelected ? .semibold : .regular)
                    .foregroundColor(isSelected ? HTZColor.statsAccent : HTZColor.navTitle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isSelected {
                    Image(systemName: "checkmark")
                        .htzFont(14, weight: .semibold)
                        .foregroundColor(HTZColor.statsAccent)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? HTZColor.statsTrack : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .htzFont(15)
            .foregroundColor(HTZColor.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
    }
}
