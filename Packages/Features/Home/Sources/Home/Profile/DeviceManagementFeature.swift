import ComposableArchitecture
import DesignSystem
import NetworkKit
import SwiftUI

@Reducer
public struct DeviceManagementFeature {
    @ObservableState
    public struct State: Equatable {
        var list: DeviceSessionList?
        var isLoading = false
        var disconnecting: DeviceDisconnect?
        var loadError: String?
        var toast: String?
        var busy: Bool { isLoading || disconnecting != nil }
    }

    public enum Action: BindableAction, Equatable {
        case binding(BindingAction<State>)
        case refresh
        case loaded(DeviceSessionList)
        case loadFailed(String)
        case disconnectConfirmed(DeviceDisconnect)
        case disconnected(Int)
        case disconnectFailed(String)
        case disappeared
    }

    @Dependency(\.library) var library
    private enum Request { case devices }

    public var body: some ReducerOf<Self> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding:
                return .none

            case .refresh:
                guard !state.busy else { return .none }
                state.isLoading = true
                state.loadError = nil
                return .run { send in
                    do {
                        let list = try await library.deviceSessions()
                        await send(.loaded(list))
                    } catch {
                        await send(.loadFailed(Self.message(error, loading: true)))
                    }
                }
                .cancellable(id: Request.devices)

            case let .loaded(list):
                state.isLoading = false
                state.list = list
                return .none

            case let .loadFailed(message):
                state.isLoading = false
                state.list = nil
                state.loadError = message
                return .none

            case let .disconnectConfirmed(target):
                guard !state.busy, let list = state.list, list.allows(target) else { return .none }
                state.disconnecting = target
                state.toast = nil
                return .run { send in
                    do {
                        let count = try await library.disconnectDevice(target, list)
                        await send(.disconnected(count))
                    } catch {
                        await send(.disconnectFailed(Self.message(error, loading: false)))
                    }
                }
                .cancellable(id: Request.devices)

            case let .disconnected(count):
                guard let target = state.disconnecting else { return .none }
                state.disconnecting = nil
                state.list = nil
                state.toast = target == .others
                    ? (count == 0 ? "其他设备已下线" : "已下线 \(count) 台设备")
                    : "设备已下线"
                return .send(.refresh)

            case let .disconnectFailed(message):
                state.disconnecting = nil
                state.toast = message
                // 另一端可能已退出，或请求已生效但响应丢失。只重新查询，不重放下线请求。
                state.list = nil
                return .send(.refresh)

            case .disappeared:
                state = State()
                return .cancel(id: Request.devices)
            }
        }
    }

    static func message(_ error: Error, loading: Bool) -> String {
        switch error as? NetworkError {
        case .unauthorized: return "登录状态已变更，请重新登录"
        case .accessDenied where !loading: return "设备登录状态已变化，正在刷新列表"
        case .transport: return loading ? "网络连接失败，请检查网络后重试" : "未收到下线结果，正在刷新列表"
        default: return loading ? "无法加载登录设备，请稍后重试" : "无法确认下线结果，正在刷新列表"
        }
    }
}

extension LoginDeviceSession {
    private var platformName: String {
        let value = platform?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch value.lowercased() {
        case "ios": return "iOS"
        case "android": return "Android"
        case "harmony", "harmonyos": return "鸿蒙"
        case "mp-weixin", "weixin", "wechat": return "微信小程序"
        case "legacy": return ""
        default: return value
        }
    }

    var displayName: String {
        let name = deviceName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !name.isEmpty { return name }
        if !platformName.isEmpty { return platformName }
        return isCurrent ? "本机" : "其他设备"
    }

    var subtitle: String {
        let version = appVersion?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var parts: [String] = []
        if !platformName.isEmpty, platformName != displayName { parts.append(platformName) }
        if !version.isEmpty, version != "0" {
            parts.append(version.lowercased().hasPrefix("v") ? version : "v" + version)
        }
        return parts.joined(separator: " · ")
    }

    var lastActiveText: String? {
        guard let timestamp = lastActiveAt, timestamp > 0 else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "zh_CN")
        format.dateFormat = "yyyy-MM-dd HH:mm"
        return "最近活跃  " + format.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
    }

    var symbol: String {
        if platformName == "微信小程序" { return "message" }
        if displayName.localizedCaseInsensitiveContains("pad") { return "ipad" }
        return "iphone"
    }
}

