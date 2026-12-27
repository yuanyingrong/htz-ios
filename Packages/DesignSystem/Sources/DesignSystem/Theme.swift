import SwiftUI
import UIKit

public enum HTZMetric {
    /// Height of the custom tab bar's icons and labels, not counting the home indicator.
    public static let tabBarHeight: CGFloat = 58

    /// Bottom home-indicator inset from the key window. Used when the tab root
    /// consumes the bottom safe area so the white bar can fill that band in layout
    /// (NavigationStack often clips `.ignoresSafeArea` backgrounds).
    @MainActor
    public static var homeBottomInset: CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows)
        return (windows.first(where: \.isKeyWindow) ?? windows.first)?.safeAreaInsets.bottom ?? 0
    }
}

/// Palette shared with the Android app (`res/values/colors.xml`). The app has no dark theme.
public enum HTZColor {
    public static let page = Color(hex: 0xF4F4F4)
    public static let card = Color.white
    public static let title = Color(hex: 0x4D4D4D)
    /// Inline navigation-bar title — darker than `title` so page names stay readable.
    public static let navTitle = Color(hex: 0x222222)
    public static let secondary = Color(hex: 0x666666)
    public static let hint = Color(hex: 0x999999)
    public static let tabNormal = Color(hex: 0x8A8A8A)
    public static let divider = Color(hex: 0xEEEEEE)
    public static let stroke = Color(hex: 0xE2E2E2)
    public static let field = Color(hex: 0xE8E8E8)
    /// 搜索框填充，接近 iOS 搜索框在浅灰页面上的半透明灰。
    public static let searchFill = Color(red: 118 / 255, green: 118 / 255, blue: 128 / 255, opacity: 0.12)
    public static let warm = Color(hex: 0xECE1D3)
    public static let statsAccent = Color(hex: 0xC08A4B)
    public static let statsTrack = Color(hex: 0xEDE4D8)
    /// 链接、验证码、选中态的强调色。名字沿用 `orange`，iOS 端已统一成金色
    /// （比 `statsAccent` 深一档，小字在白底上看得清）；安卓和 H5 仍是橙色。
    public static let orange = Color(hex: 0xB47A3A)
    public static let ctaStart = Color(hex: 0xCB934F)
    public static let ctaEnd = Color(hex: 0xB47A3A)
    public static let price = Color(hex: 0xFF5722)
    public static let trial = Color(hex: 0x4CAF50)
    public static let switchOn = Color(hex: 0xC08A4B)
    public static let danger = Color(hex: 0xE53935)

    public static let cta = LinearGradient(colors: [ctaStart, ctaEnd], startPoint: .leading, endPoint: .trailing)
}

public extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

/// Bitmap icons copied from the Android app (`res/drawable-hdpi`).
public enum HTZImage {
    /// `albums_title.png` — the bar-wave mark in front of 「推荐专辑」.
    public static var waveTitle: Image { Image("htzWaveTitle", bundle: .module) }
    /// `home_listview_bg_0/1/2.png` — the painted banners Android falls back to when a recommendation has no background URL.
    public static func homeBanner(_ index: Int) -> Image { Image("htzHomeBanner\(index % 3)", bundle: .module) }
    public static func sort(ascending: Bool) -> Image { Image(ascending ? "htzSortAscending" : "htzSortDescending", bundle: .module) }
    public static var menu: Image { Image("htzMenu", bundle: .module) }
    public static var download: Image { Image("htzDownload", bundle: .module) }
    public static var downloaded: Image { Image("htzDownloaded", bundle: .module) }
    // 功能图标：与 Android 同一套（favorite / play_icn_loved / history / notification / setting），
    // 「我的」菜单、空状态、播放页、专辑页都用这些，不再混用 SF Symbols。
    /// 收藏（空心星）。
    public static var favorite: Image { Image("htzFavorite", bundle: .module) }
    /// 已收藏（实心星）。
    public static var favorited: Image { Image("htzFavorited", bundle: .module) }
    /// 播放历史（时钟）。
    public static var history: Image { Image("htzHistory", bundle: .module) }
    /// 系统通知（铃铛）。
    public static var notification: Image { Image("htzNotification", bundle: .module) }
    /// 系统设置（齿轮）。
    public static var settings: Image { Image("htzSettings", bundle: .module) }
    public static var playCount: Image { Image("htzPlayCount", bundle: .module) }
    public static var time: Image { Image("htzTime", bundle: .module) }
    public static var shareWeChat: Image { Image("htzShareWeChat", bundle: .module) }
    public static var shareMoments: Image { Image("htzShareMoments", bundle: .module) }
    public static var shareFavorite: Image { Image("htzShareFavorite", bundle: .module) }
}

