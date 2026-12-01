import ComposableArchitecture
import Foundation

public extension SharedKey where Self == AppStorageKey<Bool>.Default {
    /// 每日打卡 (十年持志) entry inside 日课; off by default like Android's `ten_year_checkin_enabled`.
    static var checkInEnabled: Self {
        Self[.appStorage("ten_year_checkin_enabled"), default: false]
    }
}

public extension SharedKey where Self == AppStorageKey<Bool>.Default {
    /// 日课 tab (善本 / 宽两秒 / 黄庭禅观察表); off by default until the modules are released.
    static var quickNotesEnabled: Self {
        Self[.appStorage("quick_notes_enabled"), default: false]
    }
}

public extension SharedKey where Self == AppStorageKey<Double>.Default {
    static var lyricFontSize: Self {
        Self[.appStorage("lyric_font_size"), default: 17]
    }
}

public extension SharedKey where Self == InMemoryKey<Bool>.Default {
    /// A pushed page that owns the bottom edge (e.g. a batch-edit bar) sets this so the app shell
    /// hides the tab bar and the mini player instead of covering that page's controls.
    static var hidesBottomChrome: Self {
        Self[.inMemory("hides_bottom_chrome"), default: false]
    }
}

public enum AppSettings {
    public static let lyricFontSizes: [Double] = [14, 15, 17, 19, 22, 25]

    /// Clears every user preference back to the shipped defaults (恢复默认设置).
    public static func restoreDefaults() {
        @Shared(.checkInEnabled) var checkIn
        @Shared(.quickNotesEnabled) var quickNotes
        @Shared(.lyricFontSize) var fontSize
        $checkIn.withLock { $0 = false }
        $quickNotes.withLock { $0 = false }
        $fontSize.withLock { $0 = 17 }
        PlayModeStore.current = .sequential
    }
}
