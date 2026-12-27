import ComposableArchitecture
import DesignSystem
import NetworkKit
import QuickNotesCore
import SwiftUI

struct AcademySettingsRows: View {
    @Shared(.checkInEnabled) private var checkInEnabled
    @Shared(.quickNotesEnabled) private var quickNotesEnabled
    @State private var syncEnabled = CheckInSync.isEnabled(account: AuthManager.shared.unionid)

    var body: some View {
        Group {
            HTZDivider()
            HTZSwitchRow(
                "日课",
                subtitle: "打开后，底栏会出现日课",
                isOn: Binding(
                    get: { quickNotesEnabled || checkInEnabled },
                    set: { enabled in
                        $quickNotesEnabled.withLock { $0 = enabled }
                        $checkInEnabled.withLock { $0 = enabled }
                    }
                )
            )
            HTZDivider()
            HTZSwitchRow(
                "同步到每日打卡",
                subtitle: "宽两秒、养气功课、善本会自动同步",
                isOn: Binding(
                    get: { syncEnabled },
                    set: { enabled in
                        let account = AuthManager.shared.unionid
                        if enabled, account == nil || account?.isEmpty == true {
                            syncEnabled = false
                            return
                        }
                        CheckInSync.setEnabled(enabled, account: account)
                        syncEnabled = CheckInSync.isEnabled(account: account)
                    }
                )
            )
        }
        .onAppear {
            syncEnabled = CheckInSync.isEnabled(account: AuthManager.shared.unionid)
        }
    }
}
