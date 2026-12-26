import Foundation
import NetworkKit

public enum AcademyLibraryAPI {
    /// 十年持志补登记：没有用户档时建一条；已有档不动。
    public static func ensureCheckInProfile(unionid: String, nickname: String) async {
        let id = unionid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        var existing: [String: Any]?
        if let data = try? await AcademyJSON.request(.checkInUser(id: id)),
           !data.isEmpty,
           let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let wrapped = AcademyJSON.objectPayload(raw)
            let user = wrapped.isEmpty ? raw : wrapped
            if !AcademyJSON.string(user, "id", "unionid").isEmpty {
                existing = user
            }
        }
        guard let parameters = checkInEnsureParameters(
            unionid: id,
            nickname: nickname,
            existing: existing
        ) else { return }
        _ = try? await AcademyJSON.request(.ensureCheckInUser(parameters: parameters))
    }

    static func checkInEnsureParameters(
        unionid: String,
        nickname: String,
        existing: [String: Any]?,
        cachedNickname: String = WeChatProfileCache.load().nickname
    ) -> [String: String]? {
        let uid = unionid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !uid.isEmpty else { return nil }

        if let existing {
            let existingId = AcademyJSON.string(existing, "id", "unionid")
            if !existingId.isEmpty { return nil }
        }

        let display = preferredCheckInNickname(nickname, cached: cachedNickname)
        return [
            "id": uid,
            "unionid": uid,
            "nickname": display,
            "name": display,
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

    public static func checkInStartMonth(userId: String) async -> String? {
        guard let data = try? await AcademyJSON.request(.checkInUser(id: userId)),
              let json = try? AcademyJSON.jsonObject(data) else { return nil }
        let raw = AcademyJSON.string(AcademyJSON.objectPayload(json), "createDate")
        return raw.count >= 7 ? String(raw.prefix(7)) : nil
    }

    public static func checkInDates(userId: String, month: String) async -> [String] {
        guard let data = try? await AcademyJSON.request(.checkInMonth(userId: userId, monthDate: month + "-")),
              let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let rows = (json as? [[String: Any]]) ?? AcademyJSON.arrayPayload(json as? [String: Any] ?? [:])
        return rows.compactMap { $0["date"] as? String }
    }

    public static func checkInAllDates(userId: String) async -> [String]? {
        guard let data = try? await AcademyJSON.request(.checkInAll(userId: userId)),
              let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let rows = (json as? [[String: Any]]) ?? AcademyJSON.arrayPayload(json as? [String: Any] ?? [:])
        return rows.compactMap { $0["date"] as? String }
    }

    public static func checkInAllRecords(userId: String) async -> [CheckInRecord]? {
        guard let data = try? await AcademyJSON.request(.checkInAll(userId: userId)),
              let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let rows = (json as? [[String: Any]]) ?? AcademyJSON.arrayPayload(json as? [String: Any] ?? [:])
        return rows.compactMap { row -> CheckInRecord? in
            guard let date = row["date"] as? String else { return nil }
            return CheckInRecord(date: date, state: AcademyJSON.string(row, "state"))
        }
    }

    public static func groupsDailyStatus(userId: String, now: Date = Date()) async -> [GroupDailyStatus]? {
        guard !userId.isEmpty else { return [] }
        let date = AcademyJSON.dayKey(now)
        if let cached = GroupsDailyStatusCache.load(userId: userId, date: date, now: now) {
            return cached
        }
        guard let data = try? await AcademyJSON.request(.groupsDailyStatus(unionId: userId, date: date)),
              let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let rows = (json as? [[String: Any]]) ?? AcademyJSON.arrayPayload(json as? [String: Any] ?? [:])
        let groups = rows.compactMap { row -> GroupDailyStatus? in
            let groupId = AcademyJSON.string(row, "groupId")
            guard !groupId.isEmpty else { return nil }
            return GroupDailyStatus(
                groupId: groupId,
                groupName: AcademyJSON.string(row, "groupName"),
                isOwner: AcademyJSON.boolValue(row, "isOwner"),
                total: AcademyJSON.intValue(row, "total"),
                checkedIn: AcademyJSON.intValue(row, "checkedIn")
            )
        }
        GroupsDailyStatusCache.store(groups, userId: userId, date: date, now: now)
        return groups
    }

    public static func shanbenCirclePreviews(force: Bool = false, now: Date = Date()) async -> [CirclePreview]? {
        let userId = AuthManager.shared.unionid ?? ""
        guard !userId.isEmpty else { return [] }
        if !force, let cached = CirclePreviewCache.load(kind: "shanben", userId: userId, now: now) {
            return cached
        }
        guard let data = try? await AcademyJSON.request(.shanben(
            path: "get/shanben/circle",
            parameters: ["limit": 3, "before_created_at": 0, "before_id": ""]
        )),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              AcademyJSON.intValue(root, "code") == 200,
              let rows = root["data"] as? [[String: Any]] else {
            return nil
        }
        let posts = rows.prefix(3).compactMap { row -> CirclePreview? in
            let id = AcademyJSON.string(row, "id")
            guard !id.isEmpty else { return nil }
            let author = row["author"] as? [String: Any]
            let rawName = author.map { AcademyJSON.string($0, "name") }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let name = rawName.isEmpty ? "善友" : rawName
            let photos = row["photos"] as? [Any] ?? []
            let rawContent = AcademyJSON.string(row, "content").trimmingCharacters(in: .whitespacesAndNewlines)
            let content = rawContent.isEmpty
                ? (photos.isEmpty ? "分享了一条善行" : "分享了 \(photos.count) 张照片")
                : rawContent
            let createdAt = AcademyJSON.doubleValue(row, "created_at")
            return CirclePreview(
                id: id,
                name: name,
                timeLabel: AcademyJSON.relativeTimeLabel(createdAt, now: now),
                content: content
            )
        }
        CirclePreviewCache.store(posts, kind: "shanben", userId: userId, now: now)
        return posts
    }

    public static func checkInCirclePreviews(force: Bool = false, now: Date = Date()) async -> [CirclePreview]? {
        let userId = AuthManager.shared.unionid ?? ""
        guard !userId.isEmpty else { return [] }
        if !force, let cached = CirclePreviewCache.load(kind: "checkin", userId: userId, now: now) {
            return cached
        }
        let cal = Calendar(identifier: .gregorian)
        let today = AcademyJSON.dayKey(now)
        var collected: [CirclePreview] = []
        var people: [String: (name: String, open: Bool)] = [:]
        var lookups = 0

        for dayOffset in 0..<7 {
            if collected.count >= 3 { break }
            guard let targetDate = cal.date(byAdding: .day, value: -dayOffset, to: now) else { break }
            let dateStr = AcademyJSON.dayKey(targetDate)
            guard let data = try? await AcademyJSON.request(.checkInReportsByDate(date: dateStr)),
                  let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
                return collected.isEmpty ? nil : collected
            }
            var scanned = 0
            var budgetSpent = false
            for row in rows {
                if collected.count >= 3 || scanned >= 20 { break }
                let id = AcademyJSON.string(row, "id")
                let uid = AcademyJSON.string(row, "userId")
                guard !id.isEmpty, !uid.isEmpty else { continue }
                scanned += 1
                if people[uid] == nil {
                    if lookups >= 20 {
                        budgetSpent = true
                        break
                    }
                    lookups += 1
                    if let userData = try? await AcademyJSON.request(.checkInUser(id: uid)),
                       let user = (try? JSONSerialization.jsonObject(with: userData)) as? [String: Any] {
                        let nick = AcademyJSON.string(user, "nickname").trimmingCharacters(in: .whitespacesAndNewlines)
                        let fallback = AcademyJSON.string(user, "name").trimmingCharacters(in: .whitespacesAndNewlines)
                        let display = !nick.isEmpty ? nick : (!fallback.isEmpty ? fallback : "道友")
                        let isOpen = AcademyJSON.string(user, "open") == "1" || AcademyJSON.intValue(user, "open") == 1
                        people[uid] = (display, isOpen)
                    } else {
                        people[uid] = ("道友", false)
                    }
                }
                guard let person = people[uid], person.open else { continue }
                let share = AcademyJSON.string(row, "share").trimmingCharacters(in: .whitespacesAndNewlines)
                let note = AcademyJSON.string(row, "note").trimmingCharacters(in: .whitespacesAndNewlines)
                let content = !share.isEmpty ? share : (!note.isEmpty ? note : "完成了今日打卡")
                let reportDate = String(AcademyJSON.string(row, "date").prefix(10))
                let effectiveDate = reportDate.count == 10 ? reportDate : dateStr
                collected.append(CirclePreview(
                    id: id,
                    name: person.name,
                    timeLabel: AcademyJSON.checkInDateLabel(effectiveDate, today: today, now: now),
                    content: content,
                    date: effectiveDate
                ))
            }
            if budgetSpent { break }
        }
        CirclePreviewCache.store(collected, kind: "checkin", userId: userId, now: now)
        return collected
    }
}