/// Android 同款四根音柱，列表用灰色，播放中的渐变按钮用白色。
public struct HTZAnimatedBars: View {
    private let isAnimating: Bool
    private let color: Color

    public init(isAnimating: Bool, color: Color = HTZColor.secondary) {
        self.isAnimating = isAnimating
        self.color = color
    }

    public var body: some View {
        GeometryReader { geo in
            let unit = geo.size.width / 12
            ZStack(alignment: .topLeading) {
                ForEach(0..<4, id: \.self) { index in
                    Bar(index: index, isAnimating: isAnimating, height: geo.size.height, color: color)
                        .frame(width: unit, height: geo.size.height)
                        .offset(x: CGFloat(index) * 2 * unit)
                }
            }
        }
    }

    private struct Bar: View {
        let index: Int
        let isAnimating: Bool
        let height: CGFloat
        let color: Color
        @State private var high = false

        private static let resting: [CGFloat] = [0.35, 0.5, 0.25, 0.45]

        var body: some View {
            let fraction: CGFloat = isAnimating ? (high ? 0.55 : 0.15) : Self.resting[index]
            Rectangle()
                .fill(color)
                .frame(height: height * fraction)
                .frame(maxHeight: .infinity)
                .onAppear { update() }
                .onChange(of: isAnimating) { _ in update() }
        }

        private func update() {
            if isAnimating {
                high = false
                withAnimation(.easeInOut(duration: 0.5 + 0.1 * Double(index)).repeatForever(autoreverses: true)) { high = true }
            } else {
                withAnimation(.easeInOut(duration: 0.2)) { high = false }
            }
        }
    }
}

// MARK: - Containers

public struct HTZCard<Content: View>: View {
    private let radius: CGFloat
    private let content: Content

    public init(radius: CGFloat = HTZRadius.card, @ViewBuilder content: () -> Content) {
        self.radius = radius
        self.content = content()
    }

    public var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HTZColor.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

public struct HTZSectionHeader: View {
    private let title: String
    private let actionTitle: String?
    private let action: (() -> Void)?

    public init(_ title: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.title = title
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        HStack {
            Text(title)
                .htzFont(HTZType.pageTitle, weight: .semibold)
                .foregroundColor(HTZColor.title)
            Spacer()
            if let actionTitle, let action {
                Button(action: action) {
                    HStack(spacing: 2) {
                        Text(actionTitle)
                        HTZChevron()
                    }
                    .htzFont(HTZType.secondary)
                    .foregroundColor(HTZColor.hint)
                }
                .buttonStyle(HTZPressButtonStyle())
            }
        }
    }
}

/// A white settings/menu row: optional icon, title, trailing value, red dot and chevron.
public struct HTZMenuRow: View {
    private let icon: String?
    private let iconImage: Image?
    private let title: String
    private let value: String?
    private let showsDot: Bool
    private let showsChevron: Bool

    public init(icon: String? = nil, title: String, value: String? = nil, showsDot: Bool = false, showsChevron: Bool = true) {
        self.icon = icon
        self.iconImage = nil
        self.title = title
        self.value = value
        self.showsDot = showsDot
        self.showsChevron = showsChevron
    }

    /// 用 `HTZImage` 里的位图图标（与 Android 同款）。
    public init(image: Image, title: String, value: String? = nil, showsDot: Bool = false, showsChevron: Bool = true) {
        self.icon = nil
        self.iconImage = image
        self.title = title
        self.value = value
        self.showsDot = showsDot
        self.showsChevron = showsChevron
    }

