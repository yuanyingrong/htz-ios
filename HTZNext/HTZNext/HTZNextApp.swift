import Combine
import SwiftUI
import ComposableArchitecture
import DesignSystem
import Home
import NetworkKit
import AuthFeature
import PlayerFeature
#if !HTZ_STORE
import QuickNotes
import AcademyNetwork
#endif
import UserNotifications

/// 冷启动和未登录时先保留链接，等登录后的导航栈挂载再打开。
@MainActor
final class SharedAlbumInbox: ObservableObject {
    static let shared = SharedAlbumInbox()
    @Published var pending: SharedAlbumLink?

    func receive(_ url: URL?) -> Bool {
        guard let url, let link = SharedAlbumLink(url: url) else { return false }
        if pending != link { pending = link }
        return true
    }
}

#if !targetEnvironment(simulator)
/// Sends an episode link card through the WeChat SDK (chat / moments / favourites), like Android's `WXShareUtil`.
enum WeChatSharing {
    static func share(_ content: ShareContent, scene: WeChatScene) async -> Bool {
        let thumbnail = await thumbnailData(from: content.imageURL)
        return await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                let page = WXWebpageObject()
                page.webpageUrl = content.url.absoluteString
                let message = WXMediaMessage()
                message.title = content.title
                message.description = content.description
                message.thumbData = thumbnail
                message.mediaObject = page
                let request = SendMessageToWXReq()
                request.bText = false
                request.message = message
                switch scene {
                case .session: request.scene = Int32(WXSceneSession.rawValue)
                case .timeline: request.scene = Int32(WXSceneTimeline.rawValue)
                case .favorite: request.scene = Int32(WXSceneFavorite.rawValue)
                }
                WXApi.send(request) { continuation.resume(returning: $0) }
            }
        }
    }

    /// WeChat rejects thumbnails over 32 KB.
    private static func thumbnailData(from url: URL?) async -> Data? {
        guard let url, let (data, _) = try? await URLSession.shared.data(from: url), let image = UIImage(data: data) else { return nil }
        let side: CGFloat = 150
        let scale = min(1, side / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let resized = UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        for quality in stride(from: 0.8, through: 0.2, by: -0.2) {
            if let jpeg = resized.jpegData(compressionQuality: quality), jpeg.count <= 32 * 1024 { return jpeg }
        }
        return nil
    }
}
#endif

