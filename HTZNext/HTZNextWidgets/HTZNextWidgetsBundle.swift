import SwiftUI
import WidgetKit

@main
struct HTZNextWidgetsBundle: WidgetBundle {
    var body: some Widget {
        WaitWidget()
        PracticeWidget()
        DeedWidget()
        if #available(iOS 18.0, *) {
            WaitControl()
        }
    }
}
