import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// What the app and its widget extension share: the App Group container (records live there so
/// both processes read and write the same files), and a few settings in the group's defaults.
///
/// The widget cannot read the app's Keychain token, so the app copies the signed-in account id here
/// (`setAccount`) on launch, on login and on logout.
public enum QuickNotesShared {
    public static let appGroupID = "group.cn.org.htz.next.HTZNext"

    private static let accountKey = "quicknotes.account"

    public static var groupContainer: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    public static var defaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    // MARK: Account

    /// The signed-in account as last reported by the app; `nil` when signed out.
    public static var account: String? {
        let id = defaults.string(forKey: accountKey) ?? ""
        return id.isEmpty ? nil : id
    }

    public static func setAccount(_ id: String?) {
        let value = id ?? ""
        guard defaults.string(forKey: accountKey) != value else { return }
        defaults.set(value, forKey: accountKey)
        reloadWidgets()
    }

    // MARK: 十年持志地址

    private static let checkInBaseKey = "quicknotes.checkin.base"
    private static let productionCheckInBase = URL(string: "http://app.htzchina.org:8081/")!

    /// 十年持志（8081）的地址。App 启动时把自己用的写进来（Debug 可能指到本机），小组件扩展读这个，
    /// 这样两边永远连同一个后端。没写过就是线上地址。
    public static var checkInBaseURL: URL {
        defaults.string(forKey: checkInBaseKey).flatMap(URL.init(string:)) ?? productionCheckInBase
    }

    public static func setCheckInBaseURL(_ url: URL) {
        guard defaults.string(forKey: checkInBaseKey) != url.absoluteString else { return }
        defaults.set(url.absoluteString, forKey: checkInBaseKey)
    }

    // MARK: Stage (宽两秒)

    public static func stage(for account: String?) -> WaitStage? {
        guard let key = stageKey(account) else { return nil }
        if let raw = defaults.string(forKey: key) { return WaitStage(rawValue: raw) }
        // Written to the standard defaults before the widget existed.
        return UserDefaults.standard.string(forKey: key).flatMap(WaitStage.init(rawValue:))
    }

    public static func setStage(_ stage: WaitStage, for account: String?) {
        guard let key = stageKey(account) else { return }
        defaults.set(stage.rawValue, forKey: key)
        // The widget's goal depends on the stage.
        reloadWidgets()
    }

    private static func stageKey(_ account: String?) -> String? {
        guard let account, !account.isEmpty else { return nil }
        return "quicknotes.wait.stage.\(account)"
    }

    // MARK: Records directory

    /// `…/QuickNotes` inside the App Group container, or the app's own Application Support when
    /// the group is not available (simulator builds without the entitlement, unit tests).
    /// Records written before the widget existed are copied over once.
    public static func recordsDirectory() -> URL? { resolvedDirectory }

    private static let resolvedDirectory: URL? = {
        let fileManager = FileManager.default
        let legacy = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("QuickNotes", isDirectory: true)
        guard let group = groupContainer?.appendingPathComponent("QuickNotes", isDirectory: true) else {
            return legacy
        }
        if let legacy,
           fileManager.fileExists(atPath: legacy.path),
           !fileManager.fileExists(atPath: group.path) {
            try? fileManager.copyItem(at: legacy, to: group)
        }
        try? fileManager.createDirectory(at: group, withIntermediateDirectories: true)
        return group
    }()

    // MARK: Widgets

    public static func reloadWidgets() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}