    public var body: some View {
        HStack(spacing: 12) {
            if let iconImage {
                iconImage
                    .resizable()
                    .scaledToFit()
                    .frame(width: 22, height: 22)
                    .frame(width: HTZSpacing.iconColumn)
            } else if let icon {
                Image(systemName: icon)
                    .htzFont(18, weight: .medium)
                    .foregroundColor(HTZColor.statsAccent)
                    .frame(width: HTZSpacing.iconColumn)
            }
            Text(title)
                .htzFont(HTZType.body)
                .foregroundColor(HTZColor.title)
            if showsDot {
                Circle().fill(HTZColor.danger).frame(width: 7, height: 7)
            }
            Spacer(minLength: 8)
            if let value, !value.isEmpty {
                Text(value)
                    .htzFont(14)
                    .foregroundColor(HTZColor.hint)
                    .lineLimit(1)
            }
            if showsChevron {
                HTZChevron()
            }
        }
        .padding(.horizontal, HTZSpacing.cardInner)
        .frame(minHeight: 52)
        .background(HTZColor.card)
        .contentShape(Rectangle())
    }
}

public struct HTZSwitchRow: View {
    private let title: String
    private let subtitle: String?
    @Binding private var isOn: Bool

    public init(_ title: String, subtitle: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.subtitle = subtitle
        self._isOn = isOn
    }

    public var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .htzFont(HTZType.body)
                    .foregroundColor(HTZColor.title)
                if let subtitle {
                    Text(subtitle)
                        .htzFont(HTZType.caption)
                        .foregroundColor(HTZColor.hint)
                }
            }
        }
        .tint(HTZColor.switchOn)
        .padding(.horizontal, HTZSpacing.cardInner)
        .frame(minHeight: 52)
        .background(HTZColor.card)
    }
}

public struct HTZDivider: View {
    private let leading: CGFloat

    public init(leading: CGFloat = 16) {
        self.leading = leading
    }

    public var body: some View {
        Rectangle()
            .fill(HTZColor.divider)
            .frame(height: 0.5)
            .padding(.leading, leading)
    }
}

/// 列表和卡片标题右侧统一的 ›：同一字号、半粗、hint 灰。
public struct HTZChevron: View {
    public init() {}

    public var body: some View {
        Image(systemName: "chevron.right")
            .htzFont(HTZType.chevron, weight: .semibold)
            .foregroundColor(HTZColor.hint)
    }
}

/// 卡片标题行：24pt 图标列 + 16 semibold 标题 + 可选的「更多 ›」。
public struct HTZCardHeader<Icon: View>: View {
    private let title: String
    private let icon: Icon
    private let actionTitle: String?
    private let action: (() -> Void)?

    public init(
        title: String,
        icon: Icon,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.title = title
        self.icon = icon
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        HStack(spacing: 8) {
            icon
                .frame(width: HTZSpacing.iconColumn, height: HTZSpacing.iconColumn)
            Text(title)
                .htzFont(HTZType.cardTitle, weight: .semibold)
                .foregroundColor(HTZColor.title)
            Spacer(minLength: 0)
            if let actionTitle {
                if let action {
                    Button(action: action) { trailing(actionTitle) }
                        .buttonStyle(HTZPressButtonStyle())
                } else {
                    trailing(actionTitle)
                }
            }
        }
        .frame(minHeight: HTZSpacing.minTap)
    }

    private func trailing(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text).htzFont(HTZType.secondary)
            HTZChevron()
        }
        .foregroundColor(HTZColor.hint)
        .frame(minHeight: HTZSpacing.minTap)
        .contentShape(Rectangle())
    }
}

/// 按下时轻微变淡，卡片和列表行不再是「死」的。
public struct HTZPressButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// 独立的卡片、封面、banner 按下时轻轻缩一下。成组的列表行用 `HTZPressButtonStyle`，缩放会露出缝。
public struct HTZCardButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        Pressable(configuration: configuration)
    }

    private struct Pressable: View {
        let configuration: Configuration
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .opacity(configuration.isPressed ? 0.88 : 1)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .animation(.spring(response: 0.28, dampingFraction: 0.7), value: configuration.isPressed)
        }
    }
}

// MARK: - Buttons & badges

public struct HTZPrimaryButtonStyle: ButtonStyle {
    private let height: CGFloat

