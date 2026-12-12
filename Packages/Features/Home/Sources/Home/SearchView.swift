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
        public var allAlbums: [Album] = []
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
        /// 选定专辑后按本地集数升序；本地还没有集数时保持服务端相关度顺序。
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
                    guard trimmed != state.keyword else { return .none }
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
                            await send(await Self.fetchAlbums(library: library))
                        }
                        : .none,
                    .run { send in
                        for await _ in NotificationCenter.default.notifications(named: .htzLibraryShouldRefresh) {
                            await send(await Self.fetchAlbums(library: library))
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
                let firstLoad = !state.albumsReady
                state.albumsReady = true
                let visible = albums.libraryVisible
                state.allAlbums = visible
                state.teaserItemIDs = trialItemIDs
                let indexed = Self.coverIndex(albums)
                state.hitCovers.merge(indexed.covers) { _, new in new }
                state.coverAlbumIDs.merge(indexed.ids) { _, new in new }
                state.hits = state.hits.filter { Self.allowsHit($0, albums: visible, trialItemIDs: trialItemIDs) }
                if state.isSearching {
                    state.matchedAlbums = Self.match(visible, keyword: state.keyword)
                    // Search may have finished before albums; re-run so hits are not stuck empty.
                    if firstLoad {
                        return startSearch(&state, keyword: state.keyword)
                    }
                }
                var effects: [Effect<Action>] = []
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
                state.isLoading = false
                state.isLoadingMore = false
                // `offset` is a document offset: it advances by the requested size, not by the returned count.
                state.offset += state.requestSize
                // The server drops hits with empty highlights, so only an empty raw page means the end.
                state.hasMore = rawCount > 0
                // 「全部」只留讲解；「音频标题」服务端已按标题去重，原文/讲解都保留。
                let scoped = titleOnly
                    ? hits
                    : hits.filter { $0.lrcType.isEmpty || $0.lrcType == "explanation" }
                let kept = scoped.filter {
                    state.albumsReady
                        && Self.allowsHit($0, albums: state.allAlbums, trialItemIDs: state.teaserItemIDs)
                }
                let merged = reset ? kept : state.hits + kept
                state.hits = titleOnly ? Self.dedupeByAlbumAndTitle(merged) : merged

                // Library list not ready yet — albumsLoaded will restart the search.
                guard state.albumsReady else { return .none }

                // Filtering may leave less than a screenful; keep paging (bounded) like Android.
                if state.hasMore, state.visibleHits.count < Self.pageSize, state.autoFillPages < Self.maxAutoFillPages {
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
                if state.visibleHits.isEmpty {
                    state.hasMore = false
                    if state.visibleAlbums.isEmpty { state.toast = "未查询到数据" }
                }
                return prefetchMissingCovers(state)

            case let .similarLoaded(keyword, hits):
                guard keyword == state.keyword, state.searchScope.similar else { return .none }
                state.isLoading = false
                state.isLoadingMore = false
                state.hasMore = false
                // 库列表还没好时先空着，albumsLoaded 会重搜。
                state.hits = state.albumsReady
                    ? hits.filter { Self.allowsHit($0, albums: state.allAlbums, trialItemIDs: state.teaserItemIDs) }
                    : []
                if state.albumsReady, state.hits.isEmpty {
                    state.toast = "未查询到数据"
                }
                return prefetchMissingCovers(state)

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
                state.isLoading = false
                state.isLoadingMore = false
                state.hasMore = false
                state.albumHitsLoading = false
                state.toast = message
                return .none

            case let .hitTapped(hit):
                guard let album = state.allAlbums.first(where: { $0.name == hit.sutraTitle }) else {
                    state.toast = "未找到对应专辑"
                    return .none
                }
                let teaserOnly = album.isPaid && !album.isPurchased
                let plainTitle = Self.plainTitle(hit.title)
                return .run { send in
                    let loaded = AlbumDetailFeature.sortedAscending((try? await library.items(album.id)) ?? [])
                    let items = AlbumDetailFeature.accessibleItems(loaded, needsPurchase: teaserOnly)
                    guard let index = items.firstIndex(where: {
                        $0.id == hit.itemId
                            || $0.title == hit.title
                            || $0.title == plainTitle
                            || $0.id == hit.id
                    }) else {
                        await send(.toast("未找到对应章节"))
                        return
                    }
                    let tracks = items.map { QueueTrack(item: $0, sutraId: album.id, albumName: album.name, cover: album.imageUrl) }
                    await playback.play(tracks, index, true, hit.startSeconds)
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
        state.offset = 0
        state.autoFillPages = 0
        state.isLoading = true
        state.isLoadingMore = false
        // 模糊匹配单页、无下一页；也不插本地专辑名匹配。
        state.hasMore = !scope.similar
        state.matchedAlbums = scope == .all ? Self.match(state.allAlbums, keyword: keyword) : []

        if scope.similar {
            state.albumHitNames = []
            state.albumHitsLoading = false
            let exclude = state.similarExcludeItemIds
            state.similarExcludeItemIds = []
            return .merge(
                .cancel(id: AlbumHitsRequest.id),
                fetchSimilar(keyword: keyword, excludeItemIds: exclude)
            )
        }

        let titleOnly = scope.titleOnly
        // 关键词或搜索范围变了才重扫命中专辑。
        let startAlbumHits = state.albumHitsKeyword != keyword || state.albumHitsTitleOnly != titleOnly
        if startAlbumHits {
            state.albumHitNames = []
            state.albumHitsKeyword = keyword
            state.albumHitsTitleOnly = titleOnly
            state.albumHitsLoading = true
        }

        let list = fetch(keyword: keyword, offset: 0, limit: state.requestSize, reset: true, titleOnly: titleOnly)
        var effects: [Effect<Action>] = [list]
        if startAlbumHits {
            effects.append(fetchAlbumHits(keyword: keyword, titleOnly: titleOnly))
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
        albums.filter { $0.name.localizedCaseInsensitiveContains(keyword) }
    }

    /// 搜索列表可见性：对齐安卓（结果页不过本地书架门禁，点播时再拦）。
    /// - 本地还没有这张专辑：仍展示（筛选弹窗里的专辑名来自搜索索引，不要求先在书架里）。
    /// - 免费 / 已购：全展示。
    /// - 未购有试听：只留能对上试听集 id 的行；搜索没带条目 id 时先展示，点播再拦。
    static func allowsHit(_ hit: SearchHit, albums: [Album], trialItemIDs: Set<String>) -> Bool {
        guard let album = albums.first(where: { $0.name == hit.sutraTitle }) else { return true }
        if album.showsAllEpisodes { return true }
        if hit.itemId.isEmpty { return true }
        return trialItemIDs.contains(hit.itemId)
    }

    /// 选定专辑后按集数升序；同一集内保持原相对顺序；对不上集数的排后面。
    static func sortByLessonAscending(_ hits: [SearchHit], lessons: [String: Int]) -> [SearchHit] {
        guard hits.count > 1, !lessons.isEmpty else { return hits }
        return hits.enumerated()
            .sorted { lhs, rhs in
                let left = lessons[plainTitle(lhs.element.title)] ?? Int.max
                let right = lessons[plainTitle(rhs.element.title)] ?? Int.max
                if left == right { return lhs.offset < rhs.offset }
                return left < right
            }
            .map(\.element)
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

    static func plainTitle(_ raw: String) -> String {
        raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func fetchAlbums(library: LibraryClient) async -> Action {
        let albums = (try? await library.albums()) ?? []
        let gate = await LibraryVisibility.gate(albums: albums) { id in
            (try? await library.items(id)) ?? library.cachedItems(id) ?? []
        }
        return .albumsLoaded(albums, trialItemIDs: gate.trialItemIDs)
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
        if let marked = segmentsFromServerMarks(raw) {
            return marked
        }

        var result: [Segment] = []
        func append(_ text: Substring, _ highlighted: Bool) {
            let clean = String(text).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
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
            let clean = String(text).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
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

    static func text(_ raw: String, keyword: String, size: CGFloat, color: Color, weight: Font.Weight = .regular) -> Text {
        var attributed = AttributedString()
        for segment in segments(raw, keyword: keyword) {
            var piece = AttributedString(segment.text)
            piece.font = .system(size: size, weight: weight)
            piece.foregroundColor = segment.highlighted ? Color(hex: 0xFF0000) : color
            attributed += piece
        }
        return Text(attributed)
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
                searchField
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
                .scrollDismissesKeyboard(.interactively)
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
                fieldFocused = true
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

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(HTZColor.secondary)
            TextField(store.searchPrompt, text: $store.query)
                .font(.system(size: 15))
                .foregroundColor(HTZColor.navTitle)
                .focused($fieldFocused)
                .submitLabel(.search)
                .onSubmit { store.send(.submit) }
            if !store.query.isEmpty {
                Button {
                    store.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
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

    // MARK: Scope + filter bars

    /// 搜索范围：全部 / 音频标题（对齐安卓）。
    private var scopeBar: some View {
        HStack(spacing: 4) {
            Text("搜索范围：")
                .font(.system(size: 13))
                .foregroundColor(HTZColor.secondary)
            ForEach(SearchScope.allCases, id: \.self) { scope in
                let selected = store.searchScope == scope
                Button {
                    store.send(.selectScope(scope))
                } label: {
                    Text(scope.label)
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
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
            showFilter = true
        } label: {
            HStack(spacing: 6) {
                Text("筛选专辑：")
                    .font(.system(size: 13))
                    .foregroundColor(HTZColor.secondary)
                Text(store.filterAlbum.isEmpty ? "全部专辑" : store.filterAlbum)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(HTZColor.title)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text("▼")
                    .font(.system(size: 10))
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
                    .font(.system(size: 15))
                    .foregroundColor(HTZColor.hint)
                    .frame(width: 18)
                Text(item)
                    .font(.system(size: 15))
                    .foregroundColor(.black)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button("删除") { store.send(.deleteRecent(item)) }
                    .font(.system(size: 13))
                    .foregroundColor(.blue)
                    .buttonStyle(.borderless)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .onTapGesture { store.send(.useRecent(item)) }
        }
    }

    // MARK: Results

    private var results: some View {
        let keyword = store.keyword
        let covers = store.hitCovers
        return Group {
            ForEach(store.visibleAlbums) { album in
                albumRow(album, keyword: keyword)
            }
            ForEach(store.visibleHits) { hit in
                hitRow(
                    hit,
                    keyword: keyword,
                    cover: SearchFeature.coverURL(forAlbumNamed: hit.sutraTitle, covers: covers)
                )
                .onAppear {
                    if hit.id == store.visibleHits.last?.id { store.send(.loadMore) }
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
                            .font(.system(size: 10))
                            .foregroundColor(Color(hex: 0x3F51B5))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color(hex: 0xEDEFF7), in: RoundedRectangle(cornerRadius: 2))
                        SearchHighlight.text(album.name, keyword: keyword, size: 15, color: HTZColor.title)
                            .lineLimit(1)
                    }
                    if let description = album.description, !description.isEmpty {
                        Text(description)
                            .font(.system(size: 12))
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
                store.send(.hitTapped(hit))
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    HTZRemoteImage(cover, radius: 4).frame(width: 50, height: 50)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(hit.sutraTitle)
                            .font(.system(size: 11))
                            .foregroundColor(HTZColor.hint)
                            .lineLimit(1)
                        SearchHighlight.text(hit.title, keyword: keyword, size: 15, color: HTZColor.title)
                            .lineLimit(1)
                        if !hit.content.isEmpty {
                            SearchHighlight.text(hit.content, keyword: keyword, size: 12, color: HTZColor.secondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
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
                        .font(.system(size: 12))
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
            .font(.system(size: 14))
            .foregroundColor(HTZColor.hint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .listRowSeparator(.hidden)
        } else if !store.hasMore, !store.isLoading, !(store.visibleHits.isEmpty && store.visibleAlbums.isEmpty) {
            Text("没有更多数据了")
                .font(.system(size: 14))
                .foregroundColor(HTZColor.hint)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .listRowSeparator(.hidden)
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
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(HTZColor.navTitle)
                .padding(.horizontal, 20)
                .padding(.top, 24)
                .padding(.bottom, 12)

            TextField("搜索专辑名称…", text: $query)
                .font(.system(size: 14))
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
                    .font(.system(size: 15))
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
                    .font(.system(size: 15, weight: isSelected ? .semibold : .regular))
                    .foregroundColor(isSelected ? HTZColor.statsAccent : HTZColor.navTitle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .semibold))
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
            .font(.system(size: 15))
            .foregroundColor(HTZColor.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
    }
}
