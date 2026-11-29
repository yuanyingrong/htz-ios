import ComposableArchitecture
import DesignSystem
import Foundation
import NetworkKit
import SwiftUI

/// 善本圈和纸质善本是 H5 页面（和十年持志在同一个站点里）。App 只负责打开它，
/// 并把登录要用的 `htz_token` 写进页面的 localStorage；页面自己拿它去调后端接口。
public enum ShanbenWebPage: String, Equatable, Sendable {
    case circle
    case paper

    var title: String {
        switch self {
        case .circle: return "善本圈"
        case .paper: return "纸质善本"
        }
    }

    var url: URL {
        switch self {
        case .circle: return WebPage.shanbenCircle
        case .paper: return WebPage.shanbenPaper
        }
    }

    /// 要写进页面 localStorage 的东西。没登录就什么都不写，页面会提示「请在 App 里打开」。
    static func storage(token: String?) -> [String: String] {
        guard let token, !token.isEmpty else { return [:] }
        return ["htz_token": token]
    }
}

@Reducer
public struct ShanbenWebFeature {
    @ObservableState
    public struct State: Equatable {
        public var page: ShanbenWebPage
        public init(page: ShanbenWebPage) { self.page = page }
    }

    public enum Action: Equatable {}

    public init() {}

    public var body: some ReducerOf<Self> {
        EmptyReducer()
    }
}

public struct ShanbenWebView: View {
    private static let lastUnionIdKey = "shanben_h5_last_unionid"

    let store: StoreOf<ShanbenWebFeature>
    @State private var resetsSiteData: Bool

    public init(store: StoreOf<ShanbenWebFeature>) {
        self.store = store
        _resetsSiteData = State(initialValue: Self.consumeAccountSwitch())
    }

    public var body: some View {
        WithPerceptionTracking {
            if let token = AuthManager.shared.token, !token.isEmpty {
                HTZWebPage(
                    title: store.page.title,
                    url: store.page.url,
                    localStorage: ShanbenWebPage.storage(token: token),
                    resetsSiteData: resetsSiteData
                )
            } else {
                Text("请先登录黄庭书院")
                    .font(.system(size: 15))
                    .foregroundColor(HTZColor.hint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .htzPage(store.page.title)
            }
        }
    }

    /// 换了账号（或退出又登录）之后，页面里缓存的上一个账号的东西要清掉，不然会串号。
    private static func consumeAccountSwitch() -> Bool {
        let unionid = AuthManager.shared.unionid ?? ""
        let defaults = UserDefaults.standard
        let switched = defaults.string(forKey: lastUnionIdKey) != unionid
        defaults.set(unionid, forKey: lastUnionIdKey)
        return switched
    }
}