private enum GroupsDailyStatusCache {
    private static let interval: TimeInterval = 5 * 60
    private static let lock = NSLock()
    private static var userId = ""
    private static var date = ""
    private static var fetchedAt: Date?
    private static var groups: [GroupDailyStatus]?

    static func load(userId: String, date: String, now: Date) -> [GroupDailyStatus]? {
        lock.lock()
        defer { lock.unlock() }
        guard self.userId == userId, self.date == date, let groups, let fetchedAt,
              now.timeIntervalSince(fetchedAt) < interval else { return nil }
        return groups
    }

    static func store(_ groups: [GroupDailyStatus], userId: String, date: String, now: Date) {
        lock.lock()
        defer { lock.unlock() }
        self.userId = userId
        self.date = date
        self.fetchedAt = now
        self.groups = groups
    }
}

private enum CirclePreviewCache {
    private static let interval: TimeInterval = 5 * 60
    private static let lock = NSLock()
    private static var entries: [String: (userId: String, fetchedAt: Date, posts: [CirclePreview])] = [:]

    static func load(kind: String, userId: String, now: Date) -> [CirclePreview]? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[kind], entry.userId == userId,
              now.timeIntervalSince(entry.fetchedAt) < interval else { return nil }
        return entry.posts
    }

    static func store(_ posts: [CirclePreview], kind: String, userId: String, now: Date) {
        lock.lock()
        defer { lock.unlock() }
        entries[kind] = (userId, now, posts)
    }
}
