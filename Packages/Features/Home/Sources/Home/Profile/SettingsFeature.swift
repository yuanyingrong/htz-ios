import ComposableArchitecture
import DesignSystem
import NetworkKit
import PlayerFeature
import SwiftUI

@Reducer
public struct SettingsFeature {
    @ObservableState
    public struct State: Equatable {
        public var isRestoreConfirmPresented = false
        public var isLogoutConfirmPresented = false
        public var isDeleteAccountConfirmPresented = false
        public var isDeletingAccount = false
        var deviceManagement = DeviceManagementFeature.State()
        public var helpHTML: String?
        public var toast: String?

        public init() {}
    }

    public enum Action: BindableAction, Equatable {
        case binding(BindingAction<State>)
        case onAppear
        case helpTapped
        case helpLoaded(String)
        case helpFailed
        case restoreConfirmed
        case logoutConfirmed
        case deleteAccountConfirmed
        case deleteAccountSucceeded
        case deleteAccountFailed(String)
        case deviceManagement(DeviceManagementFeature.Action)
        case delegate(Delegate)

        public enum Delegate: Equatable {
            case logout
        }
    }

    @Dependency(\.library) var library

    public init() {}

    public var body: some ReducerOf<Self> {
        BindingReducer()
        Scope(state: \.deviceManagement, action: \.deviceManagement) { DeviceManagementFeature() }
        Reduce { state, action in
            switch action {
            case .binding, .delegate, .deviceManagement:
                return .none

            case .onAppear:
                return .none

            case .helpTapped:
                return .run { send in
                    do {
                        await send(.helpLoaded(try await library.helpDocument()))
                    } catch {
                        await send(.helpFailed)
                    }
                }

            case let .helpLoaded(markdown):
                state.helpHTML = SimpleMarkdown.html(markdown)
                return .none

            case .helpFailed:
                state.toast = "帮助文档加载失败"
                return .none

            case .restoreConfirmed:
                AppSettings.restoreDefaults()
                HomeAcademySlot.onRestoreDefaults()
                state.toast = "已恢复默认设置"
                return .none

            case .logoutConfirmed:
                library.logoutCurrentDevice()
                return .send(.delegate(.logout))

            case .deleteAccountConfirmed:
                state.isDeleteAccountConfirmPresented = false
                state.isDeletingAccount = true
                return .run { send in
                    do {
                        try await LibraryAPI.deleteAccount()
                        await send(.deleteAccountSucceeded)
                    } catch {
                        await send(.deleteAccountFailed(Self.deleteErrorMessage(error)))
                    }
                }

            case .deleteAccountSucceeded:
                state.isDeletingAccount = false
                return .send(.delegate(.logout))

            case let .deleteAccountFailed(message):
                state.isDeletingAccount = false
                state.toast = message
                return .none
            }
        }
    }
}

extension SettingsFeature {
    static func deleteErrorMessage(_ error: Error) -> String {
        if case let NetworkError.apiError(message) = error, !message.isEmpty {
            return message
        }
        return "注销失败，请检查网络后重试"
    }
}

struct SettingsView: View {
    @Perception.Bindable var store: StoreOf<SettingsFeature>
    @Shared(.htzFontScale) private var fontScaleRaw
    @Shared(.skipLyricEdge) private var skipLyricEdge

