@_exported import QuickNotesCore
import NetworkKit

public enum QuickNotesApp {
    /// Tells the widget extension who is signed in (it cannot read the app's Keychain).
    /// Call on launch, when the app becomes active, and when the login state changes.
    public static func syncAccount() {
        QuickNotesShared.setAccount(AuthManager.shared.unionid)
        // The widgets may be showing an older count (a record deleted in the app, a new day, a new
        // stage), so refresh them whenever the app comes forward.
        QuickNotesShared.reloadWidgets()
        // 善本：回到前台、刚登录的时候，把没发出去的发出去，也把别处记的拉回来。
        DeedSyncCenter.shared.kick()
    }
}
