import SwiftUI
import DesignSystem
import NetworkKit

/// 全屏挡住，不能关掉。用户只能去商店或 TestFlight 更新。
struct ForceUpgradeOverlay: View {
    @ObservedObject var center: ForceUpgradeCenter
    @State private var opening = false

    var body: some View {
        if let status = center.status, status.force {
            ZStack {
                HTZColor.page.ignoresSafeArea()
                VStack(spacing: 16) {
                    Text("需要更新")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(HTZColor.navTitle)
                    Text(status.message)
                        .font(.body)
                        .foregroundStyle(HTZColor.secondary)
                        .multilineTextAlignment(.center)
                    if !status.minVersion.isEmpty {
                        Text("当前 \(AppInfo.version)，需更新到 \(status.minVersion) 或更高")
                            .font(.footnote)
                            .foregroundStyle(HTZColor.hint)
                    } else if !status.minBuild.isEmpty {
                        Text("当前构建 \(AppInfo.build)，需更新到 \(status.minBuild) 或更高")
                            .font(.footnote)
                            .foregroundStyle(HTZColor.hint)
                    }
                    Button {
                        opening = true
                        Task {
                            await center.openUpdatePage()
                            opening = false
                        }
                    } label: {
                        Text(opening ? "正在打开…" : "去更新")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(HTZColor.cta)
                            .clipShape(Capsule())
                    }
                    .disabled(opening)
                    .padding(.top, 8)
                    if let hint = center.openFailedHint {
                        Text(hint)
                            .font(.footnote)
                            .foregroundStyle(HTZColor.hint)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(28)
                .frame(maxWidth: 360)
            }
            .accessibilityAddTraits(.isModal)
        }
    }
}
