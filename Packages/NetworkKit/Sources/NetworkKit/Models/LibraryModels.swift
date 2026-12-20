import Foundation

public struct MediaFileURLs: Equatable, Sendable {
    public var audioURL: URL?
    public var originalLyricURL: URL?
    public var explanationLyricURL: URL?
    public var expiresAt: Date?

    public init(audioURL: URL?, originalLyricURL: URL? = nil, explanationLyricURL: URL? = nil, expiresAt: Date? = nil) {
        self.audioURL = audioURL
        self.originalLyricURL = originalLyricURL
        self.explanationLyricURL = explanationLyricURL
        self.expiresAt = expiresAt
    }
}

public struct Recommendation: Equatable, Identifiable, Sendable {
    public var id: String { sutraId }
    public var sutraId: String
    public var name: String
    public var imageUrl: String?
    public var description: String

    public init(sutraId: String, name: String, imageUrl: String?, description: String) {
        self.sutraId = sutraId
        self.name = name
        self.imageUrl = imageUrl
        self.description = description
    }
}

public struct AlbumPurchase: Equatable, Sendable {
    public var isPaid: Bool
    public var isPurchased: Bool
    public var paidUrl: String?

    public init(isPaid: Bool, isPurchased: Bool, paidUrl: String?) {
        self.isPaid = isPaid
        self.isPurchased = isPurchased
        self.paidUrl = paidUrl
    }
}

public struct SearchHit: Equatable, Identifiable, Sendable {
    public var id: String
    /// 服务端条目 id（响应里的 `id`）。有值时结果行可「找相似」并做排除；没有则空串。
    public var itemId: String
    public var sutraTitle: String
    public var title: String
    public var time: String
    public var content: String
    public var lrcType: String

    public init(
        id: String,
        itemId: String = "",
        sutraTitle: String,
        title: String,
        time: String,
        content: String,
        lrcType: String
    ) {
        self.id = id
        self.itemId = itemId
        self.sutraTitle = sutraTitle
        self.title = title
        self.time = time
        self.content = content
        self.lrcType = lrcType
    }

    /// Seconds into the track where the matched lyric line starts (`mm:ss`, `mm:ss.xx` or `hh:mm:ss`).
    public var startSeconds: Double {
        let parts = time.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
            .split(separator: ":")
            .compactMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    /// 列表行唯一身份。`itemId` 只表示条目，同一集不同歌词时间必须能区分开。
    public static func rowID(
        itemId: String,
        time: String,
        lineNumber: String = "",
        index: Int,
        sutraTitle: String = "",
        title: String = ""
    ) -> String {
        if !itemId.isEmpty {
            return "\(itemId)|\(time)|\(lineNumber)|\(index)"
        }
        return "\(index)|\(sutraTitle)|\(title)|\(time)|\(lineNumber)"
    }

    /// 结果行展示用的时间：精确到秒，不要小数（`01:30.50` → `01:30`）。
    public var displayTime: String {
        let raw = time.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
        guard !raw.isEmpty else { return "" }
        return MediaTime.clock(Int(startSeconds))
    }
}

public struct FavoriteItem: Equatable, Identifiable, Sendable, Codable {
    public var id: String
    public var serverId: String
    public var sutraItemId: String
    public var sutraId: String
    public var title: String
    public var sutraName: String
    public var cover: String

    public init(id: String, serverId: String, sutraItemId: String, sutraId: String, title: String, sutraName: String, cover: String) {
        self.id = id
        self.serverId = serverId
        self.sutraItemId = sutraItemId
        self.sutraId = sutraId
        self.title = title
        self.sutraName = sutraName
        self.cover = cover
    }

    public var itemId: String { sutraItemId.isEmpty ? id : sutraItemId }
}

public struct ListenHistoryItem: Equatable, Identifiable, Sendable {
    public var id: String
    public var sutraItemId: String
    public var sutraId: String
    public var title: String
    public var sutraName: String
    public var cover: String
    public var lastPosition: Int
    /// When the entry was last written (server `created_at`, epoch seconds); 0 if unknown.
    public var createdAt: Int

