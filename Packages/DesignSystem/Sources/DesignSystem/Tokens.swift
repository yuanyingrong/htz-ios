import Foundation

public enum HTZSpacing {
    /// 4pt
    public static let xs: CGFloat = 4
    /// 8pt
    public static let sm: CGFloat = 8
    /// 16pt
    public static let md: CGFloat = 16
    /// 24pt
    public static let lg: CGFloat = 24
    /// 32pt
    public static let xl: CGFloat = 32
    /// 48pt
    public static let xxl: CGFloat = 48

    /// 页面左右外沿。搜索框、卡片、banner、专辑网格都落在这条线上。
    public static let pageHorizontal: CGFloat = 16
    /// 卡片内边距。卡片里的图标、文字、箭头落在距屏幕边 32pt 的内容线上。
    public static let cardInner: CGFloat = 16
    /// 卡片之间的间距。
    public static let cardGap: CGFloat = 12
    /// 列表行和卡片标题的图标列宽，标题文字因此对齐。
    public static let iconColumn: CGFloat = 24
    /// 最小点击区。视觉可以更小，点击区不能小于这个值。
    public static let minTap: CGFloat = 44
}

public enum HTZRadius {
    /// 4pt
    public static let xs: CGFloat = 4
    /// 8pt — 封面缩略图、角标
    public static let sm: CGFloat = 8
    /// 12pt
    public static let md: CGFloat = 12
    /// 16pt — 卡片、banner
    public static let lg: CGFloat = 16
    /// 24pt
    public static let xl: CGFloat = 24

    /// 卡片、banner 的圆角。
    public static let card: CGFloat = 16
    /// 封面缩略图、角标的圆角。
    public static let thumbnail: CGFloat = 8
}

/// 首页和列表上的字号档。标题靠字重分层，不靠再加大一号。
public enum HTZType {
    public static let pageTitle: CGFloat = 17
    public static let cardTitle: CGFloat = 16
    public static let body: CGFloat = 15
    public static let secondary: CGFloat = 13
    public static let caption: CGFloat = 12
    public static let chevron: CGFloat = 12
}
