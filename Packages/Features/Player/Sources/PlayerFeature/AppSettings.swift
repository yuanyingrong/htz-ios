import ComposableArchitecture
import DesignSystem
import Foundation

public extension SharedKey where Self == AppStorageKey<Bool>.Default {
    /// 每日打卡 (十年持志) entry inside 日课; same default as the 日课 tab (one settings switch).
    static var checkInEnabled: Self {
        Self[.appStorage("ten_year_checkin_enabled"), default: true]
    }
}

public extension SharedKey where Self == AppStorageKey<Bool>.Default {
    /// 日课 tab (养气功课 / 善本 / 宽两秒 / 观察表 / 打卡); on by default so the hub is visible.
    static var quickNotesEnabled: Self {
        Self[.appStorage("quick_notes_enabled"), default: true]
    }
}

public extension SharedKey where Self == AppStorageKey<Double>.Default {
    static var lyricFontSize: Self {
        Self[.appStorage("lyric_font_size"), default: 17]
    }
}

public extension SharedKey where Self == AppStorageKey<String>.Default {
    /// 应用内字号三档：`standard` / `large` / `xlarge`（与 H5 `htz_font_scale` 一致）。
    static var htzFontScale: Self {
        Self[.appStorage("htz_font_scale"), default: HTZFontScale.standard.rawValue]
    }
}

public extension SharedKey where Self == AppStorageKey<Bool>.Default {
    /// 有讲解字幕时跳过片头，并在末句有可靠结束时间时跳过片尾（默认关闭，对齐 Android）。
    static var skipLyricEdge: Self {
        Self[.appStorage("skip_lyric_edge"), default: false]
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
        @Shared(.htzFontScale) var textScale
        @Shared(.skipLyricEdge) var skipEdge
        $checkIn.withLock { $0 = true }
        $quickNotes.withLock { $0 = true }
        $fontSize.withLock { $0 = 17 }
        $textScale.withLock { $0 = HTZFontScale.standard.rawValue }
        $skipEdge.withLock { $0 = false }
        PlayModeStore.current = .sequential
    }

    public static var currentFontScale: HTZFontScale {
        @Shared(.htzFontScale) var raw
        return HTZFontScale.resolve(raw)
    }
}
