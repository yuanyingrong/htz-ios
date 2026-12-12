import XCTest
import ComposableArchitecture
import NetworkKit
@testable import Home

@MainActor
final class SearchFeatureTests: XCTestCase {
    private func hit(_ album: String, _ title: String, id: String? = nil) -> SearchHit {
        SearchHit(id: id ?? "\(album)-\(title)", sutraTitle: album, title: title, time: "00:10", content: "内容", lrcType: "explanation")
    }

    // MARK: Highlight

    func testServerEmMarksAreHighlightedAndTagsStripped() {
        let segments = SearchHighlight.segments("前<em>金刚</em>后<b>x</b>", keyword: "其他")
        XCTAssertEqual(segments, [
            .init(text: "前", highlighted: false),
            .init(text: "金刚", highlighted: true),
            .init(text: "后x", highlighted: false),
        ])
    }

    func testServerSpanColorMarksAreHighlightedLikeAndroid() {
        // Elasticsearch pre_tags: <span style="color:red"> — phrase search marks each token.
        let raw = #"前<span style="color:red">金刚</span>经<span style="color:red">如何</span>后"#
        let segments = SearchHighlight.segments(raw, keyword: "金刚经如何念")
        XCTAssertEqual(segments, [
            .init(text: "前", highlighted: false),
            .init(text: "金刚", highlighted: true),
            .init(text: "经", highlighted: false),
            .init(text: "如何", highlighted: true),
            .init(text: "后", highlighted: false),
        ])
    }

    func testKeywordIsHighlightedWhenNoServerMarks() {
        let segments = SearchHighlight.segments("黄庭经与黄庭禅", keyword: "黄庭")
        XCTAssertEqual(segments.map(\.text), ["黄庭", "经与", "黄庭", "禅"])
        XCTAssertEqual(segments.map(\.highlighted), [true, false, true, false])
    }

    // MARK: Filter options / visibility

    func testFilterOptionsAreSortedByHitCountAndFilterHidesAlbums() {
        var state = SearchFeature.State()
        state.hits = [hit("B", "1"), hit("A", "1"), hit("A", "2")]
        XCTAssertEqual(state.filterOptions, ["A", "B"])
        XCTAssertEqual(state.visibleHits.count, 3)

        state.filterAlbum = "B"
        XCTAssertEqual(state.visibleHits.map(\.title), ["1"])
        XCTAssertTrue(state.visibleAlbums.isEmpty)
        XCTAssertEqual(state.requestSize, SearchFeature.filterPageSize)
    }

    func testFilterOptionsPreferBackgroundAlbumHitsOverLoadedPages() {
        var state = SearchFeature.State()
        state.keyword = "金刚"
        state.hits = [hit("A", "1")]
        state.albumHitsKeyword = "金刚"
        state.albumHitsTitleOnly = false
        state.albumHitNames = ["C", "A", "B"]
        XCTAssertEqual(state.filterOptions, ["C", "A", "B"])

        state.searchScope = .title
        XCTAssertEqual(state.filterOptions, ["A"], "范围变了，旧的专辑统计不能用")
    }

    func testTitleScopeHidesLocalAlbumMatchesAndKeepsNonExplanationHits() {
        var state = SearchFeature.State()
        state.searchScope = .title
        state.matchedAlbums = [Album(id: "a", name: "A", imageUrl: nil)]
        state.hits = [
            SearchHit(id: "1", sutraTitle: "A", title: "t", time: "00:01", content: "c", lrcType: "original"),
        ]
        XCTAssertTrue(state.visibleAlbums.isEmpty)
        XCTAssertEqual(state.visibleHits.count, 1)
        XCTAssertEqual(state.searchPrompt, "搜索音频标题")
        state.filterAlbum = "A"
        XCTAssertEqual(state.searchPrompt, "在「A」中搜索音频标题")
    }

    // MARK: Reducer

