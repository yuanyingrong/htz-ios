import SwiftUI
import ComposableArchitecture
import DesignSystem
import NetworkKit

public struct LoginView: View {
    @ComposableArchitecture.Bindable var store: StoreOf<AuthFeature>
    
    // Animation States
    @State private var isAnimated = false
    @State private var showButton = false
    @State private var legalPage: LegalPage?
    
    public init(store: StoreOf<AuthFeature>) {
        self.store = store
    }
    
    public var body: some View {
        WithPerceptionTracking {
            ZStack {
                // 1. Base Background Color
                Color.htzBackground
                    .ignoresSafeArea()
                
                // 2. Extremely Subtle Warm Glow (mimicking Journal paper/light texture)
                RadialGradient(
                    colors: [Color.htzAccent.opacity(0.04), Color.clear],
                    center: .top,
                    startRadius: 0,
                    endRadius: 600
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)
                
                // 3. Layout (Apple Minimalist Style, 5-6 core elements max)
                VStack(spacing: 0) {
                    Spacer()
                        .frame(height: 120)
                    
                    // Element 1: Logo
                    Image("login_logo", bundle: .main)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md))
                        .opacity(isAnimated ? 1.0 : 0.0)
                    
                    Spacer()
                        .frame(height: HTZSpacing.lg)
                    
                    // Element 2 & 3: App Name & Slogan Group
                    VStack(spacing: HTZSpacing.sm) {
                        Text("黄庭书院")
                            .font(.htzTitle)
                            .tracking(2)
                            .foregroundStyle(Color.htzLabel)
                        
                        Text("直指人心 清净本性")
                            .font(.htzSubheadline)
                            .tracking(1)
                            .foregroundStyle(Color.secondary)
                    }
                    .opacity(isAnimated ? 1.0 : 0.0)
                    .offset(y: isAnimated ? 0 : 12)
                    
                    Spacer()
                    
                    // Element 4: Monochrome Login Button (WeChat Continue style)
                    VStack(spacing: 0) {
                        Button(action: {
                            store.send(.wechatLoginTapped)
                        }) {
                            HStack(spacing: HTZSpacing.sm) {
                                if store.isLoading && store.loginOrigin == .wechat {
                                    ProgressView()
                                        .tint(Color.htzBackground)
                                    Text("正在登录…")
                                        .font(.htzHeadline)
                                        .bold()
                                } else {
                                    Image("wechat", bundle: .main)
                                        .renderingMode(.template)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .frame(width: 22, height: 22)
                                    
                                    Text("继续使用微信")
                                        .font(.htzHeadline)
                                        .bold()
                                }
                            }
                            .foregroundColor(Color.htzBackground)
                            .frame(maxWidth: .infinity)
                            .frame(height: 56)
                            .background(Color.htzLabel)
                            .cornerRadius(20)
                            .overlay(
                                RoundedRectangle(cornerRadius: 20)
                                    .stroke(Color.white.opacity(0.1), lineWidth: 0.5)
                            )
                        }
                        .buttonStyle(PremiumButtonStyle())
                        .disabled(store.isLoading)
                        .padding(.horizontal, 40)

                        // 通过 Apple 登录（审核要求：提供第三方登录时必须同时提供）
                        Button(action: {
                            store.send(.appleLoginTapped)
                        }) {
                            HStack(spacing: HTZSpacing.sm) {
                                if store.isLoading && store.loginOrigin == .apple {
                                    ProgressView()
                                        .tint(Color.htzLabel)
                                    Text("正在登录…")
                                        .font(.htzHeadline)
                                        .bold()
                                } else {
                                    Image(systemName: "apple.logo")
                                        .htzFont(18, weight: .semibold)
                                    Text("通过 Apple 登录")
                                        .font(.htzHeadline)
                                        .bold()
                                }
                            }
                            .foregroundColor(Color.htzLabel)
                            .frame(maxWidth: .infinity)
                            .frame(height: 56)
                            .background(Color.htzBackground)
                            .cornerRadius(20)
                            .overlay(
                                RoundedRectangle(cornerRadius: 20)
                                    .stroke(Color.htzLabel.opacity(0.2), lineWidth: 0.5)
                            )
                        }
                        .buttonStyle(PremiumButtonStyle())
                        .disabled(store.isLoading)
                        .padding(.horizontal, 40)
                        .padding(.top, HTZSpacing.sm)

                        Button("手机号登录") {
                            store.send(.phoneLoginTapped)
                        }
                        .font(.htzSubheadline)
                        .foregroundStyle(Color.secondary)
                        .padding(.top, HTZSpacing.md)
                        .disabled(store.isLoading)
                    }
                    .opacity(showButton ? 1.0 : 0.0)
                    .offset(y: showButton ? 0 : 10)
                    
                    Spacer()
                        .frame(height: 100)
                    
                    // Element 5: Terms & Policies Flow
                    HStack(spacing: 0) {
                        Text("登录即代表阅读并同意")
                            .foregroundColor(.secondary)
                        Button("《用户协议》") { legalPage = .agreement }
                            .foregroundColor(HTZColor.orange)
                        Text("与")
                            .foregroundColor(.secondary)
                        Button("《隐私政策》") { legalPage = .privacy }
                            .foregroundColor(HTZColor.orange)
                    }
                    .font(.htzCaption)
                    .padding(.horizontal, 24)
                    .padding(.bottom, HTZSpacing.lg)
                }
                .htzReadableWidth(480)
            }
            .alert(
                "提示",
                isPresented: Binding(
                    get: { store.errorMessage != nil },
                    set: { isPresented in
                        if !isPresented {
                            store.send(.clearError)
                        }
                    }
                ),
                actions: {
                    Button("确定") {
                        store.send(.clearError)
                    }
                },
                message: {
                    Text(store.errorMessage ?? "")
                }
            )
            .overlay {
                if let pending = store.pendingDeletion {
                    DeletionPendingCard(
                        dueAt: pending.dueAt,
                        isLoading: store.isLoading,
                        errorMessage: store.errorMessage,
                        onCancelDeletion: { store.send(.cancelDeletionAndLogin) },
                        onKeep: { store.send(.keepDeletionPending) }
                    )
                }
            }
            .sheet(item: $store.scope(state: \.phoneLogin, action: \.phoneLogin)) { store in
                PhoneLoginView(store: store)
            }
            .sheet(item: $store.scope(state: \.bindMobile, action: \.bindMobile)) { store in
                BindMobileAfterLoginView(store: store)
            }
            .sheet(item: $legalPage) { page in
                NavigationStack {
                    HTZWebPage(title: page.title, url: page.url, scalesWithAppFont: true)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("关闭") { legalPage = nil }
                            }
                        }
                }
            }
            .onAppear {
                // Entry Animations with easeOut transitions
                withAnimation(.easeOut(duration: 0.5)) {
                    isAnimated = true
                }
                
                // 0.1s delayed button entrance
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    withAnimation(.easeOut(duration: 0.5)) {
                        showButton = true
                    }
                }
            }
        }
    }
}