class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey : Any]? = nil
    ) -> Bool {
        // Alarms ring through the app while it is open; the system banner is not shown for them.
        UNUserNotificationCenter.current().delegate = self

        #if HTZ_STORE
        // 上架包覆盖安装内部包时，清掉内部包留下的日课提醒，保留用户数据。
        let prefixes = ["htz.alarm.", "htz.timer.", "htz.quicknotes."]
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            let ids = requests.map(\.identifier).filter { id in prefixes.contains { id.hasPrefix($0) } }
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
        }
        center.getDeliveredNotifications { notifications in
            let ids = notifications.map(\.request.identifier).filter { id in prefixes.contains { id.hasPrefix($0) } }
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
        }
        #endif

        #if !HTZ_STORE
        // 闹钟关联了专辑音频时，由 App 壳拉取该专辑曲目并交给播放器播放。
        AlarmRinger.shared.onPlayAudio = { audio in
            Task {
                do {
                    let items = try await LibraryAPI.items(sutraId: audio.albumId)
                    let cover = await LibraryAPI.coverURL(sutraId: audio.albumId).flatMap(URL.init(string:))
                    let tracks = items.map { item in
                        QueueTrack(
                            id: item.id,
                            sutraId: audio.albumId,
                            title: item.title ?? audio.itemTitle,
                            artist: audio.albumTitle.isEmpty ? nil : audio.albumTitle,
                            imageUrl: cover,
                            duration: item.duration
                        )
                    }
                    let startIndex = tracks.firstIndex(where: { $0.id == audio.itemId }) ?? 0
                    if !tracks.isEmpty {
                        PlayerRelay.shared.play(tracks: tracks, startIndex: startIndex, presentPlayer: true)
                    } else {
                        let fallback = QueueTrack(
                            id: audio.itemId,
                            sutraId: audio.albumId,
                            title: audio.itemTitle,
                            artist: audio.albumTitle.isEmpty ? nil : audio.albumTitle,
                            imageUrl: cover
                        )
                        PlayerRelay.shared.play(tracks: [fallback], startIndex: 0, presentPlayer: true)
                    }
                } catch {
                    let fallback = QueueTrack(
                        id: audio.itemId,
                        sutraId: audio.albumId,
                        title: audio.itemTitle,
                        artist: audio.albumTitle.isEmpty ? nil : audio.albumTitle
                    )
                    PlayerRelay.shared.play(tracks: [fallback], startIndex: 0, presentPlayer: true)
                }
            }
        }
        #endif

        // Register WeChat SDK
        #if !targetEnvironment(simulator)
        WXApi.registerApp("wx411fef9024bd3b5b", universalLink: "https://htzclass.com/next/")
        #endif
        
        // Inject real WeChatClient implementation into TCA dependencies
        #if !targetEnvironment(simulator)
        let sendAuthRequestClosure: @Sendable () async throws -> Bool = { () async throws -> Bool in
            return await withCheckedContinuation { continuation in
                DispatchQueue.main.async {
                    let req = SendAuthReq()
                    req.scope = "snsapi_userinfo"
                    req.state = "htz_oauth"
                    req.openID = "wx411fef9024bd3b5b"
                    WXApi.send(req) { success in
                        continuation.resume(returning: success)
                    }
                }
            }
        }
        #endif
        
        prepareDependencies {
            #if !HTZ_STORE
            $0.noticeClient = .academyLive
            // 日课 does not know about the player: tell it how long the student listened today.
            $0.listenTime = ListenTimeClient(
                todayMinutes: {
                    // 经典学习不计助眠专辑；首页学习统计仍用 totals()。
                    (StudyTimeTracker.shared.classicTotals()[NoteCalendar.dayKey(Date())] ?? 0) / 60_000
                },
                todayAlbumNames: {
                    StudyTimeTracker.shared.albumNames()
                }
            )
            #endif
            #if !targetEnvironment(simulator)
            $0.weChatClient = WeChatClient(
                isInstalled: { WXApi.isWXAppInstalled() },
                sendAuthRequest: sendAuthRequestClosure
            )
            $0.shareClient = ShareClient(
                isWeChatInstalled: { WXApi.isWXAppInstalled() },
                shareToWeChat: { content, scene in await WeChatSharing.share(content, scene: scene) }
            )
            #else
            // In simulator, we fall back to a mock that simulates successful auth code returning after 1s
            $0.weChatClient = WeChatClient(
                isInstalled: { true },
                sendAuthRequest: {
                    Task {
                        try? await Task.sleep(for: .seconds(1))
                        NotificationCenter.default.post(
                            name: NSNotification.Name("WeChatAuthCodeNotification"),
                            object: nil,
                            userInfo: ["code": "mock_auth_code_from_simulator"]
                        )
                    }
                    return true
                }
            )
            #endif
        }
        
        return true
    }

    // MARK: Notifications

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        nonisolated(unsafe) let userInfo = notification.request.content.userInfo
        let identifier = notification.request.identifier
        Task { @MainActor in
            if InteractionAlerts.isInteraction(identifier) {
                let options: UNNotificationPresentationOptions =
                    (userInfo["account"] as? String) == NoticeAccount.current?.key ? [.banner, .list] : []
                completionHandler(options)
                return
            }
            #if !HTZ_STORE
            QuickNotesApp.handleForegroundNotification(userInfo: userInfo)
            #endif
            completionHandler([])
            #if !HTZ_STORE
            // One alarm just went off, so there is room for another: top the schedule up.
            await QuickNotesApp.rescheduleAlarms()
            #endif
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        nonisolated(unsafe) let userInfo = response.notification.request.content.userInfo
        let identifier = response.notification.request.identifier
        Task { @MainActor in
            if InteractionAlerts.isInteraction(identifier) {
                InteractionAlerts.shared.receive(userInfo)
                completionHandler()
                return
            }
            #if !HTZ_STORE
            QuickNotesApp.handleNotificationTap(userInfo: userInfo)
            #endif
            completionHandler()
            #if !HTZ_STORE
            await QuickNotesApp.rescheduleAlarms()
            #endif
        }
    }

    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        if identifier == "cn.org.htz.next.downloads" {
            DownloadCenter.shared.reconnect(completion: completionHandler)
        }
    }
    
    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey : Any] = [:]) -> Bool {
        if SharedAlbumInbox.shared.receive(url) { return true }
        #if !targetEnvironment(simulator)
        return WXApi.handleOpen(url, delegate: self)
        #else
        return false
        #endif
    }
    
    func application(_ application: UIApplication, continue userActivity: NSUserActivity, restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void) -> Bool {
        if SharedAlbumInbox.shared.receive(userActivity.webpageURL) { return true }
        #if !targetEnvironment(simulator)
        return WXApi.handleOpenUniversalLink(userActivity, delegate: self)
        #else
        return false
        #endif
    }
}

#if !targetEnvironment(simulator)
extension AppDelegate: WXApiDelegate {
    func onReq(_ req: BaseReq) {}
    
    func onResp(_ resp: BaseResp) {
        if let authResp = resp as? SendAuthResp {
            if authResp.errCode == 0, let code = authResp.code {
                NotificationCenter.default.post(
                    name: NSNotification.Name("WeChatAuthCodeNotification"),
                    object: nil,
                    userInfo: ["code": code]
                )
            } else {
                let errorMsg = authResp.errStr ?? "微信登录失败"
                NotificationCenter.default.post(
                    name: NSNotification.Name("WeChatAuthCodeNotification"),
                    object: nil,
                    userInfo: ["error": errorMsg]
                )
            }
        }
    }
}
#endif

@main
struct HTZApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    
    init() {
        HTZNavigationChrome.apply()
        #if !HTZ_STORE
        QuickNotesApp.installAcademy { shortcut in
            NotificationCenter.default.post(name: .htzHomeShortcut, object: shortcut)
        }
        #endif
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-HTZTestAccount") {
            AuthManager.shared.setupTestAccount()
        }
        #endif
    }
    
    var body: some Scene {
        WindowGroup {
            RootView()
                .onOpenURL { url in
                    guard !SharedAlbumInbox.shared.receive(url) else { return }
                    // 小组件的链接由 RootView 处理，不交给微信 SDK。
                    #if !HTZ_STORE
                    guard QuickNotesLink(url: url) == nil else { return }
                    #endif
                    #if !targetEnvironment(simulator)
                    _ = WXApi.handleOpen(url, delegate: appDelegate)
                    #endif
                }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { userActivity in
                    guard !SharedAlbumInbox.shared.receive(userActivity.webpageURL) else { return }
                    #if !targetEnvironment(simulator)
                    _ = WXApi.handleOpenUniversalLink(userActivity, delegate: appDelegate)
                    #endif
                }
        }
    }
}
