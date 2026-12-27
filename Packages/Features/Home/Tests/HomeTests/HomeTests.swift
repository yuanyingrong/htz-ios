import XCTest
import ComposableArchitecture
import NetworkKit
import PlayerFeature
@testable import DesignSystem
@testable import Home

final class HomeTests: XCTestCase {
    func testRecentListenOnlyHighlightsThePlayingAlbum() {
        var player = PlayerFeature.State()
        let audio = URL(string: "https://example.com/audio.mp3")!
        player.isPlaying = true
        XCTAssertNil(player.playingAlbumID)
        player.currentItem = .init(id: "1", url: audio, title: "第一集", artist: nil, imageUrl: nil, sutraId: "a")
        player.isResolving = true
        XCTAssertNil(player.playingAlbumID)
        player.isResolving = false
        player.isBuffering = true
        XCTAssertNil(player.playingAlbumID)
        player.isBuffering = false
        XCTAssertEqual(player.playingAlbumID, "a")
        player.currentItem = .init(id: "2", url: audio, title: "第二集", artist: nil, imageUrl: nil, sutraId: "a")
        XCTAssertEqual(player.playingAlbumID, "a")
        player.isPlaying = false
        XCTAssertNil(player.playingAlbumID)
        player.isPlaying = true
        player.currentItem = .init(id: "3", url: audio, title: "第三集", artist: nil, imageUrl: nil, sutraId: "b")
        XCTAssertEqual(player.playingAlbumID, "b")
        player.didFinish = true
        XCTAssertNil(player.playingAlbumID)
        player.didFinish = false
        player.error = "播放失败"
        XCTAssertNil(player.playingAlbumID)
    }

    func testPackageLoads() {
        XCTAssertNotNil(HomeFeature.State())
    }

    func testChaptersDefaultToAscendingLessonOrder() {
        let items = [
            SutraItem(id: "c", title: "003.第三", lesson: 3),
            SutraItem(id: "a", title: "001.第一", lesson: 1),
            SutraItem(id: "b", title: "002.第二", lesson: 2)
        ]
        XCTAssertEqual(AlbumDetailFeature.sortedAscending(items).map(\.id), ["a", "b", "c"])
    }

    private func homeRecord(_ id: String, album: String, name: String, position: Int = 60) -> ListenHistoryItem {
        ListenHistoryItem(id: "h-" + id, sutraItemId: id, sutraId: album, title: id, sutraName: name, cover: "", lastPosition: position)
    }

    func testHomeUsesThreeDistinctAlbumsWithoutChangingFullHistory() {
        let items = [
            homeRecord("最新", album: "a", name: "同名"),
            homeRecord("上一集", album: "a", name: "同名"),
            homeRecord("缺编号", album: "", name: "同名"),
            homeRecord("第二张", album: "b", name: "同名"),
            homeRecord("第三张", album: "c", name: "丙"),
            homeRecord("第四张", album: "d", name: "丁")
        ]
        XCTAssertEqual(HomeFeature.recentAlbums(items, gate: nil).map(\.title), ["最新", "第二张", "第三张"])
        XCTAssertEqual(items.aggregatedByLesson.count, 6)
    }

    func testHomeChoosesLatestPlayableLessonBeforeGrouping() {
        let trial = Album(id: "a", name: "甲", imageUrl: nil, isPaid: true, isPurchased: false, hasTrial: true)
        let gate = LibraryEpisodeGate(albums: [trial], trialItemIDs: ["试听"])
        let items = [homeRecord("未购", album: "a", name: "甲"), homeRecord("试听", album: "a", name: "甲")]
        XCTAssertEqual(HomeFeature.recentAlbums(items, gate: gate), [items[1]])
    }

    func testHomeHistoryShowsEpisodeAndProgressWithTimeFallback() {
        let item = homeRecord("第十二集", album: "a", name: "黄庭禅入门", position: 120_000)
        let label = HomeHistoryLabel(item, duration: 480)
        XCTAssertEqual(label.title, "黄庭禅入门")
        XCTAssertEqual(label.episode, "听到：第十二集")
        XCTAssertEqual(label.progress, "已播 25%")
        XCTAssertEqual(HomeHistoryLabel(item, duration: nil).progress, "已播 02:00")
        XCTAssertEqual(HomeHistoryLabel(item, duration: 13_000).progress, "已播 02:00")
        XCTAssertEqual(HomeHistoryLabel(item, duration: 120).episode, "已听完：第十二集")
        let done = homeRecord("独集", album: "b", name: "独集", position: -1)
        XCTAssertEqual(HomeHistoryLabel(done, duration: nil).episode, "已听完")
        XCTAssertEqual(HomeHistoryLabel(done, duration: nil).progress, "")
    }

