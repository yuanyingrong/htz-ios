@_exported import QuickNotesCore
import AcademyNetwork
import NetworkKit

public enum QuickNotesApp {
    /// Tells the widget extension who is signed in (it cannot read the app's Keychain).
    /// Call on launch, when the app becomes active, and when the login state changes.
    public static func syncAccount() {
        QuickNotesShared.setAccount(AuthManager.shared.unionid)
        installDeedCounts()
        // 小组件扩展自己往十年持志发，要连和 App 同一个后端。
        QuickNotesShared.setCheckInBaseURL(AcademyHost.checkIn)
        // The widgets may be showing an older count (a record deleted in the app, a new day, a new
        // stage), so refresh them whenever the app comes forward.
        QuickNotesShared.reloadWidgets()
        // Apple / 微信老账号可能还没十年持志档；回到前台补一次，避免同步因缺 templateId 失败。
        // 带上资料昵称（没有再退到登录缓存）；缺档时不再用空串落到「黄庭禅用户」盖掉打卡圈名字。
        if let unionid = AuthManager.shared.unionid, !unionid.isEmpty {
            Task {
                let nickname = (try? await LibraryAPI.profile())?.nickname ?? ""
                await AcademyLibraryAPI.ensureCheckInProfile(unionid: unionid, nickname: nickname)
            }
        }
        // 十年持志：之前没发成功的（包括小组件点一下宽两秒时没网的）补上。
        CheckInSyncCenter.shared.resume()
    }

    /// 善本在服务端：同步到十年持志时，App 里去服务端取那一天的条数（小组件里没有 token，不装）。
    /// 取不到（没登录、没网、服务端暂时不可用）返回 nil，「善本」这一项就不动。
    private static func installDeedCounts() {
        DeedCountsSource.install { day, account in
            guard AuthManager.shared.unionid == account else { return nil }
            guard let token = AuthManager.shared.token, !token.isEmpty else { return nil }
            guard let counts = try? await ShanbenService().dayCounts(on: NoteCalendar.dayKey(day)) else {
                return nil
            }
            guard AuthManager.shared.unionid == account else { return nil }
            return DeedDayCounts(total: counts.total)
        }
    }
}
