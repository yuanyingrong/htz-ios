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