    @MainActor
    func testHomeRefreshUsesCachedDurationAndResumesSelectedEpisode() async {
        let item = homeRecord("b", album: "s", name: "专辑", position: 45)
        let older = homeRecord("a", album: "s", name: "专辑")
        let episodes = [SutraItem(id: "a", lesson: 1), SutraItem(id: "b", lesson: 2, duration: 180_000)]
        let played = LockIsolated<(String, Double)?>(nil)
        let store = TestStore(initialState: HomeFeature.State()) {
            HomeFeature()
        } withDependencies: {
            $0.library.albums = { [Album(id: "s", name: "专辑", imageUrl: nil)] }
            $0.library.histories = { [item, older] }
            $0.library.coverURL = { _ in nil }
            $0.library.cachedItems = { _ in episodes }
            $0.library.items = { _ in episodes }
            $0.playback.play = { tracks, index, _, position in
                played.setValue((tracks[index].id, position))
            }
        }
        await store.send(.historyChanged)
        await store.receive(\.historiesLoaded) {
            $0.recentHistories = [item]
            $0.historyDurations = ["b": 180]
        }
        await store.send(.playHistory(item))
        await store.finish()
        XCTAssertEqual(played.value?.0, "b")
        XCTAssertEqual(played.value?.1, 45)
    }