    public init(height: CGFloat = 44) {
        self.height = height
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .htzFont(15, weight: .semibold)
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(HTZColor.cta, in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Small gradient pill used for inline actions such as 续播.
public struct HTZPillButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .htzFont(13, weight: .medium)
            .foregroundColor(.white)
            .padding(.horizontal, 16)
            .frame(height: 30)
            .background(HTZColor.cta, in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

public struct HTZBadge: View {
    public enum Kind { case paid, purchased, trial }

    private let kind: Kind

    public init(_ kind: Kind) {
        self.kind = kind
    }

    public var body: some View {
        Text(text)
            .htzFont(10, weight: .medium)
            .foregroundColor(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(background)
    }

    private var text: String {
        switch kind {
        case .paid: return "付费"
        case .purchased: return "已购"
        case .trial: return "试听"
        }
    }

    @ViewBuilder
    private var background: some View {
        switch kind {
        case .paid: RoundedRectangle(cornerRadius: HTZRadius.thumbnail, style: .continuous).fill(HTZColor.cta)
        case .purchased: RoundedRectangle(cornerRadius: HTZRadius.thumbnail, style: .continuous).fill(HTZColor.statsAccent)
        case .trial: RoundedRectangle(cornerRadius: HTZRadius.thumbnail, style: .continuous).fill(HTZColor.trial)
        }
    }
}

// MARK: - Images & empty states

public struct HTZRemoteImage: View {
    private let url: URL?
    private let radius: CGFloat
    @State private var image: UIImage?

    public init(_ url: URL?, radius: CGFloat = 4) {
        self.url = url
        self.radius = radius
        // Seed from memory so recycled list cells paint instantly without a placeholder flash.
        _image = State(initialValue: url.flatMap(HTZImageCache.cachedImage(for:)))
    }

    public init(_ string: String?, radius: CGFloat = 4) {
        self.init(string.flatMap(URL.init(string:)), radius: radius)
    }

    public var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    HTZColor.warm
                    Image(systemName: "music.note")
                        .foregroundColor(HTZColor.statsAccent.opacity(0.6))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .task(id: url) {
            guard let url else {
                image = nil
                return
            }
            if let cached = HTZImageCache.cachedImage(for: url) {
                image = cached
                return
            }
            // Keep the current bitmap while a signed URL for the same cover loads.
            if let loaded = await HTZImageCache.image(for: url) {
                image = loaded
            }
        }
    }
}

public struct HTZEmptyView: View {
    private let text: String
    private let icon: String
    private let image: Image?

    public init(_ text: String = "暂无数据", icon: String = "tray") {
        self.text = text
        self.icon = icon
        self.image = nil
    }

    /// 用 `HTZImage` 里的位图图标（与 Android 同款）。
    public init(_ text: String, image: Image) {
        self.text = text
        self.icon = ""
        self.image = image
    }

    public var body: some View {
        VStack(spacing: 10) {
            if let image {
                image
                    .resizable()
                    .scaledToFit()
                    .frame(width: 40, height: 40)
                    .opacity(0.4)
            } else {
                Image(systemName: icon)
                    .htzFont(36)
                    .foregroundColor(HTZColor.hint.opacity(0.6))
            }
            Text(text)
                .htzFont(14)
                .foregroundColor(HTZColor.hint)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }
}

/// A transient centered message, like Android's center toast.
public struct HTZToast: ViewModifier {
    @Binding private var message: String?

    public init(message: Binding<String?>) {
        self._message = message
    }

    public func body(content: Content) -> some View {
        content.overlay {
            if let message {
                Text(message)
                    .htzFont(14)
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
                    .padding(40)
                    .transition(.opacity)
                    .allowsHitTesting(false)
                    .task(id: message) {
                        do {
                            try await Task.sleep(nanoseconds: 1_200_000_000)
                        } catch {
                            return
                        }
                        guard !Task.isCancelled else { return }
                        withAnimation(.easeOut(duration: 0.15)) { self.message = nil }
                    }
            }
        }
        .animation(.easeOut(duration: 0.12), value: message != nil)
    }
}

public extension View {
    func htzToast(_ message: Binding<String?>) -> some View {
        modifier(HTZToast(message: message))
    }

    /// Tab root chrome: page background plus the bottom tab bar from the app shell.
    /// The bar lives on this root, so a pushed destination covers it and a pop
    /// reveals it with the root — it is not hidden and shown as a separate layer.
    func htzTabRoot() -> some View {
        modifier(HTZTabRootModifier())
    }

    /// 隐藏了导航栏、整页直接滚动的页面用：给状态栏垫一层页面底色，
    /// 内容滚上去不会和时间、电量叠在一起。
    func htzStatusBarBackdrop() -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            Color.clear.frame(height: 0).background(HTZColor.page)
        }
    }

    /// Android-style page chrome: grey background, a white title bar with a back button, and an
    /// optional trailing item. The bar is part of the page (the system navigation bar is hidden):
    /// UIKit animates its own bar with a different curve than the page, so during a push the
    /// title and back button finished sliding a few frames before the content did, which read as
    /// a wobble of the title row only. Content and bar now move as one view.
    func htzPage(_ title: String? = nil, onBack: (() -> Void)? = nil) -> some View {
        htzPage(title, onBack: onBack) { EmptyView() }
    }

    func htzPage<Trailing: View>(
        _ title: String? = nil,
        onBack: (() -> Void)? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        modifier(HTZPageModifier(title: title ?? "", onBack: onBack, trailing: trailing()))
    }

    /// The system navigation bar variant, for pages that need it (`.searchable` lives in the bar).
    func htzSystemPage(_ title: String? = nil) -> some View {
        self
            .background(HTZColor.page.ignoresSafeArea())
            .navigationTitle(title ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.white, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .modifier(HTZSubpageMarker())
    }

    /// Stronger inline nav title for pages that set `navigationTitle` without `htzPage` (e.g. full player).
    func htzNavTitle(_ title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }

    /// iPad（regular 宽度）下限制内容最大宽度并水平居中；iPhone 或窄分屏下保持满宽不变。
    func htzReadableWidth(_ maxWidth: CGFloat = 720) -> some View {
        modifier(HTZReadableWidthModifier(maxWidth: maxWidth))
    }
}

private struct HTZReadableWidthModifier: ViewModifier {
    let maxWidth: CGFloat
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    func body(content: Content) -> some View {
        if horizontalSizeClass == .regular {
            content
                .frame(maxWidth: maxWidth)
                .frame(maxWidth: .infinity)
        } else {
            content
        }
    }
}

private struct HTZPageModifier<Trailing: View>: ViewModifier {
    let title: String
    let onBack: (() -> Void)?
    let trailing: Trailing
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            HTZPageBar(title: title, trailing: trailing) {
                if let onBack {
                    onBack()
                } else {
                    dismiss()
                }
            }
            content
                .htzReadableWidth(720)
        }
        .background(HTZColor.page.ignoresSafeArea())
        .background(HTZSwipeBackEnabler())
        .toolbar(.hidden, for: .navigationBar)
        .modifier(HTZSubpageMarker())
    }
}

/// With the system bar hidden, UIKit's edge-swipe-to-go-back stops working; this keeps it alive.
private struct HTZSwipeBackEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Host { Host() }
    func updateUIViewController(_ controller: Host, context: Context) {}

    final class Host: UIViewController {
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            attach()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            attach()
        }

        private func attach() {
            guard let pop = navigationController?.interactivePopGestureRecognizer else { return }
            pop.isEnabled = true
            if pop.delegate !== HTZPopGestureDelegate.shared {
                pop.delegate = HTZPopGestureDelegate.shared
            }
        }
    }
}

