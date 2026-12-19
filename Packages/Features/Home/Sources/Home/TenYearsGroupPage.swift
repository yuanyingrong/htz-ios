import ComposableArchitecture
import DesignSystem
import NetworkKit
import SwiftUI

/// 十年持志「我的团队」H5。与 `CheckInPage` 同一套 localStorage 身份注入。
struct TenYearsGroupPage: View {
    var interactionURL: URL? = nil
    var source: NoticeSource = .system
    var owner: NoticeAccount? = nil

    private var title: String { interactionURL == nil ? "我的团队" : source.label }
    private var isShanben: Bool { source == .shanben }

    private func pageStorage(_ profile: UserProfile) -> [String: String] {
        if isShanben {
            return ["htz_token": AuthManager.shared.token ?? "", "htz_from_app": "1",
                    "htz_font_scale": HTZFontScale.resolve(UserDefaults.standard.string(forKey: "htz_font_scale")).rawValue]
        }
        return Self.storage(unionid: AuthManager.shared.unionid ?? "", profile: profile)
    }

    @State private var profile: UserProfile?
    @State private var resetsSiteData = false
    @StateObject private var webBack = WebBackHost()
    @Environment(\.dismiss) private var dismiss
    @Dependency(\.library) private var library

    var body: some View {
        Group {
            if let owner, owner != NoticeAccount.current {
                Text("账号已切换，请重新打开通知")
            } else if let profile {
                HTZWebPage(
                    title: title,
                    url: interactionURL ?? WebPage.tenYearsGroup,
                    localStorage: pageStorage(profile),
                    resetsSiteData: resetsSiteData,
                    includesPageChrome: false,
                    backBridge: webBack.bridge,
                    allowsExcelExport: !isShanben
                )
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task {
                        let loaded = isShanben ? UserProfile() : await loadProfile()
                        resetsSiteData = consumeAccountSwitch()
                        profile = loaded
                    }
            }
        }
        .htzPage(title, onBack: {
            Task {
                if await webBack.bridge.handleBack() { return }
                dismiss()
            }
        })
    }

    /// 资料只是给 H5 填昵称头像，页面本身靠 unionid。主服务慢或不通时最多等 3 秒，
    /// 不能让从通知点进来的页面一直停在转圈上。
    private func loadProfile() async -> UserProfile {
        let library = library
        return await withTaskGroup(of: UserProfile?.self) { group in
            group.addTask { try? await library.profile() }
            group.addTask {
                try? await Task.sleep(for: .seconds(3))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? UserProfile()
        }
    }

    private func consumeAccountSwitch() -> Bool {
        let lastUnionIdKey = isShanben ? "shanben_h5_last_unionid" : "ten_year_last_union_id"
        let unionid = AuthManager.shared.unionid ?? ""
        let defaults = UserDefaults.standard
        let switched = defaults.string(forKey: lastUnionIdKey) != unionid
        defaults.set(unionid, forKey: lastUnionIdKey)
        return switched
    }

    static func storage(unionid: String, profile: UserProfile) -> [String: String] {
        guard !unionid.isEmpty else { return [:] }
        return [
            "unionid": unionid,
            "htz_nickname": profile.nickname,
            "htz_headimgurl": profile.avatar,
            "htz_city": profile.city,
            "htz_province": profile.province,
            "htz_gender": profile.sex == 1 ? "1" : (profile.sex == 2 ? "2" : ""),
            "htz_font_scale": HTZFontScale.resolve(UserDefaults.standard.string(forKey: "htz_font_scale")).rawValue
        ]
    }
}

@MainActor
private final class WebBackHost: ObservableObject {
    let bridge = HTZWebBackBridge()
}