struct DeviceManagementView: View {
    @Perception.Bindable var store: StoreOf<DeviceManagementFeature>
    @State private var confirmation: DeviceDisconnect?

    var body: some View {
        WithPerceptionTracking {
            let pending = confirmation
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let list = store.list, let current = list.current {
                        deviceCard(current, busy: store.busy)
                        if !list.others.isEmpty {
                            Text("其他登录设备（\(list.others.count)）")
                                .htzFont(14)
                                .foregroundColor(HTZColor.secondary)
                                .padding(.top, 6)
                            ForEach(list.others) { device in
                                WithPerceptionTracking {
                                    deviceCard(device, busy: store.busy)
                                }
                            }
                            Button {
                                confirmation = .others
                            } label: {
                                Text("下线其他设备")
                                    .htzFont(16, weight: .medium)
                                    .foregroundColor(HTZColor.danger)
                                    .frame(maxWidth: .infinity, minHeight: 50)
                                    .background(HTZColor.card, in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                            .disabled(store.busy)
                        }
                        Text(list.others.isEmpty ? "当前账号仅在本机登录。" : "下线后，该设备再次访问时需要重新登录。当前设备保持登录。")
                            .htzFont(13)
                            .foregroundColor(HTZColor.hint)
                            .padding(.horizontal, 4)
                    } else if store.isLoading {
                        ProgressView("正在加载登录设备")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 72)
                    } else {
                        VStack(spacing: 16) {
                            Image(systemName: "iphone.and.arrow.forward")
                                .font(.system(size: 32))
                            Text(store.loadError ?? "暂无登录设备").htzFont(15)
                            Button("重新加载") { store.send(.refresh) }
                                .htzFont(15)
                                .foregroundColor(HTZColor.statsAccent)
                                .frame(minHeight: 44)
                        }
                        .foregroundColor(HTZColor.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                    }
                }
                .padding(12)
            }
            .refreshable { await store.send(.refresh).finish() }
            .htzPage("设备管理") {
                if store.busy { ProgressView() }
            }
            .htzToast($store.toast)
            .htzConfirmSheet(
                isPresented: Binding(
                    get: { confirmation != nil },
                    set: { if !$0 { confirmation = nil } }
                ),
                title: pending == .others ? "下线其他设备" : "下线设备",
                message: message(for: pending),
                confirmTitle: "确认下线"
            ) {
                // 共用确认组件先关闭弹层，随后执行回调，使用本次展示时捕获的目标。
                if let pending { store.send(.disconnectConfirmed(pending)) }
            }
            .onAppear { if store.list == nil { store.send(.refresh) } }
            .onDisappear {
                confirmation = nil
                store.send(.disappeared)
            }
        }
    }

    private func message(for target: DeviceDisconnect?) -> String {
        switch target {
        case let .one(id):
            let name = store.list?.others.first { $0.id == id }?.displayName ?? "其他设备"
            return "确定下线「\(name)」吗？该设备再次访问时需要重新登录。"
        case .others:
            return "确定下线除当前设备外的所有设备吗？这些设备再次访问时需要重新登录。"
        case nil: return ""
        }
    }

    private func deviceCard(_ device: LoginDeviceSession, busy: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: device.symbol)
                .font(.system(size: 22))
                .foregroundColor(HTZColor.statsAccent)
                .frame(width: 42, height: 42)
                .background(HTZColor.statsTrack, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(device.displayName)
                    .htzFont(16, weight: .semibold)
                    .foregroundColor(HTZColor.navTitle)
                if !device.subtitle.isEmpty {
                    Text(device.subtitle).htzFont(14).foregroundColor(HTZColor.secondary)
                }
                if let active = device.lastActiveText {
                    Text(active).htzFont(13).foregroundColor(HTZColor.hint)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if device.isCurrent {
                Text("当前设备")
                    .htzFont(12, weight: .medium)
                    .foregroundColor(HTZColor.statsAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(HTZColor.statsTrack, in: Capsule())
                    .fixedSize()
            } else {
                Button { confirmation = .one(device.id) } label: {
                    Text("下线")
                        .htzFont(15)
                        .foregroundColor(HTZColor.danger)
                        .frame(minWidth: 48, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("下线\(device.displayName)")
                .disabled(busy)
            }
        }
        .padding(14)
        .background(HTZColor.card, in: RoundedRectangle(cornerRadius: 12))
    }
}
