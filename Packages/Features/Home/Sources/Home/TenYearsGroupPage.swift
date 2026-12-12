import ComposableArchitecture
import DesignSystem
import NetworkKit
import SwiftUI

/// 十年持志「我的团队」H5。与 `CheckInPage` 同一套 localStorage 身份注入。
struct TenYearsGroupPage: View {
    private static let lastUnionIdKey = "ten_year_last_union_id"

    @State private var profile: UserProfile?
    @State private var resetsSiteData = false
    @StateObject private var webBack = WebBackHost()
    @Environment(\.dismiss) private var dismiss
    @Dependency(\.library) private var library

    var body: some View {
        Group {
            if let profile {
                HTZWebPage(
                    title: "我的团队",
                    url: WebPage.tenYearsGroup,
                    localStorage: Self.storage(unionid: AuthManager.shared.unionid ?? "", profile: profile),
                    resetsSiteData: resetsSiteData,
                    includesPageChrome: false,
                    backBridge: webBack.bridge
                )
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task {
                        let loaded = (try? await library.profile()) ?? UserProfile()
                        resetsSiteData = Self.consumeAccountSwitch()
                        profile = loaded
                    }
            }
        }
        .htzPage("我的团队", onBack: {
            Task {
                if await webBack.bridge.handleBack() { return }
                dismiss()
            }
        })
    }

    private static func consumeAccountSwitch() -> Bool {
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