private final class HTZPopGestureDelegate: NSObject, UIGestureRecognizerDelegate {
    static let shared = HTZPopGestureDelegate()

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let navigation = gestureRecognizer.view?.next as? UINavigationController else { return false }
        // Not on the root page, and not while another push/pop is still animating.
        return navigation.viewControllers.count > 1 && navigation.transitionCoordinator == nil
    }
}

private struct HTZPageBar<Trailing: View>: View {
    let title: String
    let trailing: Trailing
    let onBack: () -> Void

    var body: some View {
        ZStack {
            Text(title)
                .htzFont(17, weight: .semibold)
                .foregroundColor(HTZColor.navTitle)
                .lineLimit(1)
                .padding(.horizontal, 88)
            HStack(spacing: 0) {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .htzFont(18, weight: .semibold)
                        .foregroundColor(HTZColor.title)
                        .frame(width: 56, height: 44, alignment: .leading)
                        .padding(.leading, 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
                Spacer(minLength: 0)
                HStack(spacing: 14) { trailing }
                    .htzFont(16)
                    .foregroundColor(HTZColor.title)
                    .padding(.trailing, 16)
                    .frame(minHeight: 44)
            }
        }
        .frame(height: 44)
        .frame(maxWidth: .infinity)
        .background(Color.white.ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color(white: 0.93)).frame(height: 1)
        }
    }
}

