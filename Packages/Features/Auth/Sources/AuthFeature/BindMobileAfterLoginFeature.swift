import ComposableArchitecture
import DesignSystem
import NetworkKit
import SwiftUI

/// 微信 / Apple 登录后未绑定手机号时的引导页。
/// 微信：`allowSkip=false`，必须绑定才能进主界面。
/// Apple：`allowSkip=true`，可跳过（App Store 4.8）。
@Reducer
public struct BindMobileAfterLoginFeature {
    @ObservableState
    public struct State: Equatable {
        public var loginModel: LoginModel
        public var allowSkip: Bool
        public var phone = ""
        public var code = ""
        public var countdown = 0
        public var isSending = false
        public var isSubmitting = false
        public var message: String?

        public init(loginModel: LoginModel, allowSkip: Bool) {
            self.loginModel = loginModel
            self.allowSkip = allowSkip
        }

        public var isPhoneValid: Bool {
            phone.count == 11 && phone.hasPrefix("1") && phone.allSatisfy(\.isNumber)
        }

        public var canSubmit: Bool {
            isPhoneValid && !code.trimmingCharacters(in: .whitespaces).isEmpty && !isSubmitting
        }
    }

    public enum Action: BindableAction, Equatable {
        case binding(BindingAction<State>)
        case sendCodeTapped
        case codeSent
        case tick
        case submitTapped
        case skipTapped
        case cancelTapped
        case bound(LoginModel)
        case failed(String)
        case delegate(Delegate)

        public enum Delegate: Equatable {
            case bound(LoginModel)
            case skipped(LoginModel)
            case cancelled
        }
    }

    private enum CancelID { case timer }

    @Dependency(\.library) var library
    @Dependency(\.continuousClock) var clock

    public init() {}

    public var body: some ReducerOf<Self> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding:
                state.message = nil
                return .none

            case .sendCodeTapped:
                guard state.isPhoneValid else {
                    state.message = "请输入正确的手机号"
                    return .none
                }
                guard state.countdown == 0, !state.isSending else { return .none }
                state.isSending = true
                let phone = state.phone
                return .run { send in
                    do {
                        try await library.sendSms(phone)
                        await send(.codeSent)
                    } catch let NetworkError.apiError(message) {
                        await send(.failed("验证码发送失败：\(message)"))
                    } catch {
                        #if DEBUG
                        await send(.failed("验证码发送失败：\(error.localizedDescription)"))
                        #else
                        await send(.failed("验证码发送失败，请检查网络"))
                        #endif
                    }
                }

            case .codeSent:
                state.isSending = false
                state.countdown = 60
                state.message = "验证码已发送"
                return .run { send in
                    for _ in 0..<60 {
                        try await clock.sleep(for: .seconds(1))
                        await send(.tick)
                    }
                }
                .cancellable(id: CancelID.timer, cancelInFlight: true)

            case .tick:
                if state.countdown > 0 { state.countdown -= 1 }
                return .none

            case .submitTapped:
                guard state.canSubmit else { return .none }
                state.isSubmitting = true
                state.message = nil
                let phone = state.phone
                let token = state.loginModel.token
                let code = state.code.trimmingCharacters(in: .whitespaces)
                return .run { send in
                    do {
                        let unified = try await LibraryAPI.bindMobileUnified(telephone: phone, code: code, token: token)
                        AuthManager.shared.notifyLibraryShouldRefresh()
                        await send(.bound(unified))
                    } catch let NetworkError.apiError(message) {
                        await send(.failed(message))
                    } catch {
                        await send(.failed("绑定失败，请检查验证码"))
                    }
                }

            case let .bound(model):
                state.isSubmitting = false
                return .merge(.cancel(id: CancelID.timer), .send(.delegate(.bound(model))))

            case .skipTapped:
                guard state.allowSkip else { return .none }
                return .merge(.cancel(id: CancelID.timer), .send(.delegate(.skipped(state.loginModel))))

            case .cancelTapped:
                return .merge(.cancel(id: CancelID.timer), .send(.delegate(.cancelled)))

            case let .failed(message):
                state.isSending = false
                state.isSubmitting = false
                state.message = message
                return .none

            case .delegate:
                return .none
            }
        }
    }
}

struct BindMobileAfterLoginView: View {
    @Perception.Bindable var store: StoreOf<BindMobileAfterLoginFeature>

    var body: some View {
        WithPerceptionTracking {
            NavigationStack {
                VStack(spacing: 20) {
                    Text(store.allowSkip
                         ? "绑定手机号后，微信、Apple 与手机号将统一为同一个账号；若该手机号已绑定老账号，将自动关联原有数据。"
                         : "微信登录需要绑定手机号后才能使用。绑定后与手机号统一为同一个账号；若该手机号已绑定老账号，将自动关联原有数据。")
                        .htzFont(13)
                        .foregroundStyle(Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(spacing: 0) {
                        HStack {
                            Text("+86")
                                .htzFont(15)
                                .foregroundStyle(Color.secondary)
                            TextField("请输入手机号", text: $store.phone)
                                .keyboardType(.numberPad)
                                .htzFont(15)
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 52)

                        Divider().padding(.leading, 16)

                        HStack {
                            TextField("请输入验证码", text: $store.code)
                                .keyboardType(.numberPad)
                                .htzFont(15)
                            Button {
                                store.send(.sendCodeTapped)
                            } label: {
                                Text(store.countdown > 0 ? "\(store.countdown)s" : "获取验证码")
                                    .htzFont(14)
                                    .foregroundStyle(store.countdown > 0 || !store.isPhoneValid ? Color.secondary : HTZColor.orange)
                            }
                            .disabled(store.countdown > 0 || !store.isPhoneValid || store.isSending)
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 52)
                    }
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 12))

                    Button {
                        store.send(.submitTapped)
                    } label: {
                        HStack(spacing: 8) {
                            if store.isSubmitting {
                                ProgressView().tint(.white)
                            }
                            Text("绑定并进入")
                                .htzFont(16, weight: .semibold)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(
                            store.canSubmit ? HTZColor.orange : HTZColor.orange.opacity(0.4),
                            in: Capsule()
                        )
                    }
                    .disabled(!store.canSubmit)

                    if store.allowSkip {
                        Button("暂不绑定，先跳过") {
                            store.send(.skipTapped)
                        }
                        .htzFont(14)
                        .foregroundStyle(Color.secondary)
                    }

                    if let message = store.message {
                        Text(message)
                            .htzFont(13)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
                    }

                    Spacer()
                }
                .padding(20)
                .background(Color.htzBackground)
                .navigationTitle("绑定手机号")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(store.allowSkip ? "跳过" : "取消") {
                            store.send(store.allowSkip ? .skipTapped : .cancelTapped)
                        }
                    }
                }
            }
            .interactiveDismissDisabled(!store.allowSkip)
        }
    }
}
