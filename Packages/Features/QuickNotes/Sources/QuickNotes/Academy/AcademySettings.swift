import ComposableArchitecture
import Foundation

public extension SharedKey where Self == AppStorageKey<Bool>.Default {
    /// 每日打卡入口；和日课共用一个设置开关。
    static var checkInEnabled: Self {
        Self[.appStorage("ten_year_checkin_enabled"), default: true]
    }

    /// 日课 Tab；默认开。
    static var quickNotesEnabled: Self {
        Self[.appStorage("quick_notes_enabled"), default: true]
    }
}