// MARK: - DeletionPendingCard

/// 账号已申请注销时的提示：让学员决定撤销注销并登录，还是暂不撤销（回到登录页，期限到后删除）。
private struct DeletionPendingCard: View {
    let dueAt: Int64
    let isLoading: Bool
    let errorMessage: String?
    let onCancelDeletion: () -> Void
    let onKeep: () -> Void

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日"
        return formatter
    }()

    private var dueText: String {
        Self.dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(dueAt)))
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()

            VStack(spacing: HTZSpacing.md) {
                Text("账号已申请注销")
                    .font(.htzHeadline)
                    .bold()
                    .foregroundStyle(Color.htzLabel)

                Text("该账号将于 \(dueText) 删除，删除后无法恢复。撤销注销后即可继续使用。")
                    .font(.htzSubheadline)
                    .foregroundStyle(Color.secondary)
                    .multilineTextAlignment(.center)

                if let errorMessage, !errorMessage.isEmpty {
                    Text(errorMessage)
                        .htzFont(13)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }

                Button(action: onCancelDeletion) {
                    HStack(spacing: HTZSpacing.sm) {
                        if isLoading {
                            ProgressView().tint(Color.htzBackground)
                        }
                        Text("撤销注销并登录")
                            .font(.htzHeadline)
                            .bold()
                    }
                    .foregroundColor(Color.htzBackground)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(Color.htzLabel)
                    .cornerRadius(20)
                }
                .buttonStyle(PremiumButtonStyle())
                .disabled(isLoading)

                Button("暂不撤销", action: onKeep)
                    .font(.htzSubheadline)
                    .foregroundStyle(Color.secondary)
                    .disabled(isLoading)
            }
            .padding(HTZSpacing.lg)
            .frame(maxWidth: 320)
            .background(Color.htzBackground, in: RoundedRectangle(cornerRadius: HTZRadius.md))
            .padding(.horizontal, 32)
        }
    }
}

// MARK: - PremiumButtonStyle
struct PremiumButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.9 : 1.0)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

private enum LegalPage: String, Identifiable {
    case agreement
    case privacy

    var id: String { rawValue }

    var title: String {
        self == .agreement ? "用户协议" : "隐私政策"
    }

    var url: URL {
        self == .agreement ? WebPage.agreement : WebPage.privacy
    }
}
