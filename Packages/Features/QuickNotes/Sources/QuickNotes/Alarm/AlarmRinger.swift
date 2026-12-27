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
/// (never longer than the selected clip), and `stop()` silences it at once.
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

    private var activeTimer: String?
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
        count: Int = 1,
        audio: AlarmAudio? = nil,
        ignoresSilentSwitch: Bool = false
    ) {
        stop()
        ringing = Ringing(name: name, audioTitle: audio?.itemTitle)
        if vibrates { AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) }
        if let tone {
            play(tone: tone, volume: volume, seconds: seconds, count: count,
                 ignoresSilentSwitch: ignoresSilentSwitch)
        } else {
            // 没铃声也留一会儿横幅，方便关掉或等专辑开播。
            scheduleStop(after: seconds)
        }
        if let audio { onPlayAudio?(audio) }
    }

    /// 试听: just the sound, no banner and no vibration.
    public func preview(tone: AlarmTone, volume: Double, count: Int = 1, ignoresSilentSwitch: Bool = false) {
        guard ringing == nil else { return }
        stop()
        play(tone: tone, volume: volume, seconds: tone.duration(count: count), count: count,
             ignoresSilentSwitch: ignoresSilentSwitch)
    }

    func stopTimer(_ id: UUID) {
        if activeTimer == id.uuidString { stop() }
    }

    func stopPreview() {
        if ringing == nil { stop() }
    }

    public func stop() {
        stopTask?.cancel()
        stopTask = nil
        player?.stop()
        player = nil
        ringing = nil
        activeTimer = nil
        restoreSession?()
        restoreSession = nil
    }

    /// Called for a notification that arrives while the app is open. Returns true when it was an alarm.
    @discardableResult
    public func handleForeground(userInfo: [AnyHashable: Any]) -> Bool {
        guard userInfo["alarmID"] != nil else { return false }
        let timerID = userInfo["timerID"] as? String
        if let timerID, PracticeTimer.current.id.uuidString != timerID { return true }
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
            count: userInfo["count"] as? Int ?? 1,
            audio: Self.audio(from: userInfo),
            // 计时是学员刚刚亲手开的，静音键打开也要响。
            ignoresSilentSwitch: timerID != nil
        )
        activeTimer = timerID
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

    private func play(tone: AlarmTone, volume: Double, seconds: Double, count: Int, ignoresSilentSwitch: Bool) {
        guard let url = AlarmTones.url(for: tone, count: count), let player = try? AVAudioPlayer(contentsOf: url) else {
            // Nothing to play: still clear the banner after the ring time.
            scheduleStop(after: seconds)
            return
        }
        prepareSession(ignoresSilentSwitch: ignoresSilentSwitch)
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

    /// 正在播专辑时不改会话。否则闹钟用 `.ambient`（遵循静音开关，和后台本地通知一致），
    /// 计时器用 `.playback`。两种都和别的声音混播。
    private func prepareSession(ignoresSilentSwitch: Bool) {
        let session = AVAudioSession.sharedInstance()
        guard session.category != .playback else { return }
        let previous = (session.category, session.mode, session.categoryOptions)
        try? session.setCategory(ignoresSilentSwitch ? .playback : .ambient, mode: .default, options: [.mixWithOthers])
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
                        .htzFont(18)
                        .foregroundColor(HTZColor.statsAccent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ringing.name)
                            .htzFont(16, weight: .semibold)
                            .foregroundColor(HTZColor.navTitle)
                        Text(ringing.audioTitle.map { "正在播放：\($0)" } ?? "到点了")
                            .htzFont(12)
                            .foregroundColor(HTZColor.hint)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button("关闭") { ringer.stop() }
                        .htzFont(15, weight: .medium)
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
        // 计时器和日课提醒（宽两秒的归零提醒等）带着 `htznext://quicknotes/…`，点开直接到对应页面。
        if let text = userInfo["link"] as? String, let url = URL(string: text), QuickNotesLink(url: url) != nil {
            UIApplication.shared.open(url)
            return
        }
        AlarmRinger.shared.handleNotificationTap(userInfo: userInfo)
    }

    /// Refill the local notifications (app launch, coming back, an alarm or a reminder just fired):
    /// the alarms, and 宽两秒's 归零提醒 (it depends on today's count, so it is re-planned every time).
    static func rescheduleAlarms() async {
        _ = await AlarmClient.liveValue.reschedule()
        await WaitReminderNotifier.shared.reschedule()
    }
}
