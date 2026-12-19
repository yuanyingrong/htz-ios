import Combine
import SwiftUI
import ComposableArchitecture
import Home
import DesignSystem
import NetworkKit
import PlayerFeature
import AuthFeature
import QuickNotes

/// 悬浮播放条只在首页、专辑两个 Tab 的根页面显示，其余（我的、任何子页面）都不显示。
/// It owns the `HTZChrome` subscription so a page appearing only re-evaluates this overlay.
private struct MiniPlayerOverlay: View {
    let store: StoreOf<PlayerFeature>
    let pathOpen: Bool
    let hidesChrome: Bool
    let selectedTab: Int
    @ObservedObject private var chrome = HTZChrome.shared

    var body: some View {
        WithPerceptionTracking {
            let inSubpage = chrome.isInSubpage || pathOpen
            if store.currentItem != nil, !inSubpage, !hidesChrome, selectedTab == 0 || selectedTab == 1 {
                NowPlayingBarView(store: store)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 64)
                    .transaction { $0.animation = nil }
            }
        }
    }
}

struct RootView: View {
    private let authStore = Store(initialState: AuthFeature.State()) {
        AuthFeature()
    }
    private let homeStore = Store(initialState: HomeFeature.State()) {
        HomeFeature()
    }
    private let albumStore = Store(initialState: AlbumsFeature.State()) {
        AlbumsFeature()
    }
    private let profileStore = Store(initialState: ProfileFeature.State()) {
        ProfileFeature()
    }
    private let quickNotesStore = Store(initialState: QuickNotesFeature.State()) {
        QuickNotesFeature()
    }
    private let playerStore = Store(initialState: PlayerFeature.State()) {
        PlayerFeature()
    }

    @State private var selectedTab = 0
    @Environment(\.scenePhase) private var scenePhase
    @Shared(.hidesBottomChrome) private var hidesChrome
    @Shared(.quickNotesEnabled) private var quickNotesEnabled
    @Shared(.checkInEnabled) private var checkInEnabled
    @Shared(.htzFontScale) private var fontScaleRaw

    private static let quickNotesTab = 3

    /// 日课 holds both the private notes and 每日打卡, so either switch brings the tab.
    private var showsQuickNotesTab: Bool { quickNotesEnabled || checkInEnabled }

    /// 日课 sits before 我的; its id stays 3 so the other tabs keep theirs.
    private var tabs: [TabConfig] {
        var tabs = [
            TabConfig(id: 0, title: "首页", icon: "house.fill"),
            TabConfig(id: 1, title: "专辑", icon: "square.stack.fill"),
        ]
        if showsQuickNotesTab {
            tabs.append(TabConfig(id: Self.quickNotesTab, title: "日课", icon: "sun.max.fill"))
        }
        tabs.append(TabConfig(id: 2, title: "我的", icon: "person.fill"))
        return tabs
    }

    /// 小组件的链接：切到日课，再打开对应页面。日课 Tab 没打开（系统设置里的「日课」开关）时就只是
    /// 打开 App，不替学员改设置。不认识的链接（包括微信的回调）一律不处理。
    private func openQuickNotesLink(_ url: URL) {
        guard let link = QuickNotesLink(url: url), showsQuickNotesTab else { return }
        selectedTab = Self.quickNotesTab
        quickNotesStore.send(.open(link))
    }

    private func syncQuickNotesFlags() {
        quickNotesStore.send(.flagsChanged(notes: quickNotesEnabled, checkIn: checkInEnabled))
        if !showsQuickNotesTab, selectedTab == Self.quickNotesTab { selectedTab = 0 }
    }