    func testHomeStudyPeriodsAcrossWeekAndMonthBoundaries() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let stats = HomeStats.study(
            durations: ["2026-11-30": 3_600_000, "2026-12-01": 1_200_000,
                        "2026-12-14": 600_000, "2026-12-15": 1_800_000],
            completed: 18, now: date("2026-12-15", calendar: calendar), calendar: calendar
        )
        XCTAssertEqual(stats.todayText, "30分钟")
        XCTAssertEqual(stats.weekText, "40分钟")
        XCTAssertEqual(stats.monthText, "1.0小时")
        XCTAssertEqual(stats.totalMilliseconds, 7_200_000)
        XCTAssertEqual(stats.bars.map { $0.milliseconds }, [0, 0, 0, 0, 0, 600_000, 1_800_000])
    }

    func testStudyDurationBuckets() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = date("2026-10-16", calendar: calendar)
        let stats = HomeStats.study(
            durations: [
                "2026-10-16": 10 * 60 * 1000,
                "2026-10-13": 2 * 60 * 1000
            ],
            completed: 1,
            now: now,
            calendar: calendar
        )
        XCTAssertEqual(stats.totalParts.0, "12")
        XCTAssertEqual(stats.totalParts.1, "分钟")
        XCTAssertEqual(stats.todayText, "10分钟")
        XCTAssertEqual(stats.weekText, "12分钟")
        XCTAssertEqual(stats.monthText, "12分钟")
        XCTAssertEqual(stats.monthParts.0, "12")
        XCTAssertEqual(stats.monthParts.1, "分钟")
        XCTAssertEqual(stats.completedLessons, 1)
        XCTAssertEqual(stats.bars.last?.milliseconds, 10 * 60 * 1000)

        let longMonth = HomeStats.study(
            durations: ["2026-10-16": 90 * 60 * 1000],
            completed: 0,
            now: now,
            calendar: calendar
        )
        XCTAssertEqual(longMonth.monthText, "1.5小时")
        XCTAssertEqual(longMonth.monthParts.0, "1.5")
        XCTAssertEqual(longMonth.monthParts.1, "小时")
    }

    @MainActor
    func testAlbumDetailStatePaintsCachedItemsWithoutWaiting() {
        let sutraId = "cache-\(UUID().uuidString)"
        ItemsCache.shared.set(
            [SutraItem(id: "1", title: "一", lesson: 1), SutraItem(id: "2", title: "二", lesson: 2)],
            for: sutraId
        )
        let state = AlbumDetailFeature.State(album: Album(id: sutraId, name: "缓存专辑", imageUrl: nil))
        XCTAssertEqual(state.items.map(\.id), ["1", "2"])
        XCTAssertFalse(state.isLoading)
    }

    @MainActor
    func testTeaserAlbumKeepsOnlyTrialEpisodesAndPlaysThem() async {
        let played = LockIsolated<[String]>([])
        var state = AlbumDetailFeature.State(
            album: Album(id: "s", name: "专辑", imageUrl: nil, isPaid: true, isPurchased: false, hasTrial: true)
        )
        state.purchase = AlbumPurchase(isPaid: true, isPurchased: false, paidUrl: nil)
        let store = TestStore(initialState: state) {
            AlbumDetailFeature()
        } withDependencies: {
            $0.library.histories = { [] }
            $0.playback.play = { tracks, index, _, _ in played.withValue { $0.append(tracks[index].id) } }
        }
        store.exhaustivity = .off
        let all = [
            SutraItem(id: "trial", lesson: 1, isTrial: 1),
            SutraItem(id: "paid", lesson: 2)
        ]
        await store.send(.itemsLoaded(all)) {
            $0.isLoading = false
            $0.items = [SutraItem(id: "trial", lesson: 1, isTrial: 1)]
        }
        await store.send(.trackTapped(store.state.items[0]))
        XCTAssertEqual(played.value, ["trial"])
        XCTAssertEqual(AlbumDetailFeature.accessibleItems(all, needsPurchase: true).map(\.id), ["trial"])
    }

    @MainActor
    func testTappingEpisodeResumesFromSavedPosition() async {
        let started = LockIsolated<[(String, Double)]>([])
        var state = AlbumDetailFeature.State(album: Album(id: "s", name: "专辑", imageUrl: nil))
        let items = [
            SutraItem(id: "mid", lesson: 1, duration: 600_000),
            SutraItem(id: "almost", lesson: 2, duration: 600_000),
            SutraItem(id: "fresh", lesson: 3, duration: 600_000)
        ]
        state.items = items
        state.progress = ["mid": 120, "almost": 595]
        let store = TestStore(initialState: state) {
            AlbumDetailFeature()
        } withDependencies: {
            $0.playback.play = { tracks, index, _, position in
                started.withValue { $0.append((tracks[index].id, position)) }
            }
        }
        await store.send(.trackTapped(items[0]))
        await store.send(.trackTapped(items[1]))
        await store.send(.trackTapped(items[2]))
        XCTAssertEqual(started.value.map(\.0), ["mid", "almost", "fresh"])
        XCTAssertEqual(started.value.map(\.1), [120, 0, 0])
    }

    @MainActor
    func testFavoriteTapUsesLatestLocalPositionWithoutWaitingForHistoryRequest() async {
        let first = FavoriteItem(id: "a", serverId: "1", sutraItemId: "a", sutraId: "s", title: "甲", sutraName: "专辑", cover: "")
        let second = FavoriteItem(id: "b", serverId: "2", sutraItemId: "b", sutraId: "s", title: "乙", sutraName: "专辑", cover: "")
        var state = FavoritesFeature.State()
        state.items = [first, second]
        let cached = [homeRecord("b", album: "s", name: "专辑", position: 120_000),
                      homeRecord("b", album: "s", name: "专辑", position: 30_000)]
        let requests = LockIsolated(0)
        let started = LockIsolated<[Double]>([])
        let store = TestStore(initialState: state) {
            FavoritesFeature()
        } withDependencies: {
            $0.library.cachedHistories = { cached }
            $0.library.histories = {
                requests.withValue { $0 += 1 }
                try await Task.sleep(for: .milliseconds(800))
                return []
            }
            $0.playback.play = { tracks, index, present, position in
                XCTAssertEqual(tracks.map(\.id), ["a", "b"])
                XCTAssertEqual(index, 1)
                XCTAssertTrue(present)
                started.withValue { $0.append(position) }
            }
        }
        await store.send(.play(second))
        await store.finish()
        XCTAssertEqual(requests.value, 0)
        XCTAssertEqual(started.value, [120])
    }

    @MainActor
    func testFavoriteAndDownloadPlayContinueFromHistory() async {
        let started = LockIsolated<[(String, Double)]>([])
        let history = ListenHistoryItem(id: "h", sutraItemId: "a", sutraId: "s", title: "甲", sutraName: "专辑", cover: "", lastPosition: 120_000)

        var favorites = FavoritesFeature.State()
        let favorite = FavoriteItem(id: "f", serverId: "x", sutraItemId: "a", sutraId: "s", title: "甲", sutraName: "专辑", cover: "")
        favorites.items = [favorite]
        let cache = LockIsolated<[ListenHistoryItem]>([])
        let favoritesStore = TestStore(initialState: favorites) {
            FavoritesFeature()
        } withDependencies: {
            $0.library.cachedAlbums = { [] }
            $0.library.favorites = { throw URLError(.notConnectedToInternet) }
            $0.library.cachedCoverURL = { _ in nil }
            $0.library.coverURL = { _ in nil }
            $0.library.cachedHistories = { cache.value }
            $0.library.histories = {
                cache.setValue([history])
                return [history]
            }
            $0.playback.play = { tracks, index, _, position in
                started.withValue { $0.append((tracks[index].id, position)) }
            }
        }
        favoritesStore.exhaustivity = .off
        await favoritesStore.send(.onAppear)
        await favoritesStore.finish()
        XCTAssertEqual(cache.value, [history])
        await favoritesStore.send(.play(favorite))
        await favoritesStore.finish()

        var downloads = DownloadsFeature.State()
        let record = DownloadRecord(id: "a", title: "甲", sutraId: "s", albumName: "专辑", state: .finished)
        downloads.records = [record]
        downloads.visibleAlbumIDs = ["s"]
        let downloadsStore = TestStore(initialState: downloads) {
            DownloadsFeature()
        } withDependencies: {
            $0.library.histories = { [history] }
            $0.playback.play = { tracks, index, _, position in
                started.withValue { $0.append((tracks[index].id, position)) }
            }
        }
        await downloadsStore.send(.play(record))
        await downloadsStore.finish()

        XCTAssertEqual(started.value.map(\.0), ["a", "a"])
        XCTAssertEqual(started.value.map(\.1), [120, 120])
    }

    @MainActor
    func testPurchaseRefreshUpdatesFlagsWithoutBuyToast() async {
        var state = AlbumDetailFeature.State(album: Album(id: "s", name: "专辑", imageUrl: nil))
        state.purchase = AlbumPurchase(isPaid: true, isPurchased: false, paidUrl: nil)
        state.items = [SutraItem(id: "trial", lesson: 1, isTrial: 1)]
        let full = [
            SutraItem(id: "trial", lesson: 1, isTrial: 1),
            SutraItem(id: "paid", lesson: 2)
        ]
        let store = TestStore(initialState: state) {
            AlbumDetailFeature()
        } withDependencies: {
            $0.library.cachedItems = { _ in full }
            $0.library.histories = { [] }
        }
        store.exhaustivity = .off
        await store.send(.purchaseLoaded(AlbumPurchase(isPaid: true, isPurchased: true, paidUrl: nil))) {
            $0.purchase = AlbumPurchase(isPaid: true, isPurchased: true, paidUrl: nil)
            $0.items = full
        }
    }

    @MainActor
    func testAlbumsLoadedKeepsTeasersHidesUnpurchasedWithoutTrial() async {
        let store = TestStore(initialState: HomeFeature.State()) {
            HomeFeature()
        } withDependencies: {
            $0.library.prefetchItems = { _ in }
        }
        store.exhaustivity = .off
        let free = Album(id: "f", name: "免费", imageUrl: nil, isPaid: false)
        let owned = Album(id: "o", name: "已购", imageUrl: nil, isPaid: true, isPurchased: true)
        let locked = Album(id: "l", name: "未购无试听", imageUrl: nil, isPaid: true, isPurchased: false, hasTrial: false)
        let teaser = Album(id: "t", name: "未购有试听", imageUrl: nil, isPaid: true, isPurchased: false, hasTrial: true)
        await store.send(.albumsLoaded([free, owned, locked, teaser])) {
            $0.isLoading = false
            $0.libraryReady = true
            $0.albums = [free, owned, teaser]
        }
    }

    @MainActor
    func testRecommendationsWaitForLibraryThenHideUnpurchasedWithoutTrial() async {
        let free = Album(id: "f", name: "免费", imageUrl: nil, isPaid: false)
        let locked = Album(id: "l", name: "未购", imageUrl: nil, isPaid: true, isPurchased: false, hasTrial: false)
        let teaser = Album(id: "t", name: "试听", imageUrl: nil, isPaid: true, isPurchased: false, hasTrial: true)
        let freeBanner = Recommendation(sutraId: "f", name: "免费", imageUrl: nil, description: "")
        let paidBanner = Recommendation(sutraId: "l", name: "未购", imageUrl: nil, description: "")
        let teaserBanner = Recommendation(sutraId: "t", name: "试听", imageUrl: nil, description: "")
        let store = TestStore(initialState: HomeFeature.State()) {
            HomeFeature()
        } withDependencies: {
            $0.library.prefetchItems = { _ in }
        }
        store.exhaustivity = .off

        await store.send(.recommendationsLoaded([freeBanner, paidBanner, teaserBanner])) {
            $0.pendingRecommendations = [freeBanner, paidBanner, teaserBanner]
            $0.recommendations = []
        }
        await store.send(.albumsLoaded([free, locked, teaser])) {
            $0.isLoading = false
            $0.libraryReady = true
            $0.albums = [free, teaser]
            $0.recommendations = [freeBanner, teaserBanner]
        }
    }

    @MainActor
    func testRecommendationTapRequiresVisibleAlbum() async {
        let free = Album(id: "f", name: "免费", imageUrl: nil, isPaid: false)
        var state = HomeFeature.State()
        state.libraryReady = true
        state.albums = [free]
        let store = TestStore(initialState: state) { HomeFeature() }
        store.exhaustivity = .off

        let orphan = Recommendation(sutraId: "missing", name: "幽灵", imageUrl: nil, description: "")
        await store.send(.recommendationTapped(orphan))
        XCTAssertTrue(store.state.path.isEmpty)

        let ok = Recommendation(sutraId: "f", name: "免费", imageUrl: nil, description: "")
        await store.send(.recommendationTapped(ok))
        XCTAssertEqual(store.state.path.count, 1)
    }

    @MainActor
    func testBoundPhoneUpdatesProfileAndUserInfo() async {
        var state = ProfileFeature.State()
        state.path.append(.userInfo(UserInfoFeature.State(profile: UserProfile())))
        state.path.append(.bindPhone(BindPhoneFeature.State()))
        let store = TestStore(initialState: state) { ProfileFeature() }
        store.exhaustivity = .off
        await store.send(.path(.element(id: state.path.ids.last!, action: .bindPhone(.delegate(.bound("13800000000"))))))
        XCTAssertEqual(store.state.profile.mobile, "13800000000")
        guard case let .userInfo(info) = store.state.path[id: state.path.ids.first!] else {
            return XCTFail("expected user info on the stack")
        }
        XCTAssertEqual(info.profile.mobile, "13800000000")
    }

    @MainActor
    func testProfileShowsTheStudyNumbersAndOpensFeedback() async {
        let store = TestStore(initialState: ProfileFeature.State()) {
            ProfileFeature()
        }
        store.exhaustivity = .off

        let study = HomeStats.study(durations: ["2026-10-16": 90 * 60 * 1000], completed: 4)
        await store.send(.studyLoaded(study))
        XCTAssertEqual(store.state.study.completedLessons, 4)
        XCTAssertEqual(store.state.study.totalParts.0, "1.5")
        XCTAssertEqual(store.state.study.totalParts.1, "小时")

        await store.send(.feedbackTapped)
        XCTAssertEqual(store.state.path.count, 1)
        guard case .feedback = store.state.path[id: store.state.path.ids.first!] else {
            return XCTFail("expected feedback on the stack")
        }
    }

    func testSearchHitStartSeconds() {
        let hit = { (time: String) in
            SearchHit(id: "1", sutraTitle: "", title: "", time: time, content: "", lrcType: "")
        }
        XCTAssertEqual(hit("[01:30.50]").startSeconds, 90.5)
        XCTAssertEqual(hit("1:02:03").startSeconds, 3723)
        XCTAssertEqual(hit("").startSeconds, 0)
    }

    func testSearchHitRowIDsDistinguishSameEpisodeDifferentTimes() {
        let a = SearchHit.rowID(itemId: "ep85", time: "01:10", lineNumber: "3", index: 0)
        let b = SearchHit.rowID(itemId: "ep85", time: "02:20", lineNumber: "8", index: 1)
        let c = SearchHit.rowID(itemId: "ep85", time: "01:10", lineNumber: "3", index: 0)
        XCTAssertNotEqual(a, b, "同一集不同时间必须是不同行身份")
        XCTAssertEqual(a, c)
        XCTAssertEqual(SearchHit(id: "x", sutraTitle: "", title: "", time: "[01:02]", content: "", lrcType: "").displayTime, "01:02")
        XCTAssertEqual(SearchHit(id: "x", sutraTitle: "", title: "", time: "[01:30.50]", content: "", lrcType: "").displayTime, "01:30")
        XCTAssertEqual(SearchHit(id: "x", sutraTitle: "", title: "", time: "1:02:03.9", content: "", lrcType: "").displayTime, "01:02:03")
    }

    private func date(_ text: String, calendar: Calendar) -> Date {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: text)!
    }
}
