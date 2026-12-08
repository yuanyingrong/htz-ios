import AppIntents
import SwiftUI
import WidgetKit

/// Control Center / lock-screen control: one tap records one 宽两秒.
@available(iOS 18.0, *)
struct WaitControl: ControlWidget {
    static let kind = "cn.org.htz.next.wait.control"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: AddWaitIntent()) {
                Label("宽两秒", systemImage: "hand.tap")
            }
        }
        .displayName("宽两秒")
        .description("记一次宽两秒。")
    }
}