    func testTypingSearchesAfterDebounceAndShortQueryClears() async {
        let clock = TestClock()
        let calls = LockIsolated<[[Int]]>([])
        let albums = [
            Album(id: "a", name: "A", imageUrl: nil),
            Album(id: "b", name: "B", imageUrl: nil),
        ]
        var initial = SearchFeature.State()
        // Reader-mode search keeps hits empty until library-visible albums are ready.
        initial.albumsReady = true
        initial.allAlbums = albums
        let store = TestStore(initialState: initial) {
            SearchFeature()
        } withDependencies: {
            $0.continuousClock = clock
            $0.library.albums = { albums }
            $0.library.search = { _, offset, limit in
                calls.withValue { $0.append([offset, limit]) }
                return offset == 0 ? [SearchHit(id: "1", sutraTitle: "A", title: "t", time: "00:01", content: "c", lrcType: "explanation")] : []
            }
        }
        store.exhaustivity = .off

        await store.send(.binding(.set(\.query, "金刚")))
        await clock.advance(by: .milliseconds(400))
        await store.skipReceivedActions()
        XCTAssertEqual(store.state.keyword, "金刚")
        XCTAssertEqual(store.state.hits.count, 1)
        XCTAssertFalse(store.state.hasMore)
        XCTAssertEqual(calls.value.first, [0, 20])
        // Background album-hit scan should list A without needing to scroll the result list.
        XCTAssertEqual(store.state.albumHitNames, ["A"])
        XCTAssertFalse(store.state.albumHitsLoading)

        await store.send(.binding(.set(\.query, "金")))
        XCTAssertEqual(store.state.keyword, "")
        XCTAssertTrue(store.state.hits.isEmpty)
    }

    func testSelectingAlbumFilterRestartsSearchWithLargePageAndAutoFills() async {
        let calls = LockIsolated<[[Int]]>([])
        let albums = [
            Album(id: "a", name: "A", imageUrl: nil),
            Album(id: "b", name: "B", imageUrl: nil),
        ]
        var initial = SearchFeature.State()
        initial.keyword = "金刚"
        initial.query = "金刚"
        initial.hits = [hit("A", "1")]
        initial.albumsReady = true
        initial.allAlbums = albums
        // Already scanned for this keyword — selecting a filter must not restart album hits.
        initial.albumHitsKeyword = "金刚"
        initial.albumHitNames = ["A", "B"]
        initial.albumHitsLoading = false
        let store = TestStore(initialState: initial) {
            SearchFeature()
        } withDependencies: {
            $0.library.albums = { albums }
            $0.library.cachedItems = { _ in [] }
            $0.library.items = { _ in [] }
            $0.library.search = { _, offset, limit in
                calls.withValue { $0.append([offset, limit]) }
                // Only the second page contains the filtered album.
                switch offset {
                case 0: return [SearchHit(id: "x", sutraTitle: "A", title: "a", time: "00:01", content: "c", lrcType: "explanation")]
                case 100: return [SearchHit(id: "y", sutraTitle: "B", title: "b", time: "00:01", content: "c", lrcType: "explanation")]
                default: return []
                }
            }
        }
        store.exhaustivity = .off

        await store.send(.selectFilter("B"))
        await store.skipReceivedActions()

        XCTAssertEqual(store.state.filterAlbum, "B")
        XCTAssertEqual(calls.value.prefix(2).map { $0 }, [[0, 100], [100, 100]])
        XCTAssertEqual(store.state.visibleHits.map(\.title), ["b"])
        XCTAssertEqual(store.state.filterOptions, ["A", "B"])
    }