    var body: some View {
        WithPerceptionTracking {
            @ComposableArchitecture.Bindable var authStore = authStore
            @ComposableArchitecture.Bindable var playerStore = playerStore

            // 底栏画在每个 Tab 的根页面上，子页面盖住它。迷你播放条仍只在根页面显示。
            // `HTZChrome` (pages pushed outside a TCA path) is observed by `MiniPlayerOverlay`, not here:
            // observing it in this body re-ran the whole shell ~0.4s after every push, right as the
            // push animation ended, and the nav title row visibly hitched.
            let pathOpen = !homeStore.path.isEmpty || !albumStore.path.isEmpty || !profileStore.path.isEmpty || !quickNotesStore.path.isEmpty

            Group {
                if authStore.isLoggedIn {
                    CustomTabView(
                        selection: $selectedTab,
                        tabs: tabs,
                        tabBarHeight: HTZMetric.tabBarHeight,
                        selectedColor: HTZColor.title
                    ) { id in
                        WithPerceptionTracking {
                            switch id {
                            case 0:
                                HomeView(store: homeStore, onShowAlbums: { selectedTab = 1 })
                            case 1:
                                AlbumTabView(store: albumStore)
                            case Self.quickNotesTab:
                                QuickNotesView(store: quickNotesStore, interactionCount: profileStore.interactionCount) {
                                    selectedTab = 2
                                    profileStore.send(.interactionTapped(nil))
                                }
                            case 2:
                                ProfileView(store: profileStore) {
                                    authStore.send(.logout)
                                }
                            default:
                                Color.clear
                            }
                        }
                    }
                    .overlay(alignment: .bottom) {
                        MiniPlayerOverlay(
                            store: playerStore,
                            pathOpen: pathOpen,
                            hidesChrome: hidesChrome,
                            selectedTab: selectedTab
                        )
                    }
                    .onAppear {
                        syncQuickNotesFlags()
                        profileStore.send(.refreshNotices)
                        consumePendingInteraction()
                    }
                    .onReceive(InteractionAlerts.shared.$pending.compactMap { $0 }.receive(on: RunLoop.main)) { _ in
                        consumePendingInteraction()
                    }
                    .onChange(of: quickNotesEnabled) { _ in syncQuickNotesFlags() }
                    .onChange(of: checkInEnabled) { _ in syncQuickNotesFlags() }
                    .modifier(StudyStatsRefresh(selectedTab: selectedTab, isPlaying: playerStore.isPlaying, homeStore: homeStore))
                    .fullScreenCover(isPresented: $playerStore.showFullPlayer.sending(\.showFullPlayer)) {
                        FullPlayerView(store: playerStore)
                    }
                    .htzToast(Binding(
                        get: { playerStore.showFullPlayer ? nil : playerStore.toast },
                        set: { playerStore.send(.toastChanged($0)) }
                    ))
                    .ignoresSafeArea(.keyboard)
                    .environment(\.playerStore, playerStore)
                    .onAppear {
                        playerStore.send(.subscribeToPlayerState)
                        #if targetEnvironment(simulator)
                        if ProcessInfo.processInfo.arguments.contains("-HTZPlaySample") {
                            let url = SampleTone.write()
                            playerStore.send(.playQueue(tracks: [
                                QueueTrack(id: "sample", sutraId: "sample", title: "测试音", audioURL: url)
                            ], startIndex: 0, startPosition: 0))
                        }
                        #endif
                    }
                } else {
                    LoginView(store: authStore)
                }
            }
            #if DEBUG
            .safeAreaInset(edge: .top, spacing: 0) {
                DebugHostBanner()
            }
            #endif
            // Light-only app; blocks system Dark Mode from flashing white back chevrons.
            .preferredColorScheme(.light)
            .environment(\.htzFontScale, HTZFontScale.resolve(fontScaleRaw))
            // 善本 / 养气功课小组件点一下，用 htznext://quicknotes/… 打开对应的页面。
            .onOpenURL { openQuickNotesLink($0) }
            // The 宽两秒 widget cannot read the Keychain, so tell it who is signed in.
            .onAppear {
                authStore.send(.watchSession)
                QuickNotesApp.syncAccount()
                Task { await QuickNotesApp.rescheduleAlarms() }
            }
            .onChange(of: authStore.isLoggedIn) { loggedIn in
                if loggedIn {
                    consumePendingInteraction()
                } else {
                    playerStore.send(.sessionEnded)
                    InteractionAlerts.shared.reset()
                    profileStore.send(.noticeSessionEnded)
                }
                QuickNotesApp.syncAccount()
                // Alarms belong to the account: load the new account's, drop the old one's.
                Task { await QuickNotesApp.rescheduleAlarms() }
            }
            .onChange(of: scenePhase) { phase in
                guard phase == .active else { return }
                if authStore.isLoggedIn { profileStore.send(.refreshNotices) }
                QuickNotesApp.syncAccount()
                Task { await QuickNotesApp.rescheduleAlarms() }
            }
            // 闹钟响的时候，顶部出现「关闭」。
            .overlay(alignment: .top) { AlarmRingingOverlay() }
        }
    }

