import SwiftUI

/// 应用内字号三档（与 H5 `htz_font_scale` 同名同值）。
public enum HTZFontScale: String, CaseIterable, Sendable, Equatable {
    case standard
    case large
    case xlarge

    public var label: String {
        switch self {
        case .standard: return "标准"
        case .large: return "较大"
        case .xlarge: return "更大"
        }
    }

    public var multiplier: CGFloat {
        switch self {
        case .standard: return 1
        case .large: return 1.18
        case .xlarge: return 1.35
        }
    }

    public static func resolve(_ raw: String?) -> HTZFontScale {
        guard let raw, let value = HTZFontScale(rawValue: raw) else { return .standard }
        return value
    }
}

private struct HTZFontScaleKey: EnvironmentKey {
    static let defaultValue: HTZFontScale = .standard
}

public extension EnvironmentValues {
    var htzFontScale: HTZFontScale {
        get { self[HTZFontScaleKey.self] }
        set { self[HTZFontScaleKey.self] = newValue }
    }
}

public enum HTZFont {
    /// 按指定档位缩放的系统字体（Environment 读不到时用）。
    public static func system(
        _ size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default,
        scale: HTZFontScale
    ) -> Font {
        .system(size: size * scale.multiplier, weight: weight, design: design)
    }
}

private struct HTZFontModifier: ViewModifier {
    @Environment(\.htzFontScale) private var scale
    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design

    func body(content: Content) -> some View {
        content.font(HTZFont.system(size, weight: weight, design: design, scale: scale))
    }
}

public extension View {
    /// 跟随应用内字号三档放大的系统字体。
    func htzFont(
        _ size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> some View {
        modifier(HTZFontModifier(size: size, weight: weight, design: design))
    }
}
