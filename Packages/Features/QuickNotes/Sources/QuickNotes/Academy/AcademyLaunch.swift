import AcademyNetwork
import ComposableArchitecture
import DesignSystem
import Home
import NetworkKit
import QuickNotesCore
import SwiftUI

enum AcademyHomeRuntime {
    static let store = Store(initialState: AcademyHomeFeature.State()) {
        AcademyHomeFeature()
    }
}

extension QuickNotesApp {
    /// 内部包启动时挂上书院网络、首页卡片和通知。上架包不调用。
    @MainActor
    public static func installAcademy(onShortcut: @escaping (HomeShortcut) -> Void) {
        AcademyHooks.afterLogin = { unionid, nickname in
            await AcademyLibraryAPI.ensureCheckInProfile(unionid: unionid, nickname: nickname)
        }
        NoticeCatalog.sources = [.system, .checkIn, .shanben]
        NoticeCatalog.interactionSources = [.checkIn, .shanben]
        NoticeRouting.url = { AcademyNotice.destinationURL($0) }
        prepareDependencies {
            $0.noticeClient = .academyLive
        }
        HomeAcademySlot.cards = [
            HomeAcademyCard(id: "shortcuts", title: "快捷入口", icon: "square.grid.2x2", needsDailyCourse: true),
            HomeAcademyCard(id: "group", title: "我的团队", icon: "person.2", needsDailyCourse: true),
            HomeAcademyCard(id: "shanbenCircle", title: "最新善本圈", icon: "leaf", needsDailyCourse: false),
            HomeAcademyCard(id: "checkInCircle", title: "最新打卡圈", icon: "checkmark.seal", needsDailyCourse: true)
        ]
        HomeAcademySlot.showsDailyCourse = {
            @Shared(.quickNotesEnabled) var quickNotes
            return quickNotes
        }
        HomeAcademySlot.card = { item in
            AnyView(AcademyHomeCard(store: AcademyHomeRuntime.store, id: item.rawValue, onShortcut: onShortcut))
        }
        HomeAcademySlot.host = { content in
            AnyView(AcademyHomeHost(store: AcademyHomeRuntime.store, content: content))
        }
        HomeAcademySlot.settingsRows = { AnyView(AcademySettingsRows()) }
        HomeAcademySlot.fontScaleSubtitle = "打卡与善本页也会跟着变"
        HomeAcademySlot.restoreMessage = "恢复默认设置将重置播放模式、歌词字号、界面字号、打卡和同步开关，不会影响登录状态和已下载内容。确定要恢复吗？"
        HomeAcademySlot.deleteAccountMessage = "申请注销后，账号将在 7 天后删除。期间重新登录即可撤销注销。到期后将删除你的账号、个人资料、收藏、收听记录和善本内容，且无法恢复。确定要申请注销吗？"
        HomeAcademySlot.onRestoreDefaults = {
            @Shared(.checkInEnabled) var checkIn
            @Shared(.quickNotesEnabled) var quickNotes
            $checkIn.withLock { $0 = true }
            $quickNotes.withLock { $0 = true }
            CheckInSync.setEnabled(true, account: AuthManager.shared.unionid)
        }
        HTZWebView.makeAcademySession = { webView, entry, storage, excel in
            AcademyWebSession(webView: webView, entry: entry, localStorage: storage, allowsExcelExport: excel)
        }
        AcademyWebSession.onShanbenChanged = { token, dates in
            guard token == AuthManager.shared.token else { return }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
            formatter.dateFormat = "yyyy-MM-dd"
            let today = formatter.string(from: Date())
            for key in Set(dates) {
                guard let day = CheckInSync.date(fromKey: key), key <= today else { continue }
                CheckInSyncCenter.shared.kick(day: day, fields: [.deeds])
            }
        }
        NoticePages.interactionPage = { url, source, owner in
            AnyView(TenYearsGroupPage(interactionURL: url, source: source, owner: owner))
        }
        #if DEBUG
        APIHost.extraDebugEndpointRows = [
            .init(label: "打卡", value: AcademyHost.checkIn.absoluteString),
            .init(label: "打卡H5", value: AcademyWebPage.tenYears.absoluteString),
            .init(label: "善本H5", value: AcademyWebPage.shanben.absoluteString),
        ]
        #endif
    }
}