    private func consumePendingInteraction() {
        guard authStore.isLoggedIn, let key = InteractionAlerts.shared.consume() else { return }
        selectedTab = 2
        Task { @MainActor in
            // 等首帧 NavigationStack 挂载和 Tab 切换落稳再推页，避免冷启动时卡死导航栈。
            try? await Task.sleep(for: .milliseconds(250))
            guard authStore.isLoggedIn else { return }
            profileStore.send(.interactionTapped(key))
        }
    }
}

/// 所有 Tab 常驻内存，HomeView 的 onAppear 只触发一次；切回首页 / 暂停播放时刷新学习统计（含服务端），
/// 播放中每几秒按本机累计时长刷新（纯本地读取），否则回到首页看到的仍是启动时的旧数据。
private struct StudyStatsRefresh: ViewModifier {
    let selectedTab: Int
    let isPlaying: Bool
    let homeStore: StoreOf<HomeFeature>
    private let timer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    func body(content: Content) -> some View {
        content
            .onChange(of: selectedTab) { tab in
                if tab == 0 { homeStore.send(.refreshStudy) }
            }
            .onChange(of: isPlaying) { playing in
                if !playing, selectedTab == 0 { homeStore.send(.refreshStudy) }
            }
            .onReceive(timer) { _ in
                if selectedTab == 0, isPlaying { homeStore.send(.refreshStudyLocal) }
            }
    }
}

#Preview {
    RootView()
}

#if targetEnvironment(simulator)
private enum SampleTone {
    static func write() -> URL {
        let sampleRate = 44_100
        let seconds = 3
        let count = sampleRate * seconds
        var samples = Data(count: count * 2)
        samples.withUnsafeMutableBytes { raw in
            let ptr = raw.bindMemory(to: Int16.self)
            for index in 0..<count {
                let angle = 2 * Double.pi * 440 * Double(index) / Double(sampleRate)
                ptr[index] = Int16(sin(angle) * 8000)
            }
        }
        var data = Data()
        data.append(contentsOf: "RIFF".utf8)
        data.append(uint32(UInt32(36 + samples.count)))
        data.append(contentsOf: "WAVEfmt ".utf8)
        data.append(uint32(16))
        data.append(uint16(1))
        data.append(uint16(1))
        data.append(uint32(UInt32(sampleRate)))
        data.append(uint32(UInt32(sampleRate * 2)))
        data.append(uint16(2))
        data.append(uint16(16))
        data.append(contentsOf: "data".utf8)
        data.append(uint32(UInt32(samples.count)))
        data.append(samples)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("htz-sample.wav")
        try? data.write(to: url)
        return url
    }

    private static func uint16(_ value: UInt16) -> Data {
        var value = value.littleEndian
        return Data(bytes: &value, count: 2)
    }

    private static func uint32(_ value: UInt32) -> Data {
        var value = value.littleEndian
        return Data(bytes: &value, count: 4)
    }
}
#endif
