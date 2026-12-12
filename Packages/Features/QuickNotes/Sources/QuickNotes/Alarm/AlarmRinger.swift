import AVFoundation
import AudioToolbox
import DesignSystem
import SwiftUI
import UserNotifications
import QuickNotesCore

/// Rings an alarm while the app is open, at the alarm's own volume.
///
/// While the app is open the system hides the notification, so this plays the tone itself: volume is
/// set on the player (independent of the player in the album), it stops after the alarm's ring seconds
/// (never longer than the 2-second tone), and `stop()` silences it at once.
@MainActor
public final class AlarmRinger: ObservableObject {
    public static let shared = AlarmRinger()

    public struct Ringing: Equatable, Identifiable {
        public let id = UUID()
        public let name: String
        public let audioTitle: String?

        public init(name: String, audioTitle: String? = nil) {
            self.name = name
            self.audioTitle = audioTitle
        }
    }

    @Published public private(set) var ringing: Ringing?
    /// 由 App 壳注入：闹钟关联了专辑音频时，前台响铃或点击通知后触发播放。
    public var onPlayAudio: (@MainActor (AlarmAudio) -> Void)?

    private var player: AVAudioPlayer?
    private var stopTask: Task<Void, Never>?
    private var restoreSession: (() -> Void)?

    private init() {}

    /// A real ring: sound (optional), vibration and the "关闭" banner.
    public func ring(
        name: String,
        tone: AlarmTone?,
        volume: Double,
        vibrates: Bool,
        seconds: Double,
        audio: AlarmAudio? = nil
    ) {
        stop()
        ringing = Ringing(name: name, audioTitle: audio?.itemTitle)
        if vibrates { AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) }
        if let tone {
            play(tone: tone, volume: volume, seconds: seconds)
        } else {
            // 没铃声也留一会儿横幅，方便关掉或等专辑开播。
            scheduleStop(after: seconds)
        }
        if let audio { onPlayAudio?(audio) }
    }

    /// 试听: just the sound, no banner and no vibration.
    public func preview(tone: AlarmTone, volume: Double) {
        stop()
        play(tone: tone, volume: volume, seconds: AlarmLimits.toneSeconds)
    }

    public func stop() {
        stopTask?.cancel()
        stopTask = nil
        player?.stop()
        player = nil
        ringing = nil
        restoreSession?()
        restoreSession = nil
    }

    /// Called for a notification that arrives while the app is open. Returns true when it was an alarm.
    @discardableResult
    public func handleForeground(userInfo: [AnyHashable: Any]) -> Bool {
        guard userInfo["alarmID"] != nil else { return false }
        let toneRaw = userInfo["tone"] as? String
        let tone: AlarmTone? = {
            guard let toneRaw, !toneRaw.isEmpty else { return nil }
            return AlarmTone(rawValue: toneRaw)
        }()
        ring(
            name: (userInfo["name"] as? String) ?? "闹钟",
            tone: tone,
            volume: (userInfo["volume"] as? Double) ?? 0.6,
            vibrates: (userInfo["vibrates"] as? Bool) ?? true,
            seconds: (userInfo["seconds"] as? Double) ?? AlarmLimits.defaultRingSeconds,
            audio: Self.audio(from: userInfo)
        )
        return true
    }

    /// 用户在后台/锁屏点击闹钟通知打开 App：若该闹钟关联了专辑音频，立即播放。
    @discardableResult
    public func handleNotificationTap(userInfo: [AnyHashable: Any]) -> Bool {
        guard userInfo["alarmID"] != nil else { return false }
        if let audio = Self.audio(from: userInfo) {
            onPlayAudio?(audio)
        }
        return true
    }

    nonisolated static func audio(from userInfo: [AnyHashable: Any]) -> AlarmAudio? {
        guard let albumId = userInfo["albumId"] as? String, !albumId.isEmpty,
              let itemId = userInfo["itemId"] as? String, !itemId.isEmpty else {
            return nil
        }
        return AlarmAudio(
            albumId: albumId,
            albumTitle: (userInfo["albumTitle"] as? String) ?? "",
            itemId: itemId,
            itemTitle: (userInfo["itemTitle"] as? String) ?? ""
        )
    }

    private func play(tone: AlarmTone, volume: Double, seconds: Double) {
        guard let url = AlarmTones.url(for: tone), let player = try? AVAudioPlayer(contentsOf: url) else {
            // Nothing to play: still clear the banner after the ring time.
            scheduleStop(after: seconds)
            return
        }
        prepareSession()
        player.volume = Float(min(max(volume, AlarmLimits.volumeRange.lowerBound), AlarmLimits.volumeRange.upperBound))
        player.currentTime = 0
        player.play()
        self.player = player
        // Never longer than the tone itself.
        scheduleStop(after: min(seconds, player.duration))
    }

    private func scheduleStop(after seconds: Double) {
        stopTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0.1) * 1_000_000_000) + 200_000_000)
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    /// Rings must be heard even with the silent switch on. If an album is playing its session is already
    /// `.playback`, so leave it alone; otherwise borrow one and give it back afterwards.
    private func prepareSession() {
        let session = AVAudioSession.sharedInstance()
        guard session.category != .playback else { return }
        let previous = (session.category, session.mode, session.categoryOptions)
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)
        restoreSession = {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            try? session.setCategory(previous.0, mode: previous.1, options: previous.2)
        }
    }
}

/// The banner shown on top of the app while an alarm rings.
public struct AlarmRingingOverlay: View {
    @ObservedObject private var ringer = AlarmRinger.shared

    public init() {}

    public var body: some View {
        Group {
            if let ringing = ringer.ringing {
                HStack(spacing: 12) {
                    Image(systemName: "bell.fill")
                        .font(.system(size: 18))
                        .foregroundColor(HTZColor.statsAccent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ringing.name)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(HTZColor.navTitle)
                        Text(ringing.audioTitle.map { "正在播放：\($0)" } ?? "到点了")
                            .font(.system(size: 12))
                            .foregroundColor(HTZColor.hint)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button("关闭") { ringer.stop() }
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 18)
                        .frame(height: 34)
                        .background(Capsule().fill(HTZColor.statsAccent))
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(HTZColor.card)
                .clipShape(RoundedRectangle(cornerRadius: HTZRadius.lg, style: .continuous))
                .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: ringer.ringing)
    }
}

public extension QuickNotesApp {
    /// For the app's `UNUserNotificationCenterDelegate`: a notification arrived while the app is open.
    /// Alarms ring through `AlarmRinger`; the system banner is never shown for them.
    @MainActor
    static func handleForegroundNotification(userInfo: [AnyHashable: Any]) {
        AlarmRinger.shared.handleForeground(userInfo: userInfo)
    }

    /// 用户点击通知打开 App 时调用，若闹钟关联了专辑音频则自动开始播放。
    @MainActor
    static func handleNotificationTap(userInfo: [AnyHashable: Any]) {
        if AlarmRinger.shared.handleNotificationTap(userInfo: userInfo) { return }
        // 日课提醒（宽两秒的归零提醒等）带着 `htznext://quicknotes/…`，点开直接到对应页面。
        if let text = userInfo["link"] as? String, let url = URL(string: text), QuickNotesLink(url: url) != nil {
            UIApplication.shared.open(url)
        }
    }

    /// Refill the local notifications (app launch, coming back, an alarm or a reminder just fired):
    /// the alarms, and 宽两秒's 归零提醒 (it depends on today's count, so it is re-planned every time).
    static func rescheduleAlarms() async {
        _ = await AlarmClient.liveValue.reschedule()
        await WaitReminderNotifier.shared.reschedule()
    }
}
