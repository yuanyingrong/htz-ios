import ComposableArchitecture
import DesignSystem
import Foundation
import AcademyNetwork
import NetworkKit
import SwiftUI

/// 善本整个是 H5 页面（和十年持志在同一个站点里）：行事历、我的善本（记录、搜索、图片上传、每周小结）、
/// 善本圈都在里面。App 只负责打开它，并把登录要用的 `htz_token` 写进页面的 localStorage；
/// 页面自己拿它去调后端接口。记录都在服务端，App 本机不存善本。
///
/// 留在 App 里的只有两样：日课首页卡片上的今日 / 累计条数，和每日提醒（要用本地通知）。
public enum ShanbenWebPage: String, Equatable, Sendable {
    /// 行事历：打开就是今天，今天的安排和已记的善本在一屏里。
    case home

    var title: String { "善本" }

    var url: URL {
        switch self {
        case .home: return AcademyWebPage.shanben
        }
    }

    /// 要写进页面 localStorage 的东西。没登录就什么都不写，页面会提示「请在 App 里打开」。
    /// `htz_from_app` 让 H5 认出是 App 打开的，避免再跳到网页登录页。
    static func storage(token: String?) -> [String: String] {
        var values: [String: String] = [
            "htz_from_app": "1",
            "htz_font_scale": HTZFontScale.resolve(UserDefaults.standard.string(forKey: "htz_font_scale")).rawValue
        ]
        if let token, !token.isEmpty {
            values["htz_token"] = token
        }
        return values
    }
}

@Reducer
public struct ShanbenWebFeature {
    @ObservableState
    public struct State: Equatable {
        public var page: ShanbenWebPage
        public var reminder = ReminderSettingsFeature.State(module: .deed)
        public var showsReminder = false

        public init(page: ShanbenWebPage = .home) { self.page = page }
    }

    public enum Action: BindableAction, Equatable {
        case binding(BindingAction<State>)
        case reminderTapped
        case reminder(ReminderSettingsFeature.Action)
        case disappeared
    }

    public init() {}

    public var body: some ReducerOf<Self> {
        BindingReducer()
        Scope(state: \.reminder, action: \.reminder) { ReminderSettingsFeature() }
        Reduce { state, action in
            switch action {
            case .reminderTapped:
                state.showsReminder = true
                return .send(.reminder(.onAppear))

            case .disappeared:
                // 页面里可能记了、改了善本：回来之后让十年持志那边按服务端的条数补一次。
                CheckInSyncCenter.shared.kick(fields: [.deeds])
                return .none

            case .binding, .reminder:
                return .none
            }
        }
    }
}

public struct ShanbenWebView: View {
    private static let lastUnionIdKey = "shanben_h5_last_unionid"

    @Perception.Bindable var store: StoreOf<ShanbenWebFeature>
    @State private var resetsSiteData: Bool
    @StateObject private var webBack = ShanbenWebBackHost()
    @Environment(\.dismiss) private var dismiss

    public init(store: StoreOf<ShanbenWebFeature>) {
        self.store = store
        _resetsSiteData = State(initialValue: Self.consumeAccountSwitch())
    }

    public var body: some View {
        WithPerceptionTracking {
            Group {
                if let token = AuthManager.shared.token, !token.isEmpty {
                    HTZWebPage(
                        title: store.page.title,
                        url: store.page.url,
                        localStorage: ShanbenWebPage.storage(token: token),
                        resetsSiteData: resetsSiteData,
                        includesPageChrome: false,
                        backBridge: webBack.bridge
                    )
                } else {
                    Text("请先登录黄庭书院")
                        .htzFont(15)
                        .foregroundColor(HTZColor.hint)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .htzPage(store.page.title, onBack: {
                Task {
                    if await webBack.bridge.handleBack() { return }
                    dismiss()
                }
            }) {
                Button("提醒") { store.send(.reminderTapped) }
                    .htzFont(15)
                    .foregroundColor(HTZColor.title)
            }
            .onDisappear { store.send(.disappeared) }
            .sheet(isPresented: $store.showsReminder) {
                reminderSheet
            }
        }
    }

    private var reminderSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("善本提醒")
                .htzFont(17, weight: .semibold)
                .foregroundColor(HTZColor.title)
            Text(NoteModule.deed.reminderBody)
                .htzFont(13)
                .foregroundColor(HTZColor.secondary)
            ReminderSettingsView(store: store.scope(state: \.reminder, action: \.reminder))
                .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HTZColor.page.ignoresSafeArea())
        .presentationDetents([.height(280), .medium])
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

@MainActor
private final class ShanbenWebBackHost: ObservableObject {
    let bridge = HTZWebBackBridge()
}