    var body: some View {
        WithPerceptionTracking {
            ScrollView {
                VStack(spacing: 12) {
                    group {
                        fontScaleRow
                        if let academyRows = HomeAcademySlot.settingsRows {
                            academyRows()
                        }
                        HTZDivider()
                        HTZSwitchRow(
                            "跳过片头片尾",
                            subtitle: "有讲解字幕时自动跳过片头，末句结束后跳下一集",
                            isOn: Binding(
                                get: { skipLyricEdge },
                                set: { value in $skipLyricEdge.withLock { $0 = value } }
                            )
                        )
                    }
                    group {
                        HTZMenuRow(title: "版本号", value: "\(AppInfo.version)（\(AppInfo.build)）", showsChevron: false)
                        HTZDivider()
                        NavigationLink {
                            FeatureHelpView(store: store)
                        } label: { HTZMenuRow(title: "功能帮助") }
                            .buttonStyle(.plain)
                        HTZDivider()
                        NavigationLink {
                            HTZWebPage(title: "用户协议", url: StoreLegal.bundledHTML("StoreAgreement") ?? WebPage.agreement, scalesWithAppFont: true)
                        } label: { HTZMenuRow(title: "用户协议") }
                            .buttonStyle(.plain)
                        HTZDivider()
                        NavigationLink {
                            HTZWebPage(title: "隐私政策", url: StoreLegal.bundledHTML("StorePrivacy") ?? WebPage.privacy, scalesWithAppFont: true)
                        } label: { HTZMenuRow(title: "隐私政策") }
                            .buttonStyle(.plain)
                        HTZDivider()
                        Button { store.send(.binding(.set(\.isRestoreConfirmPresented, true))) } label: { HTZMenuRow(title: "恢复默认设置") }
                            .buttonStyle(.plain)
                        HTZDivider()
                        NavigationLink { AboutAcademyView() } label: { HTZMenuRow(title: "关于黄庭书院") }
                            .buttonStyle(.plain)
                        HTZDivider()
                        if AuthManager.shared.isLoggedIn {
                            NavigationLink {
                                DeviceManagementView(store: store.scope(state: \.deviceManagement, action: \.deviceManagement))
                            } label: { HTZMenuRow(title: "设备管理") }
                            .buttonStyle(.plain)
                            HTZDivider()
                        }
                        NavigationLink { AccountSecurityView(store: store) } label: { HTZMenuRow(title: "账号与安全") }
                            .buttonStyle(.plain)
                    }
                    group {
                        Button { store.send(.binding(.set(\.isLogoutConfirmPresented, true))) } label: {
                            Text("退出登录")
                                .htzFont(15)
                                .foregroundColor(HTZColor.danger)
                                .frame(maxWidth: .infinity)
                                .frame(height: 52)
                                .background(HTZColor.card)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(HTZSpacing.pageHorizontal)
            }
            .htzPage("系统设置")
            .htzToast($store.toast)
            .onAppear { store.send(.onAppear) }
            .htzConfirmSheet(
                isPresented: $store.isRestoreConfirmPresented,
                title: "提示",
                message: HomeAcademySlot.restoreMessage
            ) { store.send(.restoreConfirmed) }
            .htzConfirmSheet(
                isPresented: $store.isLogoutConfirmPresented,
                message: "确定要退出登录吗？登录后功能使用更精彩"
            ) { store.send(.logoutConfirmed) }
        }
    }

    private var fontScaleRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("字体大小")
                .htzFont(15)
                .foregroundColor(HTZColor.title)
            Text(HomeAcademySlot.fontScaleSubtitle)
                .htzFont(12)
                .foregroundColor(HTZColor.hint)
            HStack(spacing: 8) {
                ForEach(HTZFontScale.allCases, id: \.rawValue) { scale in
                    Button {
                        $fontScaleRaw.withLock { $0 = scale.rawValue }
                    } label: {
                        Text(scale.label)
                            .htzFont(13, weight: scale.rawValue == fontScaleRaw ? .semibold : .regular)
                            .foregroundColor(scale.rawValue == fontScaleRaw ? HTZColor.statsAccent : HTZColor.secondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 34)
                            .background(
                                RoundedRectangle(cornerRadius: 17)
                                    .fill(scale.rawValue == fontScaleRaw
                                          ? HTZColor.statsAccent.opacity(0.12)
                                          : HTZColor.page)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 17)
                                    .stroke(
                                        scale.rawValue == fontScaleRaw ? HTZColor.statsAccent : HTZColor.stroke,
                                        lineWidth: 1
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HTZColor.card)
    }

    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .clipShape(RoundedRectangle(cornerRadius: HTZRadius.card, style: .continuous))
    }
}

private struct AccountSecurityView: View {
    @Perception.Bindable var store: StoreOf<SettingsFeature>

    var body: some View {
        WithPerceptionTracking {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(spacing: 0) {
                        Button { store.send(.binding(.set(\.isDeleteAccountConfirmPresented, true))) } label: {
                            HTZMenuRow(title: "注销账号")
                        }
                        .buttonStyle(.plain)
                        .disabled(store.isDeletingAccount)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: HTZRadius.card, style: .continuous))

                    Text("申请注销后，账号将在 7 天后永久删除。期间重新登录即可撤销注销。")
                        .htzFont(13)
                        .foregroundColor(HTZColor.hint)
                        .padding(.horizontal, 4)
                }
                .padding(HTZSpacing.pageHorizontal)
            }
            .htzPage("账号与安全")
            .htzToast($store.toast)
            .htzConfirmSheet(
                isPresented: $store.isDeleteAccountConfirmPresented,
                title: "注销账号",
                message: HomeAcademySlot.deleteAccountMessage
            ) { store.send(.deleteAccountConfirmed) }
        }
    }
}

private struct FeatureHelpView: View {
    @Perception.Bindable var store: StoreOf<SettingsFeature>
    @State private var didFail = false

    var body: some View {
        WithPerceptionTracking {
            ZStack {
                if let html = store.helpHTML {
                    HTZWebPage(
                        title: "功能帮助",
                        content: .html(html, baseURL: WebPage.featureHelpAPI),
                        scalesWithAppFont: true
                    )
                } else if didFail {
                    VStack(spacing: 12) {
                        Text("帮助文档加载失败")
                            .htzFont(15)
                            .foregroundColor(HTZColor.secondary)
                        Button("重试") {
                            didFail = false
                            store.send(.helpTapped)
                        }
                        .htzFont(15, weight: .medium)
                        .foregroundColor(HTZColor.statsAccent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(HTZColor.page)
                    .htzPage("功能帮助")
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(HTZColor.page)
                        .htzPage("功能帮助")
                }
            }
            .task {
                if store.helpHTML == nil {
                    store.send(.helpTapped)
                }
            }
            .onChange(of: store.toast) { toast in
                if toast == "帮助文档加载失败", store.helpHTML == nil {
                    didFail = true
                }
            }
        }
    }
}

private struct AboutAcademyView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("书院初衷与愿景")
                    .htzFont(22, weight: .bold)
                    .foregroundColor(Color(hex: 0x292929))
                ForEach(paragraphs, id: \.self) { text in
                    Text(text)
                        .htzFont(16)
                        .foregroundColor(Color(hex: 0x555555))
                        .lineSpacing(6)
                }
                Link(destination: WebPage.academy) {
                    Text("内容参考黄庭禅官方网站「初衷与愿景」")
                        .htzFont(13)
                        .foregroundColor(HTZColor.hint)
                        .underline()
                }
            }
            .padding(20)
        }
        .background(Color.white)
        .htzPage("关于黄庭书院")
    }

    private let paragraphs = [
        "黄庭书院以传承圣贤安心立命之学为愿，致力于引导人们观察本心、认识本性，在日常生活中看见烦恼的来处，走向内心的安宁与自在。",
        "书院希望打造一处不拘宗派、平等探讨真理的学习之地。来到这里，不以派别相较，只共同探问本心本性与清静解脱之道。",
        "书院所开设的禅修课程称为“黄庭禅”，通过觉察身心当下的变化，学习在生活的喜怒哀乐中照见自己，逐步理解并安顿内心。"
    ]
}
