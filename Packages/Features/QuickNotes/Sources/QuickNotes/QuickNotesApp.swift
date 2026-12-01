@_exported import QuickNotesCore
import NetworkKit

public enum QuickNotesApp {
    /// Tells the widget extension who is signed in (it cannot read the app's Keychain).
    /// Call on launch, when the app becomes active, and when the login state changes.
    public static func syncAccount() {
        QuickNotesShared.setAccount(AuthManager.shared.unionid)
        installDeedCounts()
        // 小组件扩展自己往十年持志发，要连和 App 同一个后端。
        QuickNotesShared.setCheckInBaseURL(APIHost.checkIn)
        // The widgets may be showing an older count (a record deleted in the app, a new day, a new
        // stage), so refresh them whenever the app comes forward.
        QuickNotesShared.reloadWidgets()
        // 十年持志：之前没发成功的（包括小组件点一下宽两秒时没网的）补上。
        CheckInSyncCenter.shared.resume()
    }

    /// 善本在服务端：同步到十年持志时，App 里去服务端取那一天的条数（小组件里没有 token，不装）。
    /// 取不到（没登录、没网、服务端暂时不可用）返回 nil，那三项就不动。
    private static func installDeedCounts() {
        DeedCountsSource.install { day, _ in
            guard let token = AuthManager.shared.token, !token.isEmpty else { return nil }
            let tags = [DeedTags.houseworkTagID, DeedTags.familyTimeTagID]
            guard let counts = try? await ShanbenService().dayCounts(on: NoteCalendar.dayKey(day), tagIDs: tags) else {
                return nil
            }
            return DeedDayCounts(
                total: counts.total,
                housework: counts.byTag[DeedTags.houseworkTagID] ?? 0,
                familyTime: counts.byTag[DeedTags.familyTimeTagID] ?? 0
            )
        }
    }
}