    func testAlbumHitsScanCollectsAlbumsBeyondFirstResultPage() async {
        let albums = [
            Album(id: "a", name: "A", imageUrl: nil),
            Album(id: "b", name: "B", imageUrl: nil),
            Album(id: "c", name: "C", imageUrl: nil),
        ]
        var initial = SearchFeature.State()
        initial.query = "金刚"
        initial.albumsReady = true
        initial.allAlbums = albums
        let store = TestStore(initialState: initial) {
            SearchFeature()
        } withDependencies: {
            $0.library.albums = { albums }
            $0.library.search = { [self] _, offset, limit in
                // List search uses pageSize 20; album-hit scan uses 100.
                if limit == SearchFeature.albumHitsPageSize {
                    switch offset {
                    case 0:
                        return (0..<100).map { self.hit("A", "a\($0)", id: "a\($0)") }
                    case 100:
                        return [self.hit("B", "b1", id: "b1"), self.hit("C", "c1", id: "c1")]
                    default:
                        return []
                    }
                }
                return [self.hit("A", "first", id: "first")]
            }
        }
        store.exhaustivity = .off

        await store.send(.submit)
        await store.skipReceivedActions()

        XCTAssertEqual(store.state.albumHitNames, ["A", "B", "C"])
        XCTAssertEqual(store.state.filterOptions, ["A", "B", "C"])
        XCTAssertFalse(store.state.albumHitsLoading)
    }

    func testShortSubmitShowsToastWithoutSearching() async {
        var initial = SearchFeature.State()
        initial.query = "金"
        let store = TestStore(initialState: initial) { SearchFeature() }
        await store.send(.submit) { $0.toast = "输入内容过短" }
    }

    func testCoverLookupToleratesBookTitleMarks() {
        let albums = [
            Album(id: "d", name: "张庆祥讲道德经", imageUrl: "https://example.com/ddj.jpg"),
            Album(id: "t", name: "张庆祥讲六祖坛经", imageUrl: "https://example.com/tz.jpg"),
        ]
        let indexed = SearchFeature.coverIndex(albums)
        XCTAssertEqual(
            SearchFeature.coverURL(forAlbumNamed: "张庆祥讲《道德经》", covers: indexed.covers),
            "https://example.com/ddj.jpg"
        )
        XCTAssertEqual(
            SearchFeature.coverURL(forAlbumNamed: "张庆祥讲六祖坛经", covers: indexed.covers),
            "https://example.com/tz.jpg"
        )
        XCTAssertEqual(indexed.ids[SearchFeature.normalizedAlbumName("张庆祥讲《道德经》")], "d")
    }

    func testAlbumFilterSortsHitsByLessonAscending() {
        let hits = [
            hit("开悟的距离", "第三集", id: "3"),
            hit("开悟的距离", "第一集", id: "1"),
            hit("开悟的距离", "第二集", id: "2"),
            hit("开悟的距离", "未知", id: "x"),
        ]
        let lessons = ["第一集": 1, "第二集": 2, "第三集": 3]
        XCTAssertEqual(
            SearchFeature.sortByLessonAscending(hits, lessons: lessons).map(\.id),
            ["1", "2", "3", "x"]
        )
        XCTAssertEqual(
            SearchFeature.sortByLessonAscending(hits, lessons: [:]).map(\.id),
            ["3", "1", "2", "x"],
            "没有本地集数时保持原序"
        )

        var state = SearchFeature.State()
        state.filterAlbum = "开悟的距离"
        state.hits = hits
        state.lessonOrderAlbum = "开悟的距离"
        state.lessonByTitle = lessons
        XCTAssertEqual(state.visibleHits.map(\.id), ["1", "2", "3", "x"])
    }

