import ComposableArchitecture

/// 首页快捷入口要打开的日课页面。和小组件链接分开，避免改到已有的 `QuickNotesLink`。
public enum HomeDailyShortcut: String, Equatable, Sendable {
    case checkIn
    case wait
    case practice
    case deed
}

/// 每日打卡页没有自己的状态，只是挂在日课的导航栈上，返回时回到日课根。
@Reducer
public struct CheckInFeature {
    @ObservableState
    public struct State: Equatable {
        public init() {}
    }

    public enum Action: Equatable {
        case appeared
    }

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { _, _ in .none }
    }
}