private struct HTZTabBarAccessoryKey: EnvironmentKey {
    static let defaultValue: AnyView? = nil
}

private struct HTZMiniPlayerAccessoryKey: EnvironmentKey {
    static let defaultValue: AnyView? = nil
}

extension EnvironmentValues {
    /// The custom tab bar, drawn on each tab's NavigationStack root so destinations cover it.
    public var htzTabBarAccessory: AnyView? {
        get { self[HTZTabBarAccessoryKey.self] }
        set { self[HTZTabBarAccessoryKey.self] = newValue }
    }

    /// The floating mini player bar, drawn on each eligible tab's NavigationStack root
    /// right above the tab bar so pushed pages cover it and popping reveals it immediately.
    public var htzMiniPlayerAccessory: AnyView? {
        get { self[HTZMiniPlayerAccessoryKey.self] }
        set { self[HTZMiniPlayerAccessoryKey.self] = newValue }
    }
}

private struct HTZTabRootModifier: ViewModifier {
    @Environment(\.htzTabBarAccessory) private var accessory
    @Environment(\.htzMiniPlayerAccessory) private var miniPlayer
    @Environment(\.scenePhase) private var scenePhase
    /// Pushed `htzPage` / H5 count. Dropping back to 0 is when the suspended bar usually appears.
    @ObservedObject private var chrome = HTZChrome.shared
    /// Bumped to remount the bar after a session-stuck bottom safe area (clears on relaunch;
    /// also after H5 pop — scenePhase alone never fires for an in-app return).
    @State private var barLayoutEpoch = 0
    /// Probe may fire once per navigation/foreground cycle; avoids remount loops if layout stays wrong.
    @State private var flushProbeArmed = true

    @ViewBuilder
    func body(content: Content) -> some View {
        let root = VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    if let miniPlayer {
                        miniPlayer
                    }
                }
            if let accessory {
                // Paint the home-indicator band in layout height so white reaches the
                // screen edge without depending on a background that NavigationStack
                // sometimes clips for the rest of the session.
                VStack(spacing: 0) {
                    accessory
                    Color.white
                        .frame(height: HTZMetric.homeBottomInset)
                        .frame(maxWidth: .infinity)
                }
                .background(Color.white)
                .background(HTZTabBarFlushProbe {
                    guard flushProbeArmed else { return }
                    flushProbeArmed = false
                    refreshBarLayout()
                })
                .id(barLayoutEpoch)
                .transaction { $0.animation = nil }
            }
        }
        .background(HTZColor.page.ignoresSafeArea())
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                flushProbeArmed = true
                refreshBarLayout()
            }
        }
        .onChange(of: chrome.subpageCount) { count in
            // H5 / any htzPage pop: remount after the transition. Waiting matches
            // HTZSubpageMarker's appear delay so we don't fight the pop animation.
            guard count == 0 else { return }
            flushProbeArmed = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                refreshBarLayout()
            }
        }

        if accessory != nil {
            // `.keyboard` too: WKWebView inputs can leave a keyboard inset stuck on the
            // nav stack after dismiss, which lifts this root even though RootView ignores it.
            root
                .ignoresSafeArea(.container, edges: .bottom)
                .ignoresSafeArea(.keyboard, edges: .bottom)
        } else {
            root
        }
    }

    private func refreshBarLayout() {
        barLayoutEpoch &+= 1
    }
}

/// Detects when the tab bar's bottom edge is left hanging above the window (NavigationStack
/// + WKWebView sometimes drops `ignoresSafeArea` for the rest of the session). Remounting
/// the bar restores a flush layout without a cold start.
private struct HTZTabBarFlushProbe: UIViewRepresentable {
    var onSuspended: () -> Void