    func testAllowsHitKeepsAlbumsMissingFromLocalLibrary() {
        // 筛选弹窗里的专辑名来自搜索索引；本地书架还没有同名专辑时，安卓仍展示命中行。
        let remote = hit("开悟的距离", "论语", id: "remote-1")
        XCTAssertTrue(SearchFeature.allowsHit(remote, albums: [], trialItemIDs: []))

        let free = Album(id: "a", name: "开悟的距离", imageUrl: nil)
        XCTAssertTrue(SearchFeature.allowsHit(remote, albums: [free], trialItemIDs: []))

        let teaser = Album(id: "t", name: "开悟的距离", imageUrl: nil, isPaid: true, isPurchased: false, hasTrial: true)
        let trial = SearchHit(id: "t1", itemId: "t1", sutraTitle: "开悟的距离", title: "试听", time: "00:01", content: "c", lrcType: "explanation")
        let locked = SearchHit(id: "p1", itemId: "p1", sutraTitle: "开悟的距离", title: "正课", time: "00:01", content: "c", lrcType: "explanation")
        let unknown = SearchHit(id: "u1", itemId: "", sutraTitle: "开悟的距离", title: "未知", time: "00:01", content: "c", lrcType: "explanation")
        XCTAssertTrue(SearchFeature.allowsHit(trial, albums: [teaser], trialItemIDs: ["t1"]))
        XCTAssertFalse(SearchFeature.allowsHit(locked, albums: [teaser], trialItemIDs: ["t1"]))
        XCTAssertTrue(SearchFeature.allowsHit(unknown, albums: [teaser], trialItemIDs: ["t1"]))
    }

    func testFilterAlbumShowsHitsEvenWhenAlbumNotOnShelf() async {
        var initial = SearchFeature.State()
        initial.keyword = "论语"
        initial.query = "论语"
        initial.albumsReady = true
        initial.allAlbums = [] // 书架里暂时没有「开悟的距离」
        initial.albumHitsKeyword = "论语"
        initial.albumHitNames = ["开悟的距离"]
        let store = TestStore(initialState: initial) {
            SearchFeature()
        } withDependencies: {
            $0.library.albums = { [] }
            $0.library.cachedItems = { _ in [] }
            $0.library.items = { _ in [] }
            $0.library.search = { _, offset, _ in
                guard offset == 0 else { return [] }
                return [
                    SearchHit(
                        id: "k1",
                        itemId: "k1",
                        sutraTitle: "开悟的距离",
                        title: "论语",
                        time: "00:10",
                        content: "讲解",
                        lrcType: "explanation"
                    ),
                ]
            }
        }
        store.exhaustivity = .off

        await store.send(.selectFilter("开悟的距离"))
        await store.skipReceivedActions()

        XCTAssertEqual(store.state.filterAlbum, "开悟的距离")
        XCTAssertEqual(store.state.visibleHits.map(\.title), ["论语"])
    }

    func testSimilarScopeHidesAlbumFilterAndUsesSinglePage() {
        var state = SearchFeature.State()
        state.searchScope = .similar
        state.filterAlbum = "A"
        state.matchedAlbums = [Album(id: "a", name: "A", imageUrl: nil)]
        state.hits = [hit("A", "1"), hit("B", "2")]
        XCTAssertFalse(state.showsAlbumFilter)
        XCTAssertTrue(state.visibleAlbums.isEmpty)
        XCTAssertEqual(state.visibleHits.count, 2, "模糊匹配不做专辑过滤")
        XCTAssertEqual(state.searchPrompt, "描述意思，找相近的原文或讲解")
    }

    func testSelectingSimilarScopeCallsSearchSimilar() async {
        let similarCalls = LockIsolated(0)
        let albums = [Album(id: "a", name: "A", imageUrl: nil)]
        var initial = SearchFeature.State()
        initial.keyword = "安宁"
        initial.query = "安宁"
        initial.albumsReady = true
        initial.allAlbums = albums
        let store = TestStore(initialState: initial) {
            SearchFeature()
        } withDependencies: {
            $0.library.albums = { albums }
            $0.library.search = { _, _, _ in
                XCTFail("模糊匹配不应打关键词搜索")
                return []
            }
            $0.library.searchSimilar = { _, limit, exclude in
                similarCalls.withValue { $0 += 1 }
                XCTAssertEqual(limit, SearchFeature.pageSize)
                XCTAssertTrue(exclude.isEmpty)
                return [
                    SearchHit(
                        id: "item-1",
                        itemId: "item-1",
                        sutraTitle: "A",
                        title: "心安",
                        time: "00:01",
                        content: "相近的讲解",
                        lrcType: "original"
                    ),
                ]
            }
        }
        store.exhaustivity = .off

        await store.send(.selectScope(.similar))
        await store.skipReceivedActions()

        XCTAssertEqual(store.state.searchScope, .similar)
        XCTAssertEqual(similarCalls.value, 1)
        XCTAssertFalse(store.state.hasMore)
        XCTAssertEqual(store.state.hits.map(\.itemId), ["item-1"])
        XCTAssertFalse(store.state.showsAlbumFilter)
    }