    public init(id: String, sutraItemId: String, sutraId: String, title: String, sutraName: String, cover: String, lastPosition: Int, createdAt: Int = 0) {
        self.id = id
        self.sutraItemId = sutraItemId
        self.sutraId = sutraId
        self.title = title
        self.sutraName = sutraName
        self.cover = cover
        self.lastPosition = lastPosition
        self.createdAt = createdAt
    }

    public var itemId: String { sutraItemId.isEmpty ? id : sutraItemId }
    public var lastPositionSeconds: Int { MediaTime.positionSeconds(lastPosition) }
}

public struct NoticeItem: Equatable, Identifiable, Sendable {
    public var source: NoticeSource = .system
    public var destination: NoticeDestination?
    public var key: String { source.rawValue + ":" + id }
    public var id: String
    public var title: String
    public var message: String
    public var createdAt: String
    public var isRead: Bool

    public init(id: String, title: String, message: String, createdAt: String = "", isRead: Bool) {
        self.id = id
        self.title = title
        self.message = message
        self.createdAt = createdAt
        self.isRead = isRead
    }
}

public struct UserProfile: Equatable, Sendable {
    public var nickname: String
    public var avatar: String
    public var signature: String
    public var mobile: String
    public var unionid: String
    public var sex: Int
    public var province: String
    public var city: String

    public init(
        nickname: String = "",
        avatar: String = "",
        signature: String = "",
        mobile: String = "",
        unionid: String = "",
        sex: Int = 0,
        province: String = "",
        city: String = ""
    ) {
        self.nickname = nickname
        self.avatar = avatar
        self.signature = signature
        self.mobile = mobile
        self.unionid = unionid
        self.sex = sex
        self.province = province
        self.city = city
    }

    public var sexText: String {
        switch sex {
        case 1: return "男"
        case 2: return "女"
        default: return "未设置"
        }
    }

    public var region: String {
        [province, city].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// Raw study data from the personal server: per-day play time and completed lesson count.
public struct StudyRecord: Equatable, Sendable {
    public var durations: [String: Int]
    public var completedLessons: Int

    public init(durations: [String: Int] = [:], completedLessons: Int = 0) {
        self.durations = durations
        self.completedLessons = completedLessons
    }
}

/// 首页「我的团队」一行：十年持志 `getMyGroupsDailyStatus` 的当日完成概况。
public struct GroupDailyStatus: Equatable, Identifiable, Sendable {
    public var id: String { groupId }
    public var groupId: String
    public var groupName: String
    public var isOwner: Bool
    public var total: Int
    public var checkedIn: Int

    public init(
        groupId: String,
        groupName: String,
        isOwner: Bool = false,
        total: Int = 0,
        checkedIn: Int = 0
    ) {
        self.groupId = groupId
        self.groupName = groupName
        self.isOwner = isOwner
        self.total = total
        self.checkedIn = checkedIn
    }

    public var displayName: String {
        groupName.isEmpty ? groupId : groupName
    }
}

/// 首页「最新善本圈 / 最新打卡圈」单条预览。
public struct CirclePreview: Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var timeLabel: String
    public var content: String
    public var date: String

    public init(id: String, name: String, timeLabel: String, content: String, date: String = "") {
        self.id = id
        self.name = name
        self.timeLabel = timeLabel
        self.content = content
        self.date = date
    }
}

public enum MediaTime {
    /// Server positions and durations arrive in either milliseconds or seconds; values ≥ 100 000 are milliseconds.
    public static func seconds(_ value: Int) -> Int {
        value >= 100_000 ? value / 1000 : value
    }

    /// Listen-history positions: Android stores milliseconds, older iOS builds stored seconds.
    /// Values above 6 hours can only be milliseconds (no episode is that long), so they are divided;
    /// everything else is already seconds. Positions under 22 s written as milliseconds stay ambiguous.
    public static func positionSeconds(_ value: Int) -> Int {
        value > 21_600 ? value / 1000 : value
    }

    public static func clock(_ seconds: Int) -> String {
        guard seconds > 0 else { return "00:00" }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let remain = seconds % 60
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, remain)
        }
        return String(format: "%02d:%02d", minutes, remain)
    }

    public static func ossURL(_ path: String?) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        if path.hasPrefix("http://") || path.hasPrefix("https://") { return URL(string: path) }
        return URL(string: APIHost.sutraOSS + path)
    }
}
