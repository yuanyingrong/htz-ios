import ComposableArchitecture
import Foundation

/// 十年持志一天的打卡记录：日期 + 「精气神」状态（`"2"` 精进 / `"1"` 长养 / `"0"` 没长养 / 空）。
public struct CheckInRecord: Equatable, Sendable {
    public var date: String
    public var state: String

    public init(date: String, state: String = "") {
        self.date = date
        self.state = state
    }
}

@DependencyClient
public struct LibraryClient: Sendable {
    public var albums: @Sendable () async throws -> [Album]
    /// 最近一次拉到的书架（无网络、同登录态、30 分钟内），没有则 `nil`。
    public var cachedAlbums: @Sendable () -> [Album]? = { nil }
    public var recommendations: @Sendable () async throws -> [Recommendation]
    public var items: @Sendable (_ sutraId: String) async throws -> [SutraItem]
    public var cachedItems: @Sendable (_ sutraId: String) -> [SutraItem]? = { _ in nil }
    public var prefetchItems: @Sendable (_ sutraIds: [String]) async -> Void = { _ in }
    public var coverURL: @Sendable (_ sutraId: String) async -> String? = { _ in nil }
    /// Sync peek at a previously fetched signed cover (no network).
    public var cachedCoverURL: @Sendable (_ sutraId: String) -> String? = { _ in nil }
    public var purchase: @Sendable (_ sutraId: String) async throws -> AlbumPurchase
    public var fileURL: @Sendable (_ sutraId: String, _ itemId: String) async throws -> MediaFileURLs
    public var search: @Sendable (_ key: String, _ offset: Int, _ limit: Int) async throws -> [SearchHit]
    /// 只搜音频标题（`/search/search_title`）。参数与 `search` 相同。
    public var searchTitle: @Sendable (_ key: String, _ offset: Int, _ limit: Int) async throws -> [SearchHit] = { _, _, _ in [] }
    /// 模糊匹配（`/search/similar`），单页；`excludeItemIds` 用于「找相似」排除源行条目。
    public var searchSimilar: @Sendable (_ key: String, _ limit: Int, _ excludeItemIds: [String]) async throws -> [SearchHit] = { _, _, _ in [] }
    public var incrementPlayedCount: @Sendable (_ itemId: String) async -> Void

    public var favorites: @Sendable () async throws -> [FavoriteItem]
    /// Last favorites list on device (no network); empty when never fetched this account.
    public var cachedFavorites: @Sendable () -> [FavoriteItem] = { [] }
    public var addFavorite: @Sendable (_ itemId: String) async throws -> Void
    public var deleteFavorite: @Sendable (_ serverId: String) async throws -> Void
    public var deleteAllFavorites: @Sendable () async throws -> Void

    public var histories: @Sendable () async throws -> [ListenHistoryItem]
    public var cachedHistories: @Sendable () -> [ListenHistoryItem] = { [] }
    public var deleteHistory: @Sendable (_ id: String) async throws -> Void
    public var deleteAllHistories: @Sendable () async throws -> Void
    public var reportHistory: @Sendable (_ itemId: String, _ position: Int) async -> Void

    public var notifications: @Sendable () async throws -> [NoticeItem]
    public var markNotificationsRead: @Sendable (_ ids: [String]) async -> Void

    public var profile: @Sendable () async throws -> UserProfile
    public var updateProfile: @Sendable (_ profile: UserProfile) async throws -> Void
    public var uploadAvatar: @Sendable (_ jpegData: Data) async throws -> String = { _ in "" }
    public var sendSms: @Sendable (_ telephone: String) async throws -> Void
    public var bindTelephone: @Sendable (_ telephone: String, _ code: String) async throws -> Void
    public var loginWithPhone: @Sendable (_ telephone: String, _ code: String) async throws -> Void
    public var submitFeedback: @Sendable (
        _ content: String,
        _ contact: String,
        _ category: String,
        _ imageURLs: [String],
        _ videoURL: String
    ) async throws -> Void
    public var uploadFeedbackAttachment: @Sendable (
        _ attachment: FeedbackAttachment,
        _ filename: String
    ) async throws -> String

    public var checkInStartMonth: @Sendable (_ userId: String) async -> String? = { _ in nil }
    public var checkInDates: @Sendable (_ userId: String, _ month: String) async -> [String] = { _, _ in [] }
    /// 全量打卡日期；`nil` = 接口失败，调用方按月回退。
    public var checkInAllDates: @Sendable (_ userId: String) async -> [String]? = { _ in nil }
    /// 全量打卡记录（日期 + 状态，算长养 / 精进累乘用）；`nil` = 接口失败，调用方退回 `checkInAllDates`。
    public var checkInAllRecords: @Sendable (_ userId: String) async -> [CheckInRecord]? = { _ in nil }
    /// 首页「我的团队」；`nil` = 请求失败，调用方保留上次结果。
    public var groupsDailyStatus: @Sendable (_ userId: String) async -> [GroupDailyStatus]? = { _ in nil }
    /// 首页「最新善本圈」；`nil` = 请求失败。
    public var shanbenCirclePreviews: @Sendable (_ force: Bool) async -> [CirclePreview]? = { _ in nil }
    /// 首页「最新打卡圈」；`nil` = 请求失败。
    public var checkInCirclePreviews: @Sendable (_ force: Bool) async -> [CirclePreview]? = { _ in nil }
    public var studyRecord: @Sendable (_ userId: String) async throws -> StudyRecord
    public var reportStudyDuration: @Sendable (_ durations: [String: Int]) async -> Bool = { _ in false }
    public var reportStudyCompleted: @Sendable (_ itemIds: [String]) async -> Bool = { _ in false }
    public var helpDocument: @Sendable () async throws -> String
    public var deviceSessions: @Sendable () async throws -> DeviceSessionList
    public var disconnectDevice: @Sendable (_ target: DeviceDisconnect, _ list: DeviceSessionList) async throws -> Int
    public var logoutCurrentDevice: @Sendable () -> Void
}