    func testFindSimilarSwitchesScopeAndExcludesSourceItem() async {
        let exclude = LockIsolated<[String]>([])
        let albums = [Album(id: "a", name: "A", imageUrl: nil)]
        var initial = SearchFeature.State()
        initial.albumsReady = true
        initial.allAlbums = albums
        initial.keyword = "金刚"
        initial.query = "金刚"
        initial.searchScope = .all
        let source = SearchHit(
            id: "src",
            itemId: "src-item",
            sutraTitle: "A",
            title: "源",
            time: "00:01",
            content: "前<em>宽两秒</em>后",
            lrcType: "explanation"
        )
        let store = TestStore(initialState: initial) {
            SearchFeature()
        } withDependencies: {
            $0.library.albums = { albums }
            $0.library.searchSimilar = { key, _, ids in
                exclude.setValue(ids)
                XCTAssertEqual(key, "前宽两秒后")
                return []
            }
        }
        store.exhaustivity = .off

        await store.send(.findSimilar(source))
        await store.skipReceivedActions()

        XCTAssertEqual(store.state.searchScope, .similar)
        XCTAssertEqual(store.state.query, "前宽两秒后")
        XCTAssertEqual(exclude.value, ["src-item"])
        XCTAssertTrue(store.state.similarExcludeItemIds.isEmpty, "排除 id 只用一次")
    }

    func testSelectingTitleScopeRestartsWithSearchTitle() async {
        let titleCalls = LockIsolated(0)
        let allCalls = LockIsolated(0)
        let albums = [Album(id: "a", name: "A", imageUrl: nil)]
        var initial = SearchFeature.State()
        initial.keyword = "金刚"
        initial.query = "金刚"
        initial.hits = [hit("A", "1")]
        initial.albumsReady = true
        initial.allAlbums = albums
        initial.albumHitsKeyword = "金刚"
        initial.albumHitsTitleOnly = false
        initial.albumHitNames = ["A"]
        let store = TestStore(initialState: initial) {
            SearchFeature()
        } withDependencies: {
            $0.library.albums = { albums }
            $0.library.search = { _, _, _ in
                allCalls.withValue { $0 += 1 }
                return [SearchHit(id: "1", sutraTitle: "A", title: "t", time: "00:01", content: "c", lrcType: "explanation")]
            }
            $0.library.searchTitle = { _, _, _ in
                titleCalls.withValue { $0 += 1 }
                return [
                    SearchHit(id: "2", sutraTitle: "A", title: "<em>金刚</em>一", time: "00:01", content: "c", lrcType: "original"),
                    SearchHit(id: "3", sutraTitle: "A", title: "金刚一", time: "00:02", content: "c2", lrcType: "explanation"),
                ]
            }
        }
        store.exhaustivity = .off

        await store.send(.selectScope(.title))
        await store.skipReceivedActions()

        XCTAssertEqual(store.state.searchScope, .title)
        XCTAssertEqual(allCalls.value, 0)
        XCTAssertGreaterThan(titleCalls.value, 0)
        XCTAssertEqual(store.state.hits.count, 1, "同一专辑同一标题去重后只留一条")
        XCTAssertEqual(SearchFeature.plainTitle(store.state.hits[0].title), "金刚一")
        XCTAssertTrue(store.state.matchedAlbums.isEmpty)
        XCTAssertEqual(store.state.albumHitsTitleOnly, true)
    }
}
