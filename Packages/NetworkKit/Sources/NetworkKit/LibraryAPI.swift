import Foundation
import UIKit

/// Live implementation of every HTZ server call. Features reach it through `LibraryClient`.
public enum LibraryAPI {
    // MARK: Library

    public static func loadAlbums() async throws -> [Album] {
        let response: APIResponse<[Album]> = try await NetworkManager<HTZAPI>()
            .request(.albums)
            .eraseToAnyPublisher()
            .async()
        return response.data ?? []
    }

    /// Albums with covers replaced by short-lived signed URLs, falling back to the public OSS path.
    public static func albumsWithCovers() async throws -> [Album] {
        let albums = try await loadAlbums()
        return await withTaskGroup(of: (Int, Album).self) { group in
            for (index, album) in albums.enumerated() {
                group.addTask {
                    let cover = await coverURL(sutraId: album.id) ?? MediaTime.ossURL(album.imageUrl)?.absoluteString
                    return (index, album.withImage(cover))
                }
            }
            var results: [(Int, Album)] = []
            for await entry in group { results.append(entry) }
            return results.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    public static func items(sutraId: String) async throws -> [SutraItem] {
        let response: APIResponse<[SutraItem]> = try await NetworkManager<HTZAPI>()
            .request(.items(sutraId: sutraId, pageIndex: 0, pageSize: 500))
            .eraseToAnyPublisher()
            .async()
        let items = response.data ?? []
        ItemsCache.shared.set(items, for: sutraId)
        return items
    }

    /// Cached chapter list for instant album open; `nil` when never fetched or expired.
    public static func cachedItems(sutraId: String) -> [SutraItem]? {
        ItemsCache.shared.get(sutraId)
    }

    /// Warms the items cache for albums the user is likely to open next (home / album tab).
    public static func prefetchItems(sutraIds: [String], limit: Int = 8) async {
        let targets = sutraIds.filter { !$0.isEmpty && ItemsCache.shared.get($0) == nil }.prefix(limit)
        await withTaskGroup(of: Void.self) { group in
            for id in targets {
                group.addTask {
                    _ = try? await items(sutraId: id)
                }
            }
        }
    }

    public static func coverURL(sutraId: String) async -> String? {
        if let cached = CoverCache.shared.get(sutraId) { return cached }
        let response: APIResponse<SutraCoverURLResponse>? = try? await NetworkManager<HTZAPI>()
            .request(.sutraCoverURL(sutraId: sutraId, expireSeconds: 3600))
            .eraseToAnyPublisher()
            .async()
        guard let signed = response?.data?.signedUrl, !signed.isEmpty else { return nil }
        CoverCache.shared.set(signed, for: sutraId, expireSeconds: response?.data?.expireSeconds ?? 3600)
        return signed
    }

    /// In-memory signed cover from a previous fetch; nil when never requested or already expired.
    public static func cachedCoverURL(sutraId: String) -> String? {
        CoverCache.shared.get(sutraId)
    }

    public static func recommendations() async throws -> [Recommendation] {
        let data = try await request(.recommendations)
        let rows = arrayPayload(try jsonObject(data))
        return rows
            .sorted { intValue($0, "sort") < intValue($1, "sort") }
            .compactMap { row in
                let sutraId = string(row, "sutra_id", "sutraId", "id")
                guard !sutraId.isEmpty else { return nil }
                let image = string(row, "recommendation_background_url", "background_url", "cover")
                return Recommendation(
                    sutraId: sutraId,
                    name: string(row, "sutra_name", "recommendation_name", "name"),
                    imageUrl: MediaTime.ossURL(image)?.absoluteString,
                    description: string(row, "sutra_desc", "description")
                )
            }
    }

    public static func purchase(sutraId: String) async throws -> AlbumPurchase {
        let data = try await request(.album(id: sutraId))
        let json = try jsonObject(data)
        let payload = objectPayload(json)
        return AlbumPurchase(
            isPaid: boolValue(payload, "is_paid", "isPaid"),
            isPurchased: boolValue(payload, "is_purchased", "isPurchased"),
            paidUrl: string(payload, "paid_url", "paidUrl").nilIfEmpty
        )
    }

    public static func fileURL(sutraId: String, itemId: String) async throws -> MediaFileURLs {
        let response: APIResponse<SutraItemFileURLResponse> = try await NetworkManager<HTZAPI>()
            .request(.sutraItemFileURL(sutraId: sutraId, sutraItemId: itemId, expireSeconds: 3600))
            .eraseToAnyPublisher()
            .async()
        let signed = response.data?.signedUrls
        return MediaFileURLs(
            audioURL: url(signed?.audio),
            originalLyricURL: url(signed?.originalLyric),
            explanationLyricURL: url(signed?.explanationLyric)
        )
    }

    public static func incrementPlayedCount(itemId: String) async {
        guard !itemId.isEmpty else { return }
        _ = try? await request(.playedCountInc(itemId: itemId))
    }

    public static func search(key: String, offset: Int = 0, limit: Int = 30) async throws -> [SearchHit] {
        let data = try await request(.search(key: key, offset: offset, limit: limit))
        let rows = arrayPayload(try jsonObject(data))
        return rows.enumerated().map { index, row in
            let sutraTitle = string(row, "sutraTitle", "sutra_title", "sutra_name")
            let title = string(row, "title", "sutra_item_title")
            let time = string(row, "time")
            return SearchHit(
                id: "\(index)-\(sutraTitle)-\(title)-\(time)",
                sutraTitle: sutraTitle,
                title: title,
                time: time,
                content: string(row, "content"),
                lrcType: string(row, "lrcType", "lrc_type")
            )
        }
    }

    // MARK: Favorites & history

    public static func favorites() async throws -> [FavoriteItem] {
        let data = try await request(.favorites)
        let rows = arrayPayload(try jsonObject(data)).map { row in
            let itemId = string(row, "sutra_item_id", "sutraItemId")
            return FavoriteItem(
                id: itemId.isEmpty ? string(row, "id") : itemId,
                serverId: string(row, "id"),
                sutraItemId: itemId,
                sutraId: string(row, "sutra_id", "sutraId"),
                title: string(row, "title", "sutra_item_title"),
                sutraName: string(row, "sutra_name", "sutraName"),
                cover: string(row, "sutra_cover", "cover")
            )
        }
        let missing = rows.filter { $0.title.isEmpty || $0.sutraName.isEmpty || $0.sutraId.isEmpty }
        guard !missing.isEmpty else { return rows }
        let directory = await ItemDirectory.shared.entries(for: missing.map { ($0.sutraItemId, $0.sutraId) })
        return rows.map { row in
            guard let entry = directory[row.sutraItemId] else { return row }
            var row = row
            if row.title.isEmpty { row.title = entry.title }
            if row.sutraName.isEmpty { row.sutraName = entry.sutraName }
            if row.sutraId.isEmpty { row.sutraId = entry.sutraId }
            if row.cover.isEmpty { row.cover = entry.cover }
            return row
        }
    }

    public static func addFavorite(itemId: String) async throws {
        try ensureSuccess(await request(.addFavorite(itemId: itemId)))
    }

    public static func deleteFavorite(serverId: String) async throws {
        try ensureSuccess(await request(.deleteFavorite(id: serverId)))
    }

    public static func deleteAllFavorites() async throws {
        try ensureSuccess(await request(.deleteAllFavorites))
    }

    /// Server history plus plays the server has not confirmed yet (e.g. made offline). Without a
    /// connection the last known list is shown.
    public static func histories() async throws -> [ListenHistoryItem] {
        let local = LocalHistory.shared
        // A slow or dead connection must not hold back plays that are already stored on the device.
        let fetched: Result<[ListenHistoryItem], Error>? = await withTaskGroup(of: Result<[ListenHistoryItem], Error>?.self) { group in
            group.addTask {
                do { return .success(try await serverHistories()) } catch { return .failure(error) }
            }
            group.addTask {
                try? await _Concurrency.Task.sleep(nanoseconds: 10_000_000_000)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard case let .success(rows)? = fetched else {
            let merged = local.merged(with: local.cachedRows())
            if merged.isEmpty {
                if case let .failure(error)? = fetched { throw error }
                throw URLError(.timedOut)
            }
            return merged
        }
        local.storeServerRows(rows)
        retryPendingHistory()
        return local.merged(with: rows)
    }

    /// The server returns history oldest-first, 200 rows per page, and every pause/switch adds a
    /// row, so the newest plays are on the last pages: walk them all (rows are sorted client-side).
    private static func serverHistories() async throws -> [ListenHistoryItem] {
        let pageSize = 200
        // Pages are requested a few at a time: the newest plays are on the last pages, so a
        // one-by-one walk costs a round trip per 200 rows.
        let records = try await HistoryPaging.fetchAll(
            pageSize: pageSize,
            id: { (row: HistoryRow) in string(row.json, "id") },
            fetch: { page in
                let data = try await request(.listenHistories(pageIndex: page, pageSize: pageSize))
                return arrayPayload(try jsonObject(data)).map(HistoryRow.init)
            }
        ).map(\.json)
        var rows = records.map { row in
            let itemId = string(row, "sutra_item_id", "sutraItemId")
            let serverId = string(row, "id")
            return ListenHistoryItem(
                id: serverId.isEmpty ? itemId : serverId,
                sutraItemId: itemId,
                sutraId: string(row, "sutra_id", "sutraId"),
                title: string(row, "sutra_item_title", "title"),
                sutraName: string(row, "sutra_name", "sutraName"),
                cover: string(row, "sutra_cover", "cover"),
                lastPosition: intValue(row, "last_position", "lastPosition"),
                createdAt: epochSeconds(row, "created_at", "createdAt")
            )
        }.sortedNewestFirst()
        // What an earlier launch already resolved is stored on the device; ask the network only
        // for episodes it has never described.
        rows = LocalHistory.shared.fillingGaps(in: rows)
        let missing = rows.filter { $0.title.isEmpty || $0.sutraName.isEmpty || $0.sutraId.isEmpty }
        guard !missing.isEmpty else { return rows }
        let directory = await ItemDirectory.shared.entries(for: missing.map { ($0.sutraItemId, $0.sutraId) })
        return rows.map { row in
            guard let entry = directory[row.sutraItemId] else { return row }
            var row = row
            if row.title.isEmpty { row.title = entry.title }
            if row.sutraName.isEmpty { row.sutraName = entry.sutraName }
            if row.sutraId.isEmpty { row.sutraId = entry.sutraId }
            if row.cover.isEmpty { row.cover = entry.cover }
            return row
        }
    }

    /// The list as last seen on this device, plus plays not confirmed yet. Instant (no network),
    /// shown while the server list is still loading.
    public static func cachedHistories() -> [ListenHistoryItem] {
        let local = LocalHistory.shared
        return local.merged(with: local.cachedRows())
    }

    public static func deleteHistory(id: String) async throws {
        try ensureSuccess(await request(.deleteListenHistory(id: id)))
        LocalHistory.shared.remove(id: id)
    }

    public static func deleteAllHistories() async throws {
        try ensureSuccess(await request(.deleteAllListenHistories))
        LocalHistory.shared.removeAll()
    }

    /// Lets the history list describe an episode that starts playing (title, album).
    public static func rememberForHistory(itemId: String, sutraId: String, title: String, sutraName: String) {
        LocalHistory.shared.remember(itemId: itemId, sutraId: sutraId, title: title, sutraName: sutraName)
    }

    /// Like Android: the play is recorded on the device and shown in the history lists at once,
    /// then uploaded; if the upload fails it stays pending and is retried on a later refresh.
    public static func reportHistory(itemId: String, position: Int) async {
        guard !itemId.isEmpty else { return }
        let stamp = LocalHistory.shared.record(itemId: itemId, position: position)
        if stamp != nil { NotificationCenter.default.post(name: .htzHistoryDidChange, object: nil) }
        await uploadHistory(itemId: itemId, position: position, stamp: stamp)
    }

    private static func uploadHistory(itemId: String, position: Int, stamp: Int?) async {
        let saved = (try? await request(.postListenHistory(itemId: itemId, position: position))) != nil
        guard saved else { return }
        if let stamp { LocalHistory.shared.markSynced(itemId: itemId, upTo: stamp) }
        NotificationCenter.default.post(name: .htzHistoryDidChange, object: nil)
    }

    /// Uploads plays that failed earlier (older than a few seconds, so in-flight ones are not doubled).
    private static func retryPendingHistory() {
        let stale = LocalHistory.shared.stalePending(olderThan: 15)
        guard !stale.isEmpty else { return }
        _Concurrency.Task {
            for entry in stale {
                await uploadHistory(itemId: entry.itemId, position: entry.position, stamp: entry.stamp)
            }
        }
    }

    // MARK: Notifications

    public static func notifications() async throws -> [NoticeItem] {
        let data = try await request(.notifications(pageIndex: 0, pageSize: 200))
        return arrayPayload(try jsonObject(data)).map { row in
            NoticeItem(
                id: string(row, "id"),
                title: string(row, "title"),
                message: string(row, "msg", "message"),
                createdAt: string(row, "created_at", "createdAt"),
                isRead: boolValue(row, "is_read", "read")
            )
        }
    }

    public static func markNotificationsRead(ids: [String]) async {
        guard !ids.isEmpty else { return }
        _ = try? await request(.markNotificationsRead(ids: ids))
    }

    // MARK: Account

    public static func profile() async throws -> UserProfile {
        let unionid = AuthManager.shared.unionid ?? ""
        let data = try await request(.userInfo(unionid: unionid))
        let payload = objectPayload(try jsonObject(data))
        var profile = profile(from: payload)
        if profile.unionid.isEmpty { profile.unionid = unionid }
        // The server may not have a record (yet): fall back to what WeChat gave us at login.
        let cached = WeChatProfileCache.load()
        if profile.nickname.isEmpty { profile.nickname = cached.nickname }
        if profile.avatar.isEmpty { profile.avatar = cached.avatar }
        return profile
    }

    /// First WeChat login creates the server record. Later logins (WeChat or phone) keep the
    /// server avatar: a newer WeChat `qlogo` URL used to overwrite it, so the two login
    /// methods showed different photos.
    public static func syncWeChatProfile(_ wx: WeChatLoginResponse?) async {
        guard let wx, let unionid = wx.unionid, !unionid.isEmpty else { return }
        WeChatProfileCache.save(nickname: wx.nickname ?? "", avatar: wx.headimgurl ?? "")

        let existing = (try? await request(.userInfo(unionid: unionid))).flatMap { data -> [String: Any]? in
            guard let json = try? jsonObject(data) else { return nil }
            let payload = objectPayload(json)
            return string(payload, "unionid", "union_id") == unionid ? payload : nil
        }

        if var record = existing {
            let serverAvatar = string(record, "headimgurl")
            let wxAvatar = wx.headimgurl ?? ""
            if shouldWriteWeChatAvatar(serverAvatar: serverAvatar, wechatAvatar: wxAvatar) {
                record["headimgurl"] = wxAvatar
                record["sex"] = String(intValue(record, "sex"))
                record["note"] = (record["note"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "ios"
                _ = try? await request(.addUserInfo(parameters: record))
            }
        } else {
            _ = try? await request(.addUserInfo(parameters: userInfoParameters(wx)))
        }

        // 十年持志档：Apple / 微信 / 手机登录都要有，否则同步取不到 templateId 会失败。
        await ensureCheckInProfile(unionid: unionid, nickname: wx.nickname ?? "")
    }

    /// 十年持志补登记：没有档或还没模板时写默认模板；已有自定义模板不动。
    /// 已有档缺模板时只补 `templateId`，**保留**远端昵称/头像（`/save` 是整档覆盖，不能再丢「黄庭禅用户」进去）。
    public static func ensureCheckInProfile(unionid: String, nickname: String) async {
        let id = unionid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        var existing: [String: Any]?
        if let data = try? await request(.checkInUser(id: id)),
           !data.isEmpty,
           let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let wrapped = objectPayload(raw)
            let user = wrapped.isEmpty ? raw : wrapped
            if !string(user, "id", "unionid").isEmpty {
                existing = user
            }
        }
        guard let parameters = checkInEnsureParameters(
            unionid: id,
            nickname: nickname,
            existing: existing
        ) else { return }
        _ = try? await request(.ensureCheckInUser(parameters: parameters))
    }

    /// 养气功课可同步项 + 善本的默认模板 id（与 QuickNotesCore `CheckInPayload.defaultTemplateId` 一致；旧 `"2"` 项序不对）。
    static let checkInDefaultTemplateId = "872"
    /// App 以前补档写的旧默认 id；仍挂着它的用户档下次补登时升到 `checkInDefaultTemplateId`。
    static let checkInLegacyDefaultTemplateId = "2"

    /// 拼十年持志 `POST /save` 补档参数。`nil` = 已有完整档，不必写。
    static func checkInEnsureParameters(
        unionid: String,
        nickname: String,
        existing: [String: Any]?,
        cachedNickname: String = WeChatProfileCache.load().nickname
    ) -> [String: String]? {
        let uid = unionid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !uid.isEmpty else { return nil }

        if let existing {
            let existingId = string(existing, "id", "unionid")
            let templateId = string(existing, "templateId")
            let needsTemplateUpgrade = templateId.isEmpty
                || templateId == checkInLegacyDefaultTemplateId
            if !existingId.isEmpty, !needsTemplateUpgrade { return nil }

            var params: [String: String] = [:]
            params["id"] = string(existing, "id").nilIfEmpty ?? uid
            params["unionid"] = string(existing, "unionid").nilIfEmpty ?? uid
            // 已有昵称绝不能被空参数 / 默认名盖掉。
            let existingNick = string(existing, "nickname", "name")
            let display = existingNick.isEmpty
                ? preferredCheckInNickname(nickname, cached: cachedNickname)
                : existingNick
            params["nickname"] = display
            params["name"] = string(existing, "name").nilIfEmpty ?? display
            copyCheckInField(existing, "headimgurl", into: &params)
            copyCheckInField(existing, "avatarUrl", into: &params)
            copyCheckInField(existing, "open", into: &params)
            copyCheckInField(existing, "telephone", into: &params)
            copyCheckInField(existing, "path", into: &params)
            copyCheckInField(existing, "number", into: &params)
            copyCheckInField(existing, "province", into: &params)
            copyCheckInField(existing, "city", into: &params)
            copyCheckInField(existing, "country", into: &params)
            copyCheckInField(existing, "planInfoFlag", into: &params)
            copyCheckInField(existing, "createDate", into: &params)
            if let gender = existing["gender"] {
                params["gender"] = "\(gender)"
            }
            params["templateId"] = checkInDefaultTemplateId
            if params["open"]?.isEmpty != false { params["open"] = "1" }
            if params["planInfoFlag"]?.isEmpty != false { params["planInfoFlag"] = "1" }
            if params["gender"] == nil { params["gender"] = "1" }
            return params
        }

        let display = preferredCheckInNickname(nickname, cached: cachedNickname)
        return [
            "id": uid,
            "unionid": uid,
            "nickname": display,
            "name": display,
            "templateId": checkInDefaultTemplateId,
            "open": "1",
            "planInfoFlag": "1",
            "gender": "1"
        ]
    }

    static func preferredCheckInNickname(_ nickname: String, cached: String) -> String {
        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let cachedTrimmed = cached.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cachedTrimmed.isEmpty { return cachedTrimmed }
        return "黄庭禅用户"
    }

    private static func copyCheckInField(_ source: [String: Any], _ key: String, into params: inout [String: String]) {
        let value = string(source, key)
        if !value.isEmpty { params[key] = value }
    }

    static func shouldWriteWeChatAvatar(serverAvatar: String, wechatAvatar: String) -> Bool {
        !wechatAvatar.isEmpty && serverAvatar.isEmpty
    }

    static func userInfoParameters(_ wx: WeChatLoginResponse) -> [String: Any] {
        [
            "unionid": wx.unionid ?? "",
            "openid": wx.openid ?? "",
            "nickname": wx.nickname ?? "",
            "headimgurl": wx.headimgurl ?? "",
            "sex": String(wx.sex ?? 0),
            "province": wx.province ?? "",
            "city": wx.city ?? "",
            "country": wx.country ?? "",
            "privilege": wx.privilege ?? [],
            "language": "",
            "group_id": "",
            "telephone": "",
            "pwd": "",
            "sign": "",
            "note": "ios"
        ]
    }

    public static func updateProfile(_ profile: UserProfile) async throws {
        try ensureSuccess(await request(.updateUserInfo(parameters: [
            "unionid": profile.unionid.isEmpty ? (AuthManager.shared.unionid ?? "") : profile.unionid,
            "nickname": profile.nickname,
            "sign": profile.signature,
            "headimgurl": profile.avatar,
            "mobile": profile.mobile,
            "sex": String(profile.sex),
            "province": profile.province,
            "city": profile.city
        ])))
    }

    /// SMS codes go straight to Aliyun (same as Android); only the AK/SK comes from our server.
    /// Debug 固定码模式下不发真短信（见 `APIHost.debugSmsDevCode`）。
    public static func sendSms(telephone: String) async throws {
        #if DEBUG
        if let _ = APIHost.debugSmsDevCode {
            // 顺带打一下 sutra 发码接口（固定码只记频控/日志），失败也不挡登录。
            _ = try? await request(.sendLoginSms(mobile: telephone))
            return
        }
        #endif
        try await AliyunSms.send(to: telephone, fetchKeys: fetchAliyunKeys)
    }

    public static func bindTelephone(telephone: String, code: String) async throws {
        let current = AuthManager.shared.unionid ?? ""
        try await AliyunSms.check(phone: telephone, code: code, fetchKeys: fetchAliyunKeys)
        if let bound = try await unionid(forTelephone: telephone), bound != current {
            throw NetworkError.apiError("该手机号已绑定其他账号")
        }
        // Best effort, like Android: write the number to the profile server and the main server.
        if var record = (try? await request(.userInfo(unionid: current))).flatMap({ try? jsonObject($0) }).map(objectPayload) {
            record["telephone"] = telephone
            if record["unionid"] == nil { record["unionid"] = current }
            _ = try? await request(.updateUserInfo(parameters: record))
        }
        _ = try? await request(.putUserMobile(mobile: telephone))
    }

    /// 登录后绑定手机号并统一账号：若该手机号已属于老账号，服务端会把当前登录身份挂到老账号并返回老账号信息。
    public static func bindMobileUnified(telephone: String, code: String) async throws -> LoginModel {
        try await AliyunSms.check(phone: telephone, code: code, fetchKeys: fetchAliyunKeys)
        let existingUnionID = try? await unionid(forTelephone: telephone)
        let response: APIResponse<LoginModel> = try await NetworkManager<HTZAPI>()
            .request(.bindMobileUnified(mobile: telephone, existingUnionID: existingUnionID))
            .eraseToAnyPublisher()
            .async()
        guard response.code == 200, let model = response.data else {
            throw NetworkError.apiError(response.msg ?? "绑定失败，请稍后重试")
        }
        if let token = model.token, !token.isEmpty {
            AuthManager.shared.token = token
        }
        if let uid = model.unionId, !uid.isEmpty {
            AuthManager.shared.unionid = uid
            if var record = (try? await request(.userInfo(unionid: uid))).flatMap({ try? jsonObject($0) }).map(objectPayload) {
                record["telephone"] = telephone
                if record["unionid"] == nil { record["unionid"] = uid }
                _ = try? await request(.updateUserInfo(parameters: record))
            }
        }
        return model
    }

    private static func fetchAliyunKeys() async throws -> (String, String) {
        let data = try await request(.secureKey(appName: "htz-oss"))
        let payload = objectPayload(try jsonObject(data))
        let id = string(payload, "accessKey")
        let secret = string(payload, "accessKeySecure")
        guard !id.isEmpty, !secret.isEmpty else { throw NetworkError.apiError("获取密钥失败，请稍后重试") }
        return (id, secret)
    }

    /// Phone login: the number must already belong to a WeChat account.
    /// The SMS code is checked with Aliyun, then `login/unionid` issues the token.
    /// 注销当前账号：服务端撤销苹果授权、删除个人资料和内容。失败时抛出可展示的错误，可以稍后重试。
    public static func deleteAccount() async throws {
        let data = try await request(.deleteAccount)
        try ensureSuccess(data)
    }

    /// 学员在待注销的手机号登录里选择「撤销注销」后，把登录态写回本机（与正常手机号登录的收尾一致）。
    public static func completePendingPhoneLogin(_ pending: PendingPhoneLogin) {
        AuthManager.shared.unionid = pending.unionid
        AuthManager.shared.token = pending.token
        WeChatProfileCache.save(nickname: pending.nickname, avatar: pending.avatar)
        Task { await ensureCheckInProfile(unionid: pending.unionid, nickname: pending.nickname) }
    }

    /// 撤销注销申请（7 天等待期内）。调用前 `AuthManager.shared.token` 需为该账号的 token。
    public static func cancelDeleteAccount() async throws {
        let data = try await request(.cancelDeleteAccount)
        try ensureSuccess(data)
    }

    public static func loginWithPhone(telephone: String, code: String) async throws {
        #if DEBUG
        if APIHost.debugSmsDevCode != nil {
            try await loginWithPhoneDevSms(telephone: telephone, code: code)
            return
        }
        #endif
        let data = try await request(.userInfoByPhone(telephone: telephone))
        let user = objectPayload(try jsonObject(data))
        let unionid = string(user, "unionid")
        guard !unionid.isEmpty, unionid != "null" else { throw PhoneLoginError.notRegistered }
        try await AliyunSms.check(phone: telephone, code: code, fetchKeys: fetchAliyunKeys)

        let body: [String: Any] = [
            "unionid": unionid,
            "openid": string(user, "openid"),
            "nickname": string(user, "nickname"),
            "sex": intValue(user, "sex"),
            "province": string(user, "province"),
            "city": string(user, "city"),
            "country": string(user, "country"),
            "headimgurl": string(user, "headimgurl"),
            "privilege": [String]()
        ]
        let loginData = try await request(.loginWithUnionid(parameters: body))
        let loggedIn = objectPayload(try jsonObject(loginData))
        let token = string(loggedIn, "token")
        guard !token.isEmpty else { throw NetworkError.apiError("登录失败，请稍后重试") }
        // 账号已申请注销：先不写入 token，交给登录页让学员决定是否撤销注销（见 AuthFeature）。
        let dueAt = Int64(intValue(loggedIn, "deletion_due_at"))
        if dueAt > 0 {
            throw PhoneLoginError.accountPendingDeletion(PendingPhoneLogin(
                token: token,
                unionid: unionid,
                dueAt: dueAt,
                nickname: string(user, "nickname"),
                avatar: string(user, "headimgurl")
            ))
        }
        AuthManager.shared.unionid = unionid
        AuthManager.shared.token = token
        let nickname = string(user, "nickname")
        WeChatProfileCache.save(nickname: nickname, avatar: string(user, "headimgurl"))
        await ensureCheckInProfile(unionid: unionid, nickname: nickname)
    }

    #if DEBUG
    /// Debug 固定码：走 sutra `/post/login/sms`，可新建账号，不必先有生产个人资料。
    private static func loginWithPhoneDevSms(telephone: String, code: String) async throws {
        let response: APIResponse<LoginModel> = try await NetworkManager<HTZAPI>()
            .request(.loginWithSms(mobile: telephone, code: code))
            .eraseToAnyPublisher()
            .async()
        guard response.code == 200, let model = response.data else {
            throw NetworkError.apiError(response.msg ?? "登录失败，请检查验证码")
        }
        let token = model.token ?? ""
        let unionid = model.unionId ?? ""
        guard !token.isEmpty, !unionid.isEmpty else {
            throw NetworkError.apiError("登录失败，请稍后重试")
        }
        if let dueAt = model.deletionDueAt, dueAt > 0 {
            throw PhoneLoginError.accountPendingDeletion(PendingPhoneLogin(
                token: token,
                unionid: unionid,
                dueAt: dueAt,
                nickname: model.name ?? "",
                avatar: model.avatar ?? ""
            ))
        }
        AuthManager.shared.token = token
        AuthManager.shared.unionid = unionid
        let nickname = model.name ?? "同学\(telephone.suffix(4))"
        WeChatProfileCache.save(nickname: nickname, avatar: model.avatar ?? "")
        await ensureCheckInProfile(unionid: unionid, nickname: nickname)
    }
    #endif

    public static func submitFeedback(
        content: String,
        contact: String,
        category: String,
        imageURLs: [String],
        videoURL: String
    ) async throws {
        // Same wire format as Android: `image_urls` is a JSON-encoded array string.
        let imageField: String = {
            guard !imageURLs.isEmpty,
                  let data = try? JSONSerialization.data(withJSONObject: imageURLs, options: [.withoutEscapingSlashes]),
                  let text = String(data: data, encoding: .utf8) else { return "" }
            return text
        }()
        let profile = (try? await profile()) ?? UserProfile()
        let device = await MainActor.run { (UIDevice.current.model, UIDevice.current.systemVersion) }
        try ensureSuccess(await request(.feedbackAdd(parameters: [
            "user_id": AuthManager.shared.unionid ?? "",
            "nickname": profile.nickname,
            "contact": contact,
            "content": content,
            "category": category.isEmpty ? "其他" : category,
            "pkg": Bundle.main.bundleIdentifier ?? "cn.org.htz.next",
            "version": AppInfo.version,
            "phone_model": device.0,
            "engineering_model": device.0,
            "os_version": "iOS \(device.1)",
            "device_id": AuthManager.shared.unionid ?? "",
            "image_urls": imageField,
            "video_url": videoURL
        ])))
    }

    /// Uploads one attachment and returns the server-relative URL.
    public static func uploadFeedbackAttachment(_ attachment: FeedbackAttachment, filename: String) async throws -> String {
        let body = try await request(.feedbackUpload(attachment: attachment, filename: filename))
        let url = string(objectPayload(try jsonObject(body)), "url")
        if url.isEmpty {
            throw NetworkError.apiError("附件上传失败")
        }
        return url
    }

    // MARK: Stats

    /// `yyyy-MM` of the check-in account's creation, used as the first month to fetch.
    public static func checkInStartMonth(userId: String) async -> String? {
        guard let data = try? await request(.checkInUser(id: userId)),
              let json = try? jsonObject(data) else { return nil }
        let raw = string(objectPayload(json), "createDate")
        return raw.count >= 7 ? String(raw.prefix(7)) : nil
    }

    /// Raw `date` strings of check-ins in `month` (`yyyy-MM`).
    public static func checkInDates(userId: String, month: String) async -> [String] {
        guard let data = try? await request(.checkInMonth(userId: userId, monthDate: month + "-")),
              let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let rows = (json as? [[String: Any]]) ?? arrayPayload(json as? [String: Any] ?? [:])
        return rows.compactMap { $0["date"] as? String }
    }

    public static func studyRecord(userId: String) async throws -> StudyRecord {
        async let durationData = Result { try await request(.studyDuration(userId: userId)) }
        async let completedData = Result { try await request(.studyCompleted(userId: userId)) }
        let (durationResult, completedResult) = await (durationData, completedData)
        // The two endpoints are independent: one failing must not hide the other's data.
        var durations: [String: Int] = [:]
        var completed = 0
        var failures = 0
        do {
            for row in arrayPayload(try jsonObject(try durationResult.get())) {
                let date = String(string(row, "date").prefix(10))
                guard !date.isEmpty else { continue }
                durations[date] = intValue(row, "play_duration_ms")
            }
        } catch { failures += 1 }
        do {
            let completedJSON = try jsonObject(try completedResult.get())
            if let rows = completedJSON["data"] as? [Any] {
                completed = rows.count
            } else {
                completed = intValue(objectPayload(completedJSON), "count", "completed", "total")
            }
        } catch { failures += 1 }
        if failures == 2 { throw URLError(.cannotConnectToHost) }
        return StudyRecord(durations: durations, completedLessons: completed)
    }

    /// Uploads per-day play time (`yyyy-MM-dd` → ms). The server merges by (device, user, date) with MAX, so repeats are harmless.
    public static func reportStudyDuration(_ durations: [String: Int]) async -> Bool {
        let unionid = AuthManager.shared.unionid ?? ""
        guard !unionid.isEmpty, !durations.isEmpty else { return false }
        let device = await MainActor.run { (UIDevice.current.model, UIDevice.current.systemVersion, UIDevice.current.identifierForVendor?.uuidString ?? "") }
        let records: [[String: Any]] = durations.map { date, milliseconds in
            [
                "device_id": device.2,
                "user_id": unionid,
                "date": date,
                "open_count": 0,
                "duration_ms": milliseconds,
                "play_duration_ms": milliseconds,
                "version": AppInfo.version,
                "pkg": Bundle.main.bundleIdentifier ?? "cn.org.htz.next",
                "phone_model": device.0,
                "engineering_model": device.0,
                "os_version": "iOS \(device.1)",
                "network_type": "unknown",
                "source": "iOS"
            ]
        }
        guard let data = try? await request(.reportUsage(records: records)) else { return false }
        return (try? ensureSuccess(data)) != nil
    }

    public static func reportStudyCompleted(itemIds: [String]) async -> Bool {
        let unionid = AuthManager.shared.unionid ?? ""
        guard !unionid.isEmpty, !itemIds.isEmpty else { return false }
        guard let data = try? await request(.reportStudyCompleted(userId: unionid, itemIds: itemIds)) else { return false }
        return (try? ensureSuccess(data)) != nil
    }

    public static func helpDocument() async throws -> String {
        var request = URLRequest(url: WebPage.help)
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false else {
            throw NetworkError.apiError("帮助文档加载失败")
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Helpers

    private static func unionid(forTelephone telephone: String) async throws -> String? {
        let data = try await request(.userInfoByPhone(telephone: telephone))
        let unionid = string(objectPayload(try jsonObject(data)), "unionid")
        return unionid.isEmpty || unionid == "null" ? nil : unionid
    }

    private static func profile(from payload: [String: Any]) -> UserProfile {
        UserProfile(
            nickname: string(payload, "nickname", "name"),
            avatar: string(payload, "headimgurl", "avatar"),
            signature: string(payload, "sign", "signature"),
            mobile: string(payload, "mobile", "telephone"),
            unionid: string(payload, "unionid", "union_id"),
            sex: intValue(payload, "sex"),
            province: string(payload, "province"),
            city: string(payload, "city")
        )
    }

    private static func request(_ target: HTZAPI) async throws -> Data {
        try await NetworkManager<HTZAPI>().requestData(target).eraseToAnyPublisher().async()
    }

    private static func ensureSuccess(_ data: Data) throws {
        guard let json = try? jsonObject(data), json["code"] != nil else { return }
        let code = intCode(json)
        guard code == 200 || code == 0 else {
            let message = (json["msg"] as? String) ?? (json["data"] as? String) ?? "请求失败"
            throw NetworkError.apiError(message)
        }
    }

    private static func jsonObject(_ data: Data) throws -> [String: Any] {
        (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    /// The personal server sometimes returns `data` as a JSON-encoded string.
    private static func objectPayload(_ json: [String: Any]) -> [String: Any] {
        if let object = json["data"] as? [String: Any] { return object }
        if let text = json["data"] as? String,
           let data = text.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return object
        }
        return json
    }

    private static func arrayPayload(_ json: [String: Any]) -> [[String: Any]] {
        if let rows = json["data"] as? [Any] {
            return rows.compactMap { $0 as? [String: Any] }
        }
        if let text = json["data"] as? String,
           let data = text.data(using: .utf8),
           let rows = try? JSONSerialization.jsonObject(with: data) as? [Any] {
            return rows.compactMap { $0 as? [String: Any] }
        }
        if let object = json["data"] as? [String: Any], let rows = object["list"] as? [Any] {
            return rows.compactMap { $0 as? [String: Any] }
        }
        return []
    }

    private static func string(_ row: [String: Any], _ keys: String...) -> String {
        for key in keys {
            if let value = row[key] as? String, !value.isEmpty { return value }
            if let value = row[key] as? Int { return String(value) }
        }
        return ""
    }

    /// Epoch seconds from a number/numeric string (seconds or milliseconds); 0 when absent.
    static func epochSeconds(_ row: [String: Any], _ keys: String...) -> Int {
        for key in keys {
            var raw: Double?
            if let value = row[key] as? Double { raw = value }
            else if let value = row[key] as? Int { raw = Double(value) }
            else if let value = row[key] as? String { raw = Double(value) }
            if let raw, raw > 0 { return Int(raw >= 100_000_000_000 ? raw / 1000 : raw) }
        }
        return 0
    }

    private static func intValue(_ row: [String: Any], _ keys: String...) -> Int {
        for key in keys {
            if let value = row[key] as? Int { return value }
            if let value = row[key] as? Double { return Int(value) }
            if let value = row[key] as? String, let intValue = Int(value) { return intValue }
        }
        return 0
    }

    private static func boolValue(_ row: [String: Any], _ keys: String...) -> Bool {
        for key in keys {
            if let value = row[key] as? Bool { return value }
            if let value = row[key] as? Int { return value != 0 }
            if let value = row[key] as? String { return value == "1" || value.lowercased() == "true" }
        }
        return false
    }

    private static func intCode(_ json: [String: Any]) -> Int {
        if let code = json["code"] as? Int { return code }
        if let code = json["code"] as? String { return Int(code) ?? -1 }
        return -1
    }

    private static func url(_ value: String?) -> URL? {
        guard let value, !value.isEmpty else { return nil }
        return URL(string: value)
    }
}

/// 手机号登录时账号已申请注销：带着还没写入本机的 token 交给上层决定。
public struct PendingPhoneLogin: Equatable, Sendable {
    public let token: String
    public let unionid: String
    public let dueAt: Int64
    public let nickname: String
    public let avatar: String

    public init(token: String, unionid: String, dueAt: Int64, nickname: String, avatar: String) {
        self.token = token
        self.unionid = unionid
        self.dueAt = dueAt
        self.nickname = nickname
        self.avatar = avatar
    }
}

public enum PhoneLoginError: Error, Equatable {
    case notRegistered
    case accountPendingDeletion(PendingPhoneLogin)
}

public enum AppInfo {
    public static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    public static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }
}

private final class CoverCache: @unchecked Sendable {
    static let shared = CoverCache()
    private let lock = NSLock()
    private var cache: [String: (url: String, expireAt: Date)] = [:]

    func get(_ sutraId: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = cache[sutraId], entry.expireAt > Date() else { return nil }
        return entry.url
    }

    func set(_ url: String, for sutraId: String, expireSeconds: Int) {
        lock.lock()
        defer { lock.unlock() }
        cache[sutraId] = (url, Date().addingTimeInterval(TimeInterval(max(60, expireSeconds - 60))))
    }
}

/// A server row as parsed JSON; only read after it has been produced, never mutated.
private struct HistoryRow: @unchecked Sendable {
    let json: [String: Any]
}

/// Episode titles and album names for records whose server row omits them
/// (older history/favorite rows only carry `sutra_item_id`).
private actor ItemDirectory {
    struct Entry: Sendable {
        var title: String
        var sutraId: String
        var sutraName: String
        var cover: String
    }

    static let shared = ItemDirectory()
    private var entries: [String: Entry] = [:]
    private var loadedAlbums: Set<String> = []
    private var albums: [Album]?

    func entries(for keys: [(itemId: String, sutraId: String)]) async -> [String: Entry] {
        let wanted = keys.filter { !$0.itemId.isEmpty }
        if wanted.contains(where: { entries[$0.itemId] == nil }) {
            let albums = await allAlbums()
            var albumIds = Set(wanted.filter { entries[$0.itemId] == nil }.map(\.sutraId).filter { !$0.isEmpty })
            if wanted.contains(where: { entries[$0.itemId] == nil && $0.sutraId.isEmpty }) {
                albumIds.formUnion(albums.map(\.id))
            }
            await load(albumIds.subtracting(loadedAlbums), albums: albums)
        }
        return entries.filter { key, _ in wanted.contains { $0.itemId == key } }
    }

    private func allAlbums() async -> [Album] {
        if let albums { return albums }
        let loaded = (try? await LibraryAPI.loadAlbums()) ?? []
        if !loaded.isEmpty { albums = loaded }
        return loaded
    }

    private func load(_ albumIds: Set<String>, albums: [Album]) async {
        guard !albumIds.isEmpty else { return }
        let byId = Dictionary(albums.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let fetched = await withTaskGroup(of: (String, [SutraItem]?).self) { group in
            for id in albumIds {
                group.addTask { (id, try? await LibraryAPI.items(sutraId: id)) }
            }
            var results: [(String, [SutraItem]?)] = []
            for await result in group { results.append(result) }
            return results
        }
        for (albumId, items) in fetched {
            guard let items else { continue }
            loadedAlbums.insert(albumId)
            let album = byId[albumId]
            for item in items {
                entries[item.id] = Entry(
                    title: item.title ?? "",
                    sutraId: albumId,
                    sutraName: album?.name ?? "",
                    cover: album?.imageUrl ?? ""
                )
            }
        }
    }
}

private extension Album {
    func withImage(_ imageUrl: String?) -> Album {
        Album(
            id: id,
            name: name,
            imageUrl: imageUrl,
            description: description,
            isPaid: isPaid,
            price: price,
            isPurchased: isPurchased,
            paidUrl: paidUrl,
            hasTrial: hasTrial
        )
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}


/// WeChat nickname/avatar from the last login, used until the server has a profile record.
enum WeChatProfileCache {
    private static let nicknameKey = "auth_wx_nickname"
    private static let avatarKey = "auth_wx_avatar"

    static func save(nickname: String, avatar: String) {
        UserDefaults.standard.set(nickname, forKey: nicknameKey)
        UserDefaults.standard.set(avatar, forKey: avatarKey)
    }

    static func load() -> (nickname: String, avatar: String) {
        (UserDefaults.standard.string(forKey: nicknameKey) ?? "", UserDefaults.standard.string(forKey: avatarKey) ?? "")
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: nicknameKey)
        UserDefaults.standard.removeObject(forKey: avatarKey)
    }
}


extension Array where Element == ListenHistoryItem {
    /// Newest first (Android orders by `created_at DESC`); entries without a time keep their server order.
    public func sortedNewestFirst() -> [ListenHistoryItem] {
        enumerated()
            .sorted { lhs, rhs in
                lhs.element.createdAt != rhs.element.createdAt
                    ? lhs.element.createdAt > rhs.element.createdAt
                    : lhs.offset < rhs.offset
            }
            .map(\.element)
    }
}


public extension Notification.Name {
    /// Posted after a listen-history entry was written to the server, so history lists can refresh.
    static let htzHistoryDidChange = Notification.Name("htz.history.didChange")
    /// Posted after login / logout / bind-mobile so Home and Album tabs re-fetch `get/sutras`
    /// (purchase flags are per account).
    static let htzLibraryShouldRefresh = Notification.Name("htz.library.shouldRefresh")
    /// Posted when the main API rejects the session token (`401` + token invalid).
    /// Auth should flip to the login screen; album blank states are a bad-token symptom.
    static let htzSessionCleared = Notification.Name("htz.session.cleared")
}
