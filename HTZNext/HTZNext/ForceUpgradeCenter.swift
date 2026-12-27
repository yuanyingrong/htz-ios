import Combine
import Foundation
import NetworkKit
import UIKit

/// 启动和回到前台时检查是否必须升级。一旦拦住，复查失败也不会放行。
@MainActor
final class ForceUpgradeCenter: ObservableObject {
    static let shared = ForceUpgradeCenter()

    @Published private(set) var status: ForceUpgradeStatus?
    @Published private(set) var openFailedHint: String?

    var isBlocking: Bool { status?.force == true }

    private var checking = false

    func check() async {
        #if DEBUG
        if ProcessInfo.processInfo.environment["HTZ_FORCE_UPGRADE"] == "1" {
            status = ForceUpgradeStatus(
                force: true,
                enabled: true,
                minVersion: "9.9.9",
                message: ForceUpgradePolicy.defaultMessage,
                channel: HTZEdition.isStore ? "store" : "testflight"
            )
            return
        }
        #endif
        guard !checking else { return }
        checking = true
        defer { checking = false }
        do {
            let latest = try await ForceUpgradeAPI.check()
            status = latest.force ? latest : nil
            if latest.force { openFailedHint = nil }
        } catch {
            // 查不到就维持现状：从没拦住过就继续用，已经拦住就继续挡。
        }
    }

    func openUpdatePage() async {
        guard let status else { return }
        openFailedHint = nil
        let url = await ForceUpgradeAPI.resolveUpdateURL(
            preferred: status.updateURL,
            channel: status.channel
        )
        guard let url else {
            openFailedHint = HTZEdition.isStore
                ? "暂时打不开 App Store，请搜索「黄庭书院」更新"
                : "请打开 TestFlight 更新黄庭书院"
            return
        }
        let opened = await UIApplication.shared.open(url)
        if !opened {
            openFailedHint = HTZEdition.isStore
                ? "暂时打不开 App Store，请搜索「黄庭书院」更新"
                : "请打开 TestFlight 更新黄庭书院"
        }
    }
}
