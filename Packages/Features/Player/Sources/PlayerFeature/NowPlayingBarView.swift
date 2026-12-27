import SwiftUI
import UIKit
import ComposableArchitecture
import DesignSystem
import HTZAudio

/// 与 Android ic_loading_arc 相同的 3/4 圆弧。只替换图标，按钮仍可暂停。
private struct PlaybackLoadingRing: View {
    let diameter: CGFloat
    var color: Color = Color(white: 166 / 255)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.75)
            .stroke(color, style: StrokeStyle(lineWidth: diameter / 12, lineCap: .round))
            .frame(width: diameter, height: diameter)
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                    spinning = true
                }
            }
            .onDisappear { spinning = false }
    }
}

public struct NowPlayingBarView: View {
    let store: StoreOf<PlayerFeature>

    public init(store: StoreOf<PlayerFeature>) {
        self.store = store
    }

    public var body: some View {
        WithPerceptionTracking {
            if let item = store.currentItem {
                HStack(spacing: 10) {
                    artwork(item.imageUrl)
                    Button {
                        store.send(.openFullPlayer)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            MiniPlayerMarqueeTitle(title: item.title)
                            if let artist = item.artist, !artist.isEmpty {
                                Text(artist)
                                    .htzFont(11)
                                    .foregroundColor(PlayerPalette.sub)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        store.send(store.isPlaying ? .pauseButtonTapped : .playButtonTapped)
                    } label: {
                        ZStack {
                            Circle()
                                .stroke(PlayerPalette.ringTrack, lineWidth: 2.5)
                            Circle()
                                .trim(from: 0, to: store.progress)
                                .stroke(PlayerPalette.gold, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            if store.isLoading {
                                PlaybackLoadingRing(diameter: 19)
                            } else {
                                Image(systemName: store.isPlaying ? "pause.fill" : "play.fill")
                                    .htzFont(13)
                                    .foregroundColor(PlayerPalette.title)
                            }
                        }
                        .frame(width: 32, height: 32)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(store.isPlaying ? "暂停" : "播放")
                    .accessibilityValue(store.isLoading ? "正在加载" : "")
                    Button {
                        store.send(.closeBarTapped)
                    } label: {
                        Image(systemName: "xmark")
                            .htzFont(14, weight: .medium)
                            .foregroundColor(PlayerPalette.lyric)
                            .frame(width: 40, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("now-playing-close")
                }
                .padding(.leading, 8)
                .padding(.trailing, 6)
                .frame(height: 55)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(PlayerPalette.barLine, lineWidth: 1))
                .shadow(color: PlayerPalette.shadow.opacity(0.14), radius: 10, y: 3)
                .accessibilityIdentifier("now-playing-bar")
                .accessibilityValue(playbackStatus)
            }
        }
    }

    private var playbackStatus: String {
        if let error = store.error { return error }
        if store.isLoading { return "buffering" }
        guard store.isPlaying else { return "paused" }
        // 保留 UI 测试对实际进度的检查。
        return store.currentTime > 0.3 ? "playing" : "buffering"
    }

    private func artwork(_ url: URL?) -> some View {
        // Not `AsyncImage`: it keeps no bitmap across view re-creation, so every return to a tab
        // that shows the bar started from the placeholder. `HTZRemoteImage` paints from the shared
        // cover cache on its first frame.
        HTZRemoteImage(url, radius: 10)
        .frame(width: 40, height: 40)
        .contentShape(Rectangle())
        .onTapGesture { store.send(.openFullPlayer) }
    }
}

/// 迷你条标题超长时横向滚动；系统减弱动态效果时仍单行截断。
private struct MiniPlayerMarqueeTitle: View {
    let title: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var boxWidth: CGFloat = 0
    @State private var textWidth: CGFloat = 0
    @State private var startedAt = Date()
    @Environment(\.scenePhase) private var scenePhase

    private var canScroll: Bool {
        !reduceMotion && boxWidth > 0 && textWidth > boxWidth + 1
    }

    var body: some View {
        Text(title)
            .htzFont(14)
            .foregroundColor(PlayerPalette.ink)
            .lineLimit(1)
            .hidden()
            .overlay(alignment: .leading) {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !canScroll || scenePhase != .active)) { context in
                    let frame = MiniPlayerMarquee.frame(
                        elapsed: context.date.timeIntervalSince(startedAt),
                        textWidth: Double(textWidth),
                        boxWidth: Double(boxWidth)
                    )
                    Text(title)
                        .htzFont(14)
                        .foregroundColor(PlayerPalette.ink)
                        .lineLimit(1)
                        .fixedSize(horizontal: canScroll, vertical: false)
                        .overlay(alignment: .leading) {
                            if canScroll {
                                Text(title)
                                    .htzFont(14)
                                    .foregroundColor(PlayerPalette.ink)
                                    .lineLimit(1)
                                    .fixedSize()
                                    .offset(x: CGFloat(MiniPlayerMarquee.repeatDistance(
                                        textWidth: Double(textWidth),
                                        boxWidth: Double(boxWidth)
                                    )))
                            }
                        }
                        .offset(x: canScroll ? -CGFloat(frame.offset) : 0)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .mask {
                            if canScroll {
                                let edge = min(0.5, MiniPlayerMarquee.fadingEdge / Double(boxWidth))
                                LinearGradient(
                                    stops: [
                                        .init(color: .black.opacity(1 - frame.leftFade), location: 0),
                                        .init(color: .black, location: edge),
                                        .init(color: .black, location: 1 - edge),
                                        .init(color: .clear, location: 1)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            } else {
                                Rectangle()
                            }
                        }
                }
            }
            .clipped()
            .background(widthReader)
            .onChange(of: title) { _ in startedAt = Date() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
    }

    private var widthReader: some View {
        GeometryReader { geo in
            Color.clear
                .onAppear { boxWidth = geo.size.width }
                .onChange(of: geo.size.width) { boxWidth = $0 }
                .overlay(alignment: .leading) {
                    Text(title)
                        .htzFont(14)
                        .lineLimit(1)
                        .fixedSize()
                        .hidden()
                        .background(
                            GeometryReader { textGeo in
                                Color.clear
                                    .onAppear { textWidth = textGeo.size.width }
                                    .onChange(of: textGeo.size.width) { textWidth = $0 }
                            }
                        )
                }
        }
    }

}

/// 与 Android TextView 的 marquee 相同：标题向左移出，下一份标题从右侧接上。
enum MiniPlayerMarquee {
    /// 与 Android 相同，每秒 30 点。
    static let speed: Double = 30
    static let restartPause: Double = 1.2
    static let fadingEdge: Double = 12

    static func repeatDistance(textWidth: Double, boxWidth: Double) -> Double {
        textWidth + boxWidth / 3
    }

    static func frame(elapsed: Double, textWidth: Double, boxWidth: Double) -> (offset: Double, leftFade: Double) {
        guard boxWidth > 0, textWidth > boxWidth else { return (0, 0) }
        let distance = repeatDistance(textWidth: textWidth, boxWidth: boxWidth)
        let travel = distance / speed
        let time = max(0, elapsed).truncatingRemainder(dividingBy: travel + restartPause)
        // 每轮结束后，接上来的标题已回到起始位置，停顿后再开始下一轮。
        let offset = time < travel ? time * speed : 0
        let leftFade = offset <= textWidth + boxWidth / 6 ? min(1, offset / fadingEdge) : 0
        return (offset, leftFade)
    }
}

/// 全屏播放从左缘右滑返回。位移或速度够了才关，竖滑和进度条拖动不带走。
enum FullPlayerDismiss {
    static let edgeWidth: CGFloat = 24
    static let distance: CGFloat = 80
    static let predictedDistance: CGFloat = 140

    static func isEdgeStart(_ startX: CGFloat) -> Bool {
        startX <= edgeWidth
    }

    static func shouldClose(translation: CGSize, predicted: CGSize) -> Bool {
        guard translation.width > 0, abs(translation.width) >= abs(translation.height) else { return false }
        return translation.width >= distance || predicted.width >= predictedDistance
    }
}

public struct FullPlayerView: View {
    @ComposableArchitecture.Bindable var store: StoreOf<PlayerFeature>
    @State private var showFont = false
    @State private var showList = false
    @State private var showTimer = false
    @State private var showSpeed = false
    @State private var showShare = false
    @State private var dismissDrag: CGFloat = 0
    @State private var isSwipingBack = false
    @StateObject private var backdrop = FullPlayerBackdrop()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var scrubPreview = ScrubPreview()

    public init(store: StoreOf<PlayerFeature>) {
        self.store = store
    }

    public var body: some View {
        WithPerceptionTracking {
            // The back button is plain content, not a `NavigationStack` toolbar item: the system bar
            // button is re-created whenever this body re-evaluates (favorite / download state landing
            // just after the page opens), and a tap that began on the old button was lost.
            VStack(spacing: 0) {
                topBar
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        if store.hasOriginalLyric {
                            chip("原文", selected: store.lyricKind == .original) {
                                showFont = false
                                store.send(.setLyricKind(store.lyricKind == .original ? .explanation : .original))
                            }
                        }
                        // 没有歌词时调字号没有意义；占位保留，歌词到了版面不跳。
                        chip("字号", selected: showFont) { showFont.toggle() }
                            .opacity(store.lyricLines.isEmpty ? 0 : 1)
                            .disabled(store.lyricLines.isEmpty)
                            .accessibilityHidden(store.lyricLines.isEmpty)
                        Spacer()
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 10)

                    if showFont, !store.lyricLines.isEmpty {
                        HStack(spacing: 10) {
                            Text("字号")
                                .htzFont(13)
                                .foregroundColor(PlayerPalette.ink)
                            Slider(
                                value: Binding(get: { store.lyricFontSize }, set: { store.send(.setLyricFontSize($0)) }),
                                in: 14...28,
                                step: 1
                            )
                            .tint(PlayerPalette.gold)
                            Text("\(Int(store.lyricFontSize))")
                                .htzFont(11)
                                .foregroundColor(PlayerPalette.gold)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 1)
                                .background(PlayerPalette.goldSoft, in: Capsule())
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(PlayerPalette.line, lineWidth: 1))
                        .padding(.horizontal, 20)
                        .padding(.bottom, 8)
                    }

                    PlayerLyricSection(store: store, scrubPreview: scrubPreview)
                        .padding(.horizontal, 20)

                    controlPanel
                        .padding(.horizontal, 12)
                        .padding(.top, 12)
                        .padding(.bottom, 8)
                }
                .background(PlayerPalette.bg.ignoresSafeArea(edges: .bottom))
                .sheet(isPresented: $showList) {
                    PlaylistSheet(store: store)
                        .presentationDetents([.fraction(0.75), .large])
                        .presentationDragIndicator(.visible)
                        .modifier(PlaylistCorners())
                }
                .sheet(isPresented: $showSpeed) {
                    WithPerceptionTracking {
                        SpeedSheet(rate: store.rate) { store.send(.setRate($0)) }
                            .modifier(PlaylistCorners())
                    }
                }
                .sheet(isPresented: $showShare) {
                    WithPerceptionTracking {
                        ShareSheet(
                            content: store.currentItem.map {
                                ShareContent.episode(id: $0.id, title: $0.title, album: $0.artist, imageURL: $0.imageUrl)
                            },
                            onWeChat: { store.send(.shareToWeChat($0)) }
                        )
                        .modifier(PlaylistCorners())
                    }
                }
                .sheet(isPresented: $showTimer) {
                    WithPerceptionTracking {
                        SleepTimerSheet(timer: store.sleepTimer) { store.send(.setSleepTimer($0)) }
                            .modifier(PlaylistCorners())
                    }
                }
                .htzToast($store.toast.sending(\.toastChanged))
                .onAppear { store.send(.fullPlayerAppeared) }
                .onDisappear { store.send(.fullPlayerDisappeared) }
            }
            .background {
                if dismissDrag > 0 {
                    PlayerPalette.bg
                        .ignoresSafeArea()
                        .shadow(color: .black.opacity(0.15), radius: 8, x: -3)
                }
            }
            .offset(x: dismissDrag)
            .background {
                FullPlayerBackdropProbe(backdrop: backdrop)
            }
            .simultaneousGesture(edgeDismissGesture)
        }
    }

    private var edgeDismissGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { value in
                guard !isSwipingBack else { return }
                guard FullPlayerDismiss.isEdgeStart(value.startLocation.x) else { return }
                guard value.translation.width > 0,
                      abs(value.translation.width) >= abs(value.translation.height) else { return }
                backdrop.show()
                dismissDrag = value.translation.width
            }
            .onEnded { value in
                guard !isSwipingBack else { return }
                guard FullPlayerDismiss.isEdgeStart(value.startLocation.x),
                      FullPlayerDismiss.shouldClose(
                        translation: value.translation,
                        predicted: value.predictedEndTranslation
                      ) else {
                    if dismissDrag > 0 {
                        withAnimation(.easeOut(duration: 0.2)) { dismissDrag = 0 }
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(0.22))
                            if dismissDrag == 0, !isSwipingBack { backdrop.hide() }
                        }
                    }
                    return
                }
                finishSwipeBack()
            }
    }

    private func finishSwipeBack() {
        isSwipingBack = true
        let width = backdrop.presentedController?.view.window?.bounds.width ?? UIScreen.main.bounds.width
        let duration = reduceMotion ? 0.0 : 0.22
        withAnimation(.easeOut(duration: duration)) {
            dismissDrag = width + 20
        }
        Task { @MainActor in
            if duration > 0 {
                try? await Task.sleep(for: .seconds(duration))
            }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                store.send(.closeFullPlayer)
            }
        }
    }

    /// Title bar on the same warm paper colour as the page; the back button's touch area is a full 56×44 block.
    private var topBar: some View {
        ZStack {
            Text(store.currentItem?.title ?? "正在播放")
                .htzFont(17, weight: .semibold)
                .foregroundColor(PlayerPalette.ink)
                .lineLimit(1)
                .padding(.horizontal, 64)
            HStack {
                Button {
                    store.send(.closeFullPlayer)
                } label: {
                    Image(systemName: "chevron.left")
                        .htzFont(18, weight: .semibold)
                        .foregroundColor(PlayerPalette.icon)
                        .frame(width: 56, height: 44, alignment: .leading)
                        .padding(.leading, 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("full-player-back")
                .accessibilityLabel("返回")
                Spacer()
            }
        }
        .frame(height: 44)
        .frame(maxWidth: .infinity)
        .background(PlayerPalette.bg.ignoresSafeArea(edges: .top))
    }

    private var controlPanel: some View {
        VStack(spacing: 4) {
            HStack {
                Button { store.send(.downloadCurrent) } label: {
                    Image(systemName: store.isCurrentDownloaded ? "checkmark.circle.fill" : "arrow.down.to.line")
                        .htzFont(store.isCurrentDownloaded ? 22 : 20, weight: .regular)
                        .foregroundColor(store.isCurrentDownloaded ? PlayerPalette.gold : PlayerPalette.icon)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(store.isCurrentDownloaded ? "已下载" : "下载")
                Spacer()
                Button { showSpeed = true } label: {
                    let normal = store.rate == 1
                    Text(Self.rateText(store.rate))
                        .htzFont(12, weight: .bold)
                        .foregroundColor(normal ? PlayerPalette.icon : PlayerPalette.goldDeep)
                        .frame(width: 52, height: 26)
                        .background(normal ? Color.clear : PlayerPalette.goldSoft, in: Capsule())
                        .overlay(Capsule().stroke(normal ? PlayerPalette.label : PlayerPalette.gold, lineWidth: 1.3))
                        .frame(height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                Button { store.send(.toggleFavorite) } label: {
                    Image(systemName: store.isFavorite ? "star.fill" : "star")
                        .htzFont(21, weight: .regular)
                        .foregroundColor(store.isFavorite ? PlayerPalette.gold : PlayerPalette.icon)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(store.isFavorite ? "取消收藏" : "收藏")
                Spacer()
                Button {
                    store.send(.cyclePlayMode)
                } label: {
                    Image(systemName: store.playMode.systemImage)
                        .htzFont(19, weight: .regular)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(store.playMode.title)
                Spacer()
                panelButton("square.and.arrow.up") { showShare = true }
            }
            .foregroundColor(PlayerPalette.icon)
            .padding(.horizontal, 12)

            PlayerProgressRow(store: store, scrubPreview: scrubPreview)

            HStack {
                Button { showList = true } label: {
                    Image(systemName: "text.line.first.and.arrowtriangle.forward")
                        .htzFont(19, weight: .regular)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("播放列表")
                Spacer()
                Button { store.send(.previousTrack) } label: {
                    Image(systemName: "backward.end.fill")
                        .htzFont(22, weight: .regular)
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("上一集")
                Spacer()
                Button {
                    store.send(store.isPlaying ? .pauseButtonTapped : .playButtonTapped)
                } label: {
                    ZStack {
                        Circle()
                            .fill(LinearGradient(
                                colors: [Color(red: 221 / 255, green: 170 / 255, blue: 102 / 255), Color(red: 188 / 255, green: 130 / 255, blue: 68 / 255)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ))
                            .shadow(color: PlayerPalette.goldDeep.opacity(0.35), radius: 8, y: 4)
                        if store.isLoading {
                            PlaybackLoadingRing(diameter: 34, color: .white)
                        } else {
                            Image(systemName: store.isPlaying ? "pause.fill" : "play.fill")
                                .htzFont(26, weight: .regular)
                                .foregroundColor(.white)
                                .offset(x: store.isPlaying ? 0 : 2)
                        }
                    }
                    .frame(width: 64, height: 64)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(store.isPlaying ? "暂停" : "播放")
                .accessibilityValue(store.isLoading ? "正在加载" : "")
                Spacer()
                Button { store.send(.nextTrack) } label: {
                    Image(systemName: "forward.end.fill")
                        .htzFont(22, weight: .regular)
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("下一集")
                Spacer()
                Button { showTimer = true } label: {
                    Image(systemName: store.sleepTimer == nil ? "alarm" : "alarm.fill")
                        .htzFont(20, weight: .regular)
                        .foregroundColor(store.sleepTimer == nil ? PlayerPalette.icon : PlayerPalette.gold)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("定时关闭")
            }
            .foregroundColor(PlayerPalette.icon)
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
        .padding(.top, 6)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 28))
        .shadow(color: PlayerPalette.goldDeep.opacity(0.14), radius: 14, y: 4)
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .htzFont(13)
                .foregroundColor(selected ? PlayerPalette.goldDeep : PlayerPalette.chipText)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(selected ? PlayerPalette.goldSoft : Color.white, in: Capsule())
                .overlay(Capsule().stroke(selected ? PlayerPalette.gold : PlayerPalette.chipLine, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func panelButton(_ system: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .htzFont(20, weight: .regular)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    static func rateText(_ rate: Double) -> String {
        rate.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.1fx", rate) : String(format: "%gx", rate)
    }

    fileprivate static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "00:00" }
        let total = Int(seconds)
        let hours = total / 3600
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, (total % 3600) / 60, total % 60)
        }
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

/// Lyrics follow the playback position (`activeLyricIndex` reads `currentTime`), so they are isolated
/// from the page body for the same reason as `PlayerProgressRow`.
/// 进度条拖动时的预览时间，只在进度条与歌词区之间共享，不触发整个播放页重绘。
private final class ScrubPreview: ObservableObject {
    @Published var time: Double?
}

private struct PlayerLyricSection: View {
    let store: StoreOf<PlayerFeature>
    @ObservedObject var scrubPreview: ScrubPreview

    var body: some View {
        WithPerceptionTracking {
            let previewIndex: Int? = scrubPreview.time.flatMap { t in
                guard !store.lyricLines.isEmpty else { return nil }
                let ms = Int(t * 1000)
                return store.lyricLines.lastIndex { $0.millisecond <= ms }
            }
            if store.lyricLines.isEmpty {
                CoverStage(url: store.currentItem?.imageUrl, isPlaying: store.isPlaying)
            } else {
                LyricPage(
                    lines: store.lyricLines,
                    activeIndex: scrubPreview.time != nil ? previewIndex : store.activeLyricIndex,
                    fontSize: store.lyricFontSize,
                    isScrubbing: scrubPreview.time != nil,
                    onSelect: { store.send(.seek($0)) }
                )
                .equatable()
                // 歌词直接落在纸色底上，上下两端渐隐。
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.1),
                            .init(color: .black, location: 0.9),
                            .init(color: .clear, location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
        }
    }
}

/// 没有歌词时放大封面。播放时略微放大，暂停时收回。
private struct CoverStage: View {
    let url: URL?
    let isPlaying: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let side = max(0, min(geo.size.width * 0.82, geo.size.height - 72))
            VStack(spacing: 24) {
                HTZRemoteImage(url, radius: 20)
                    .frame(width: side, height: side)
                    .shadow(color: PlayerPalette.shadow.opacity(isPlaying ? 0.28 : 0.14), radius: isPlaying ? 24 : 12, y: 10)
                    .scaleEffect(isPlaying || reduceMotion ? 1 : 0.92)
                    .animation(.spring(response: 0.5, dampingFraction: 0.7), value: isPlaying)
                Text("暂无歌词")
                    .htzFont(13)
                    .foregroundColor(PlayerPalette.label)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

/// The time-varying part of the player (position label, slider, ±15s). It lives in its own view so the
/// 4 Hz position updates only re-render this row — not the whole page. Re-evaluating the parent body
/// that often rebuilt the navigation bar items and swallowed taps on the back button.
private struct PlayerProgressRow: View {
    let store: StoreOf<PlayerFeature>
    @ObservedObject var scrubPreview: ScrubPreview

    var body: some View {
        WithPerceptionTracking {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Button {
                        store.send(.seek(max(0, store.currentTime - 15)))
                    } label: {
                        Image(systemName: "gobackward.15")
                            .htzFont(21, weight: .regular)
                            .foregroundColor(PlayerPalette.icon)
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("快退15秒")
                    PlaybackSlider(
                        time: store.currentTime,
                        duration: store.duration,
                        onPreview: { scrubPreview.time = $0 },
                        onSeek: { store.send(.seek($0)) }
                    )
                    Button {
                        store.send(.seek(min(store.duration, store.currentTime + 15)))
                    } label: {
                        Image(systemName: "goforward.15")
                            .htzFont(21, weight: .regular)
                            .foregroundColor(PlayerPalette.icon)
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("快进15秒")
                }
                HStack {
                    Text(FullPlayerView.clock(scrubPreview.time ?? store.currentTime))
                    Spacer()
                    Text(FullPlayerView.clock(store.duration))
                }
                .htzFont(11)
                .foregroundColor(PlayerPalette.label)
                .padding(.horizontal, 48)
                .offset(y: -6)
            }
            .padding(.horizontal, 12)
            .onChange(of: store.currentItem?.id) { _ in scrubPreview.time = nil }
        }
    }
}

private struct PlaybackSlider: UIViewRepresentable {
    var time: Double
    var duration: Double
    var onPreview: (Double?) -> Void
    var onSeek: (Double) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPreview: onPreview, onSeek: onSeek)
    }

    func makeUIView(context: Context) -> UISlider {
        let slider = UISlider()
        slider.minimumTrackTintColor = UIColor(red: 192 / 255, green: 138 / 255, blue: 75 / 255, alpha: 1)
        slider.maximumTrackTintColor = UIColor(red: 233 / 255, green: 225 / 255, blue: 213 / 255, alpha: 1)
        slider.setThumbImage(Self.thumbImage(), for: .normal)
        slider.setThumbImage(Self.thumbImage(), for: .highlighted)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.ended(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        return slider
    }

    /// 白底金边的圆点，与安卓进度条滑块一致。
    private static func thumbImage() -> UIImage {
        let size = CGSize(width: 18, height: 18)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 1.5, dy: 1.5)
            UIColor.white.setFill()
            ctx.cgContext.fillEllipse(in: rect)
            UIColor(red: 192 / 255, green: 138 / 255, blue: 75 / 255, alpha: 1).setStroke()
            ctx.cgContext.setLineWidth(3)
            ctx.cgContext.strokeEllipse(in: rect.insetBy(dx: 0.5, dy: 0.5))
        }
    }

    func updateUIView(_ slider: UISlider, context: Context) {
        context.coordinator.onPreview = onPreview
        context.coordinator.onSeek = onSeek
        // 时长还没到：上限不能退化成 1，否则 time>1 会画成终点。
        guard duration > 1 else {
            if slider.maximumValue != 1 { slider.maximumValue = 1 }
            guard !slider.isTracking, !context.coordinator.isScrubbing else { return }
            if slider.value != 0 { slider.setValue(0, animated: false) }
            return
        }
        let upper = Float(duration)
        if slider.maximumValue != upper {
            slider.maximumValue = upper
        }
        guard !slider.isTracking else { return }
        if context.coordinator.isScrubbing {
            DispatchQueue.main.async { context.coordinator.finish(slider) }
            return
        }
        let next = Float(min(max(time, 0), duration))
        if abs(slider.value - next) > 0.05 {
            slider.setValue(next, animated: false)
        }
    }

    final class Coordinator: NSObject {
        var onPreview: (Double?) -> Void
        var onSeek: (Double) -> Void
        private(set) var isScrubbing = false

        init(onPreview: @escaping (Double?) -> Void, onSeek: @escaping (Double) -> Void) {
            self.onPreview = onPreview
            self.onSeek = onSeek
        }

        @objc func changed(_ slider: UISlider) {
            guard slider.isTracking else {
                finish(slider)
                return
            }
            isScrubbing = true
            onPreview(Double(slider.value))
        }

        @objc func ended(_ slider: UISlider) {
            finish(slider)
        }

        func finish(_ slider: UISlider) {
            guard isScrubbing else { return }
            isScrubbing = false
            onSeek(Double(slider.value))
            onPreview(nil)
        }
    }
}

private struct LyricPage: View, Equatable {
    let lines: [LyricLine]
    let activeIndex: Int?
    let fontSize: Double
    let isScrubbing: Bool
    let onSelect: (Double) -> Void
    @State private var follow = true
    @State private var followToken = 0

    static func == (lhs: LyricPage, rhs: LyricPage) -> Bool {
        lhs.activeIndex == rhs.activeIndex
            && lhs.fontSize == rhs.fontSize
            && lhs.lines.count == rhs.lines.count
            && lhs.lines.first?.millisecond == rhs.lines.first?.millisecond
            && lhs.lines.last?.millisecond == rhs.lines.last?.millisecond
    }

    private var linesIdentity: String {
        "\(lines.count)-\(lines.first?.millisecond ?? -1)-\(lines.last?.millisecond ?? -1)"
    }

    var body: some View {
        GeometryReader { geo in
            WithPerceptionTracking {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 26) {
                            Color.clear.frame(height: geo.size.height * 0.42)
                            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                                Text(line.text)
                                    .font(.system(size: fontSize, weight: index == activeIndex ? .semibold : .regular))
                                    .foregroundColor(index == activeIndex ? PlayerPalette.lyricActive : PlayerPalette.sub)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        follow = true
                                        onSelect(line.time)
                                    }
                                    .id(index)
                            }
                            Color.clear.frame(height: geo.size.height * 0.42)
                        }
                        .padding(.horizontal, 28)
                    }
                    .onAppear {
                        guard let activeIndex else { return }
                        proxy.scrollTo(activeIndex, anchor: .center)
                    }
                    .onChange(of: activeIndex) { index in
                        guard let index else { return }
                        if isScrubbing {
                            follow = true
                            withAnimation(.easeOut(duration: 0.12)) {
                                proxy.scrollTo(index, anchor: .center)
                            }
                        } else if follow {
                            withAnimation(.easeInOut(duration: 0.55)) {
                                proxy.scrollTo(index, anchor: .center)
                            }
                        }
                    }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 12)
                            .onChanged { _ in follow = false }
                            .onEnded { _ in
                                followToken += 1
                                let token = followToken
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                                    if token == followToken { follow = true }
                                }
                            }
                    )
                }
                .id(linesIdentity)
            }
        }
    }
}

/// 播放列表，对照安卓 `layout_pop_playlist` / `PopPlayListAdapter`：标题 + 数量、排序与播放模式、
/// 带封面/时长/下载/收藏的列表、底部「取消」。点某一行不关闭列表：当前这集在播就暂停，否则播放它。
private struct PlaylistSheet: View {
    let store: StoreOf<PlayerFeature>
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        WithPerceptionTracking {
            VStack(spacing: 0) {
                header
                Rectangle().fill(PlayerPalette.line).frame(height: 1)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            // 搜索结果队列可能同一集出现多次（不同歌词时间），不能用 track.id 当 ForEach 身份。
                            ForEach(Array(store.queue.enumerated()), id: \.offset) { index, track in
                                PlaylistRow(
                                    track: track,
                                    isCurrent: index == store.index,
                                    isPlaying: index == store.index && store.isPlaying,
                                    isDownloaded: store.downloadedIDs.contains(track.id),
                                    isFavorite: store.queueFavorites[track.id] != nil,
                                    onTap: { tap(index) },
                                    onDownload: { store.send(.downloadTrack(index)) },
                                    onFavorite: { store.send(.toggleQueueFavorite(index)) }
                                )
                                .id(index)
                            }
                        }
                    }
                    .onAppear {
                        if store.queue.indices.contains(store.index) {
                            proxy.scrollTo(store.index, anchor: .top)
                        }
                    }
                }
                Button { dismiss() } label: {
                    Text("取消")
                        .htzFont(15)
                        .foregroundColor(PlayerPalette.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(PlayerPalette.sheetFill, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 12)
            }
            .background(Color.white)
            .htzToast(Binding(get: { store.toast }, set: { store.send(.toastChanged($0)) }))
            .onAppear { store.send(.playlistAppeared) }
            .onDisappear { store.send(.playlistDisappeared) }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("播放列表")
                .htzFont(18, weight: .bold)
                .foregroundColor(PlayerPalette.ink)
            Text("\(store.queue.count)")
                .htzFont(14)
                .foregroundColor(PlayerPalette.sub)
            Spacer()
            headerChip(
                system: store.isQueueDescending ? "arrow.down" : "arrow.up",
                title: store.isQueueDescending ? "倒序" : "正序"
            ) { store.send(.reverseQueue) }
            headerChip(system: store.playMode.systemImage, title: store.playMode.shortTitle) {
                store.send(.cyclePlayMode)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 12)
    }

    private func headerChip(system: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: system)
                    .htzFont(12, weight: .semibold)
                Text(title)
                    .htzFont(12)
            }
            .foregroundColor(PlayerPalette.chipText)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(PlayerPalette.bg, in: Capsule())
            .overlay(Capsule().stroke(PlayerPalette.chipLine, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func tap(_ index: Int) {
        if index == store.index {
            store.send(store.isPlaying ? .pauseButtonTapped : .playButtonTapped)
        } else {
            store.send(.selectTrack(index))
        }
    }
}

public struct PlaylistCorners: ViewModifier {
    public init() {}

    public func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.presentationCornerRadius(28).presentationBackground(Color.white)
        } else {
            content
        }
    }
}

private struct PlaylistRow: View {
    let track: QueueTrack
    let isCurrent: Bool
    let isPlaying: Bool
    let isDownloaded: Bool
    let isFavorite: Bool
    let onTap: () -> Void
    let onDownload: () -> Void
    let onFavorite: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onTap) {
                HStack(spacing: 10) {
                    cover
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title)
                            .htzFont(14, weight: isCurrent ? .bold : .regular)
                            .foregroundColor(isCurrent ? PlayerPalette.goldDeep : PlayerPalette.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if let duration = track.duration {
                            Text(FullPlayerView.clock(Double(duration)))
                                .htzFont(11)
                                .foregroundColor(PlayerPalette.sub)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onDownload) {
                Image(systemName: isDownloaded ? "checkmark.circle.fill" : "arrow.down.to.line")
                    .htzFont(16)
                    .foregroundColor(isDownloaded ? PlayerPalette.gold : PlayerPalette.icon)
                    .frame(width: 34, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onFavorite) {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .htzFont(17)
                    .foregroundColor(isFavorite ? PlayerPalette.gold : PlayerPalette.icon)
                    .frame(width: 34, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(isCurrent ? PlayerPalette.rowSelected : Color.clear)
        )
        .padding(.horizontal, 10)
        .padding(.vertical, 1)
    }

    private var cover: some View {
        ZStack {
            HTZRemoteImage(track.imageUrl, radius: 9)
                .frame(width: 44, height: 44)
            if isCurrent {
                Color.black.opacity(0.28)
                Image(systemName: isPlaying ? "waveform" : "play.fill")
                    .htzFont(15, weight: .bold)
                    .foregroundColor(.white)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 9))
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

enum PlayerPalette {
    static let title = Color(red: 77 / 255, green: 77 / 255, blue: 77 / 255)
    static let label = Color(red: 154 / 255, green: 154 / 255, blue: 154 / 255)
    static let orange = Color(red: 1, green: 0.48, blue: 0.18)

    // 播放页：暖纸色底 + 金色强调（与安卓 player_* 色值一致）
    static let bg = Color(red: 247 / 255, green: 243 / 255, blue: 236 / 255)
    static let icon = Color(red: 92 / 255, green: 83 / 255, blue: 75 / 255)
    static let ink = Color(red: 58 / 255, green: 51 / 255, blue: 45 / 255)
    static let gold = Color(red: 192 / 255, green: 138 / 255, blue: 75 / 255)
    static let goldDeep = Color(red: 176 / 255, green: 120 / 255, blue: 48 / 255)
    static let goldSoft = Color(red: 244 / 255, green: 231 / 255, blue: 211 / 255)
    static let line = Color(red: 238 / 255, green: 231 / 255, blue: 219 / 255)
    static let chipText = Color(red: 122 / 255, green: 106 / 255, blue: 88 / 255)
    static let chipLine = Color(red: 230 / 255, green: 221 / 255, blue: 208 / 255)
    static let lyric = Color(red: 163 / 255, green: 154 / 255, blue: 143 / 255)
    static let lyricActive = Color(red: 46 / 255, green: 38 / 255, blue: 32 / 255)

    // 弹窗 / 迷你条
    static let sub = Color(red: 140 / 255, green: 131 / 255, blue: 121 / 255)
    static let sheetFill = Color(red: 246 / 255, green: 241 / 255, blue: 232 / 255)
    static let rowSelected = Color(red: 249 / 255, green: 242 / 255, blue: 230 / 255)
    static let ringTrack = Color(red: 239 / 255, green: 229 / 255, blue: 213 / 255)
    static let barLine = Color(red: 237 / 255, green: 229 / 255, blue: 217 / 255)
    static let shadow = Color(red: 144 / 255, green: 96 / 255, blue: 40 / 255)
    static let goldGradient = LinearGradient(
        colors: [Color(red: 221 / 255, green: 170 / 255, blue: 102 / 255), Color(red: 188 / 255, green: 130 / 255, blue: 68 / 255)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}


// MARK: - 定时关闭（对齐安卓 dialog_sleep_timer / dialog_custom_sleep_timer）

private struct SleepSheetHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct SleepTimerSheet: View {
    let timer: SleepTimer?
    let onSelect: (SleepTimer?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var showCustom = false
    @State private var hours = 0
    @State private var minutes = 45
    @State private var height: CGFloat = 360

    private static let ink = PlayerPalette.ink
    private static let hint = PlayerPalette.sub
    private static let grey = PlayerPalette.sheetFill

    var body: some View {
        Group {
            if showCustom { customPage } else { mainPage }
        }
        .padding(.horizontal, 20)
        .padding(.top, 28)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity)
        .background(GeometryReader { Color.clear.preference(key: SleepSheetHeightKey.self, value: $0.size.height) })
        .onPreferenceChange(SleepSheetHeightKey.self) { height = $0 }
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
    }

    // MARK: 主面板

    private var mainPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("定时")
                .htzFont(18, weight: .bold)
                .foregroundColor(Self.ink)
                .frame(maxWidth: .infinity)
            Text("设置定时关闭")
                .htzFont(15)
                .foregroundColor(Self.ink)
                .padding(.top, 18)
            sectionTitle("按时间")
            HStack(spacing: 8) {
                ForEach([15, 30, 60, 90], id: \.self) { value in
                    optionButton("\(value)分", selected: isMinutes(value)) { apply(.minutes(value)) }
                }
                optionButton("自定义", selected: isCustomMinutes) { openCustom() }
            }
            .padding(.top, 10)
            sectionTitle("按集数")
            HStack(spacing: 8) {
                optionButton("播完本集", selected: timer == .episodes(1)) { apply(.episodes(1)) }
                ForEach([2, 3, 5], id: \.self) { count in
                    optionButton("播完\(count)集", selected: timer == .episodes(count)) { apply(.episodes(count)) }
                }
            }
            .padding(.top, 10)
            if timer != nil {
                Button { apply(nil) } label: {
                    Text("取消定时")
                        .htzFont(15)
                        .foregroundColor(Self.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(Self.grey, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 22)
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .htzFont(14)
            .foregroundColor(Self.hint)
            .padding(.top, 18)
    }

    private func optionButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .htzFont(13)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .fontWeight(selected ? .bold : .regular)
                .foregroundColor(selected ? .white : PlayerPalette.icon)
                .padding(.horizontal, 2)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(selected ? PlayerPalette.gold : PlayerPalette.bg, in: Capsule())
                .overlay(Capsule().stroke(selected ? PlayerPalette.gold : PlayerPalette.chipLine, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func isMinutes(_ value: Int) -> Bool {
        if case .minutes(value) = timer { return true }
        return false
    }

    private var isCustomMinutes: Bool {
        if case let .minutes(value) = timer { return ![15, 30, 60, 90].contains(value) }
        return false
    }

    private func apply(_ value: SleepTimer?) {
        onSelect(value)
        dismiss()
    }

    // MARK: 自定义时间

    private func openCustom() {
        var total = 45
        if case let .minutes(value) = timer { total = value }
        total = max(1, min(12 * 60, total))
        hours = total / 60
        minutes = total % 60
        showCustom = true
    }

    private var customPage: some View {
        VStack(spacing: 0) {
            Text("自定义时间")
                .htzFont(18, weight: .bold)
                .foregroundColor(Self.ink)
            Text("选择定时关闭时间")
                .htzFont(13)
                .foregroundColor(Self.hint)
                .padding(.top, 8)
            HStack(spacing: 0) {
                wheel("小时", selection: $hours, range: 0...12, padded: false)
                Rectangle().fill(PlayerPalette.line).frame(width: 1, height: 120)
                wheel("分钟", selection: $minutes, range: 0...59, padded: true)
            }
            .padding(.top, 18)
            HStack(spacing: 12) {
                Button {
                    apply(.minutes(max(1, hours * 60 + minutes)))
                } label: {
                    Text("确定")
                        .htzFont(15)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(PlayerPalette.goldGradient, in: Capsule())
                }
                Button { dismiss() } label: {
                    Text("取消")
                        .htzFont(15)
                        .foregroundColor(Self.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(Self.grey, in: Capsule())
                }
            }
            .buttonStyle(.plain)
            .padding(.top, 20)
        }
    }

    private func wheel(_ title: String, selection: Binding<Int>, range: ClosedRange<Int>, padded: Bool) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .htzFont(14)
                .foregroundColor(Self.ink)
            Picker(title, selection: selection) {
                ForEach(Array(range), id: \.self) { value in
                    Text(padded ? String(format: "%02d", value) : "\(value)").tag(value)
                }
            }
            .pickerStyle(.wheel)
            .frame(height: 150)
            .clipped()
        }
        .frame(maxWidth: .infinity)
    }
}