extension LibraryClient: DependencyKey {
    public static let liveValue = LibraryClient(
        albums: { try await LibraryAPI.albumsWithCovers() },
        cachedAlbums: { LibraryAPI.cachedAlbums() },
        recommendations: { try await LibraryAPI.recommendations() },
        items: { try await LibraryAPI.items(sutraId: $0) },
        cachedItems: { LibraryAPI.cachedItems(sutraId: $0) },
        prefetchItems: { await LibraryAPI.prefetchItems(sutraIds: $0) },
        coverURL: { await LibraryAPI.coverURL(sutraId: $0) },
        cachedCoverURL: { LibraryAPI.cachedCoverURL(sutraId: $0) },
        purchase: { try await LibraryAPI.purchase(sutraId: $0) },
        fileURL: { try await LibraryAPI.fileURL(sutraId: $0, itemId: $1) },
        search: { try await LibraryAPI.search(key: $0, offset: $1, limit: $2) },
        searchTitle: { try await LibraryAPI.search(key: $0, offset: $1, limit: $2, titleOnly: true) },
        searchSimilar: { try await LibraryAPI.searchSimilar(key: $0, limit: $1, excludeItemIds: $2) },
        incrementPlayedCount: { await LibraryAPI.incrementPlayedCount(itemId: $0) },
        favorites: { try await LibraryAPI.favorites() },
        cachedFavorites: { LibraryAPI.cachedFavorites() },
        addFavorite: { try await LibraryAPI.addFavorite(itemId: $0) },
        deleteFavorite: { try await LibraryAPI.deleteFavorite(serverId: $0) },
        deleteAllFavorites: { try await LibraryAPI.deleteAllFavorites() },
        histories: { try await LibraryAPI.histories() },
        cachedHistories: { LibraryAPI.cachedHistories() },
        deleteHistory: { try await LibraryAPI.deleteHistory(id: $0) },
        deleteAllHistories: { try await LibraryAPI.deleteAllHistories() },
        reportHistory: { await LibraryAPI.reportHistory(itemId: $0, position: $1) },
        notifications: { try await LibraryAPI.notifications() },
        markNotificationsRead: { await LibraryAPI.markNotificationsRead(ids: $0) },
        profile: { try await LibraryAPI.profile() },
        updateProfile: { try await LibraryAPI.updateProfile($0) },
        uploadAvatar: { try await LibraryAPI.uploadAvatar($0) },
        sendSms: { try await LibraryAPI.sendSms(telephone: $0) },
        bindTelephone: { try await LibraryAPI.bindTelephone(telephone: $0, code: $1) },
        loginWithPhone: { try await LibraryAPI.loginWithPhone(telephone: $0, code: $1) },
        submitFeedback: {
            try await LibraryAPI.submitFeedback(content: $0, contact: $1, category: $2, imageURLs: $3, videoURL: $4)
        },
        uploadFeedbackAttachment: { try await LibraryAPI.uploadFeedbackAttachment($0, filename: $1) },
        checkInStartMonth: { await LibraryAPI.checkInStartMonth(userId: $0) },
        checkInDates: { await LibraryAPI.checkInDates(userId: $0, month: $1) },
        checkInAllDates: { await LibraryAPI.checkInAllDates(userId: $0) },
        checkInAllRecords: { await LibraryAPI.checkInAllRecords(userId: $0) },
        groupsDailyStatus: { await LibraryAPI.groupsDailyStatus(userId: $0) },
        shanbenCirclePreviews: { await LibraryAPI.shanbenCirclePreviews(force: $0) },
        checkInCirclePreviews: { await LibraryAPI.checkInCirclePreviews(force: $0) },
        studyRecord: { try await LibraryAPI.studyRecord(userId: $0) },
        reportStudyDuration: { await LibraryAPI.reportStudyDuration($0) },
        reportStudyCompleted: { await LibraryAPI.reportStudyCompleted(itemIds: $0) },
        helpDocument: { try await LibraryAPI.helpDocument() },
        deviceSessions: { try await LibraryAPI.deviceSessions() },
        disconnectDevice: { try await LibraryAPI.disconnectDevice($0, in: $1) },
        logoutCurrentDevice: { LibraryAPI.logoutCurrentDevice() }
    )

    public static let testValue = LibraryClient()
}

public extension DependencyValues {
    var library: LibraryClient {
        get { self[LibraryClient.self] }
        set { self[LibraryClient.self] = newValue }
    }
}