    func makeUIView(context: Context) -> Probe { Probe(onSuspended: onSuspended) }
    func updateUIView(_ uiView: Probe, context: Context) {
        uiView.onSuspended = onSuspended
    }

    final class Probe: UIView {
        var onSuspended: () -> Void
        private var lastBump: TimeInterval = 0

        init(onSuspended: @escaping () -> Void) {
            self.onSuspended = onSuspended
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let window else { return }
            let bottom = convert(CGPoint(x: 0, y: bounds.maxY), to: window).y
            let gap = window.bounds.maxY - bottom
            // Home indicator is ~34pt; anything past a couple of points means the bar is floating.
            guard gap > 2 else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastBump > 0.6 else { return }
            lastBump = now
            DispatchQueue.main.async { [weak self] in
                self?.onSuspended()
            }
        }
    }
}

/// Shared UIKit nav-bar look so SwiftUI does not need a principal toolbar title view.
public enum HTZNavigationChrome {
    @MainActor
    public static func apply() {
        let ink = UIColor(red: 77 / 255, green: 77 / 255, blue: 77 / 255, alpha: 1)
        let title = UIColor(red: 34 / 255, green: 34 / 255, blue: 34 / 255, alpha: 1)

        let button = UIBarButtonItemAppearance()
        button.normal.titleTextAttributes = [.foregroundColor: ink]

        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = .white
        appearance.shadowColor = UIColor(white: 0.93, alpha: 1)
        appearance.titleTextAttributes = [
            .foregroundColor: title,
            .font: UIFont.systemFont(ofSize: 17, weight: .semibold)
        ]
        appearance.buttonAppearance = button
        appearance.backButtonAppearance = button
        // Keep the chevron the same ink in case a trait flash still reaches the bar.
        appearance.setBackIndicatorImage(
            appearance.backIndicatorImage,
            transitionMaskImage: appearance.backIndicatorTransitionMaskImage
        )

        let bar = UINavigationBar.appearance()
        bar.standardAppearance = appearance
        bar.compactAppearance = appearance
        bar.scrollEdgeAppearance = appearance
        bar.tintColor = ink
        bar.isTranslucent = false
    }
}

/// Tracks which pushed pages are on screen so the app shell can hide its custom tab bar
/// whenever the user is inside a sub-feature (like a pushed `UIViewController` hiding the bottom bar).
public final class HTZChrome: ObservableObject {
    public static let shared = HTZChrome()

    @Published public private(set) var subpageCount = 0
    private var visible = Set<UUID>()

    public var isInSubpage: Bool { subpageCount > 0 }

    fileprivate func appear(_ id: UUID) {
        visible.insert(id)
        subpageCount = visible.count
    }

    /// Removal is deferred one run-loop turn: when popping from page B to page A, A's `onAppear` and
    /// B's `onDisappear` arrive in either order, and removing eagerly would flash the tab bar.
    fileprivate func disappear(_ id: UUID) {
        DispatchQueue.main.async { [self] in
            visible.remove(id)
            subpageCount = visible.count
        }
    }
}

private struct HTZSubpageMarker: ViewModifier {
    @State private var ticket = SubpageTicket()

    func body(content: Content) -> some View {
        content
            .onAppear {
                // Defer past the push transition so RootView/tab chrome does not refresh mid-animation
                // (that refresh was flashing the nav title and trailing buttons gray).
                let ticket = ticket
                let generation = ticket.arm()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    // The check-in page swaps a loader for the web view before this fires, and a
                    // quick pop does the same. Counting that departed page again left the tab bar hidden.
                    guard ticket.isCurrent(generation) else { return }
                    HTZChrome.shared.appear(ticket.id)
                }
            }
            .onDisappear {
                ticket.disarm()
                HTZChrome.shared.disappear(ticket.id)
            }
    }
}

/// One pushed page. `disarm` invalidates an in-flight appear so a page that has already
/// left cannot be inserted into `HTZChrome` after the fact.
private final class SubpageTicket {
    let id = UUID()
    private var generation = 0

    func arm() -> Int {
        generation += 1
        return generation
    }

    func disarm() {
        generation += 1
    }

    func isCurrent(_ generation: Int) -> Bool {
        generation == self.generation
    }
}
