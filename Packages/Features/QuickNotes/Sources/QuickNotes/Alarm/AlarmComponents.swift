import ComposableArchitecture
import DesignSystem
import SwiftUI

// 闹钟和计时器共用的控件，样子只在这里定。

/// 金色 / 灰色的切换块（编辑页「循环｜定点」那一套）。
struct AlarmSegment<Value: Hashable>: View {
    let options: [Value]
    let selected: Value
    let title: (Value) -> String
    let select: (Value) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(options, id: \.self) { value in
                let isSelected = value == selected
                Button { select(value) } label: {
                    Text(title(value))
                        .htzFont(15, weight: isSelected ? .semibold : .regular)
                        .foregroundColor(isSelected ? .white : HTZColor.title)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(
                            RoundedRectangle(cornerRadius: HTZRadius.sm, style: .continuous)
                                .fill(isSelected ? HTZColor.statsAccent : HTZColor.page)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}

/// 铃声列表：打勾表示选中。
struct AlarmToneList: View {
    let selected: AlarmTone?
    let allowsSilence: Bool
    let select: (AlarmTone?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FieldTitle("铃声")
                .padding(.bottom, 4)
            if allowsSilence {
                row("不响铃", selected: selected == nil) { select(nil) }
                HTZDivider()
            }
            ForEach(AlarmTone.allCases, id: \.self) { tone in
                if tone != AlarmTone.allCases.first { HTZDivider() }
                row(tone.title, selected: selected == tone) { select(tone) }
            }
        }
    }

    private func row(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .htzFont(15)
                    .foregroundColor(HTZColor.title)
                Spacer()
                if selected {
                    Image(systemName: "checkmark").foregroundColor(HTZColor.statsAccent)
                }
            }
            .frame(minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct RingCountPicker: View {
    @Binding var count: Int

    var body: some View {
        WithPerceptionTracking {
            VStack(alignment: .leading, spacing: 10) {
                FieldTitle("每次响铃")
                AlarmSegment(options: Array(AlarmLimits.counts), selected: count, title: { "\($0) 声" }) { count = $0 }
            }
        }
    }
}

/// 音量滑块，右上角试听。
struct AlarmVolumeControl: View {
    @Binding var volume: Double
    let preview: () -> Void

    var body: some View {
        WithPerceptionTracking {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    FieldTitle("音量")
                    Spacer()
                    Button("试听", action: preview)
                        .htzFont(14)
                        .foregroundColor(HTZColor.statsAccent)
                        .buttonStyle(.plain)
                }
                HStack(spacing: 10) {
                    Image(systemName: "speaker.fill").htzFont(12).foregroundColor(HTZColor.hint)
                    Slider(value: $volume, in: AlarmLimits.volumeRange)
                        .tint(HTZColor.statsAccent)
                    Image(systemName: "speaker.wave.3.fill").htzFont(12).foregroundColor(HTZColor.hint)
                }
            }
        }
    }
}

/// 「标题　　当前值 ›」一行，点开进下一页。
struct AlarmDisclosureRow: View {
    let title: String
    let value: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .htzFont(15, weight: .medium)
                    .foregroundColor(HTZColor.title)
                Spacer()
                Text(value)
                    .htzFont(15)
                    .foregroundColor(HTZColor.secondary)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .htzFont(12, weight: .semibold)
                    .foregroundColor(HTZColor.hint)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 整行白卡按钮，用于删除、结束这类次要操作。
struct AlarmCardButton: View {
    let title: String
    var color = HTZColor.danger
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .htzFont(15)
                .foregroundColor(color)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(HTZColor.card)
                .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// 通知没开时的暖色提示。
struct AlarmNotice: View {
    let text: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
                .htzFont(14)
                .foregroundColor(HTZColor.title)
            Button("去系统设置打开", action: action)
                .htzFont(14)
                .foregroundColor(HTZColor.statsAccent)
                .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(HTZColor.warm.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }
}

/// 间隔选择：常用值打勾，外加自定义分钟数。`minutes == 0` 表示关闭。
/// 用弹层而不是系统菜单：系统菜单关闭时，整行文字会消失一段时间再出现。
struct MinuteMenu: View {
    let title: String
    let minutes: Int
    let presets: [Int]
    let allowsOff: Bool
    var limit = AlarmLimits.minuteRange.upperBound
    let select: (Int) -> Void
    @State private var showing = false
    @State private var custom = false
    @State private var input = ""
    @FocusState private var inputFocused: Bool
    @Environment(\.htzFontScale) private var fontScale

    private func label(_ value: Int) -> String {
        if value == 0 { return "关闭" }
        return value % 60 == 0 ? "每 \(value / 60) 小时" : "每 \(value) 分钟"
    }

    private var options: [Int] {
        (allowsOff ? [0] : []) + presets.filter { $0 <= limit }
    }

    private var value: Int? {
        Int(input).flatMap { (1...max(1, limit)).contains($0) ? $0 : nil }
    }

    private var sheetHeight: CGFloat {
        if custom { return 220 }
        let rows = options.count + (limit > 0 ? 1 : 0)
        return CGFloat(rows) * (42 * fontScale.multiplier + 1) + 130
    }

    var body: some View {
        AlarmDisclosureRow(title: title, value: label(minutes)) {
            custom = false
            showing = true
        }
        .sheet(isPresented: $showing) {
            NavigationView {
                ScrollView {
                    VStack(spacing: 10) {
                        if custom {
                            TextField("1–\(limit) 分钟", text: $input)
                                .keyboardType(.numberPad)
                                .htzFont(17)
                                .multilineTextAlignment(.center)
                                .focused($inputFocused)
                                .alarmCard()
                        } else {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(options.enumerated()), id: \.element) { index, item in
                                    if index > 0 { HTZDivider() }
                                    option(item)
                                }
                                if limit > 0 {
                                    if !options.isEmpty { HTZDivider() }
                                    Button {
                                        input = minutes == 0 ? "" : String(minutes)
                                        custom = true
                                        inputFocused = true
                                    } label: {
                                        HStack {
                                            Text("自定义…")
                                                .htzFont(15)
                                                .foregroundColor(HTZColor.title)
                                            Spacer()
                                            if minutes > 0 && !options.contains(minutes) {
                                                Text(label(minutes))
                                                    .htzFont(15)
                                                    .foregroundColor(HTZColor.secondary)
                                                Image(systemName: "checkmark")
                                                    .foregroundColor(HTZColor.statsAccent)
                                            } else {
                                                Image(systemName: "chevron.right")
                                                    .htzFont(12, weight: .semibold)
                                                    .foregroundColor(HTZColor.hint)
                                            }
                                        }
                                        .frame(minHeight: 42)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .alarmCard()
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 20)
                }
                .background(HTZColor.page.ignoresSafeArea())
                .navigationTitle(custom ? "\(title)（分钟）" : title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showing = false }
                    }
                    if custom {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("确定") {
                                if let value { select(value) }
                                showing = false
                            }
                            .disabled(value == nil)
                        }
                    }
                }
            }
            .navigationViewStyle(.stack)
            .presentationDetents([.height(sheetHeight), .large])
            .environment(\.htzFontScale, fontScale)
        }
    }

    private func option(_ value: Int) -> some View {
        Button {
            select(value)
            showing = false
        } label: {
            HStack {
                Text(label(value))
                    .htzFont(15)
                    .foregroundColor(HTZColor.title)
                Spacer()
                if value == minutes {
                    Image(systemName: "checkmark").foregroundColor(HTZColor.statsAccent)
                }
            }
            .frame(minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(value == minutes ? .isSelected : [])
    }
}
