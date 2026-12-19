import Foundation

/// 由讲解字幕算出「正式播放」的起点，以及末句确实结束的时刻（对齐 Android `LyricPlaybackWindow`）。
///
/// 只有首句正文存在时才允许跳片头；只有末句自身带结束时间，或末句之后存在更晚的空时间戳
/// （LRC 用来标记上一句结束）时才允许跳片尾。两者都没有时不自动跳片尾，整段播到自然结束。
public struct LyricPlaybackWindow: Equatable, Sendable {
    public static let none = LyricPlaybackWindow(hasBody: false, bodyStartMs: 0, hasOutroEnd: false, outroStartMs: 0)

    public let hasBody: Bool
    /// 第一句正文开始时，播放器上的位置（毫秒，已算上 `[offset:]`）。
    public let bodyStartMs: Int
    /// 末句有可靠的结束时刻。
    public let hasOutroEnd: Bool
    /// 末句结束、可以离开这一集的播放位置（毫秒）。
    public let outroStartMs: Int

    public init(hasBody: Bool, bodyStartMs: Int, hasOutroEnd: Bool, outroStartMs: Int) {
        self.hasBody = hasBody
        self.bodyStartMs = bodyStartMs
        self.hasOutroEnd = hasOutroEnd
        self.outroStartMs = outroStartMs
    }

    public enum Decision: Equatable, Sendable {
        case none
        case seek(Double)
        case next
    }

    public struct Cue: Equatable, Sendable {
        public let startMs: Int
        public let endMs: Int
        public let text: String

        public init(startMs: Int, endMs: Int = -1, text: String) {
            self.startMs = startMs
            self.endMs = endMs
            self.text = text
        }
    }

    private static let offsetPrefix = "[offset:"

    public static func parseLrc(_ lrc: String) -> LyricPlaybackWindow {
        guard !lrc.isEmpty else { return .none }
        var offsetMs = 0
        var cues: [Cue] = []

        for rawLine in lrc.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if line.hasPrefix(offsetPrefix) {
                offsetMs = parseOffset(line)
                continue
            }
            let (stamps, contentStart) = leadingStamps(line)
            guard !stamps.isEmpty else { continue }
            let text = contentStart < line.endIndex ? String(line[contentStart...]) : ""
            for stamp in stamps where stamp >= 0 {
                cues.append(Cue(startMs: stamp, endMs: -1, text: text))
            }
        }
        return fromCues(cues, offsetMs: offsetMs)
    }

    public static func fromCues(_ cues: [Cue], offsetMs: Int = 0) -> LyricPlaybackWindow {
        guard !cues.isEmpty else { return .none }
        var byStart: [Int: Cue] = [:]
        for cue in cues where cue.startMs >= 0 {
            byStart[cue.startMs] = cue
        }
        guard !byStart.isEmpty else { return .none }
        let ordered = byStart.values.sorted { $0.startMs < $1.startMs }

        var first: Cue?
        var last: Cue?
        for cue in ordered where hasBodyText(cue.text) {
            if first == nil { first = cue }
            last = cue
        }
        guard let first, let last else { return .none }

        let bodyStart = max(0, first.startMs - offsetMs)
        var rawEnd = -1
        if last.endMs > last.startMs {
            rawEnd = last.endMs
        } else {
            for cue in ordered where cue.startMs > last.startMs && !hasBodyText(cue.text) {
                rawEnd = cue.startMs
                break
            }
        }
        var hasOutro = rawEnd > last.startMs
        var outroStart = 0
        if hasOutro {
            outroStart = rawEnd - offsetMs
            let lastStartOnPlayback = max(0, last.startMs - offsetMs)
            if outroStart <= lastStartOnPlayback {
                hasOutro = false
                outroStart = 0
            }
        }
        return LyricPlaybackWindow(
            hasBody: true,
            bodyStartMs: bodyStart,
            hasOutroEnd: hasOutro,
            outroStartMs: outroStart
        )
    }

    /// 开关关闭时一律不跳。`durationSeconds` 已知且末句结束不早于整段时长时，交给自然播完。
    public func resolve(positionSeconds: Double, durationSeconds: Double, enabled: Bool) -> Decision {
        guard enabled, hasBody else { return .none }
        let positionMs = max(0, Int((positionSeconds * 1000).rounded(.down)))
        let durationMs = max(0, Int((durationSeconds * 1000).rounded(.down)))

        if hasOutroEnd, positionMs >= outroStartMs, (durationMs <= 0 || outroStartMs < durationMs) {
            return .next
        }
        if bodyStartMs > 0, positionMs < bodyStartMs {
            return .seek(Double(bodyStartMs) / 1000.0)
        }
        return .none
    }

    static func hasBodyText(_ text: String) -> Bool {
        !normalize(text).isEmpty
    }

    private static func normalize(_ text: String) -> String {
        var value = text
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = value.first, isEdgePunctuation(first) {
            value.removeFirst()
        }
        if let last = value.last, isEdgePunctuation(last) {
            value.removeLast()
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isEdgePunctuation(_ ch: Character) -> Bool {
        ch == "，" || ch == "！" || ch == "；" || ch == "。" || ch == "、"
    }

    private static func parseOffset(_ line: String) -> Int {
        guard let end = line.lastIndex(of: "]") else { return 0 }
        let start = line.index(line.startIndex, offsetBy: offsetPrefix.count)
        guard start < end else { return 0 }
        return Int(line[start..<end].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    private static func leadingStamps(_ line: String) -> ([Int], String.Index) {
        var stamps: [Int] = []
        var cursor = line.startIndex
        while cursor < line.endIndex, line[cursor] == "[" {
            guard let close = line[cursor...].firstIndex(of: "]") else { break }
            let tokenStart = line.index(after: cursor)
            let token = String(line[tokenStart..<close])
            guard let parsed = parseStamp(token) else { break }
            stamps.append(parsed)
            cursor = line.index(after: close)
        }
        return (stamps, cursor)
    }

    /// 与 Android `TimeUtils.parseInteger` 对齐：两位小数是 10 毫秒，三位是毫秒。
    private static func parseStamp(_ token: String) -> Int? {
        let parts = token.split(whereSeparator: { $0 == ":" || $0 == "." })
        guard parts.count == 3,
              let minute = Int(parts[0]),
              let second = Int(parts[1]),
              let frac = Int(parts[2]),
              minute >= 0, second >= 0, frac >= 0 else {
            return nil
        }
        let millis = parts[2].count == 3 ? frac : frac * 10
        return (minute * 60 + second) * 1000 + millis
    }
}
