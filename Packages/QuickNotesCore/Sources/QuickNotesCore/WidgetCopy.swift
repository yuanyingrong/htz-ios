import Foundation

/// 小组件上的字。集中放在一处，方便一起审读，也方便测试检查：
/// 只往上说，不写「还差」「连续」「断」；宽两秒不写成情绪管理。
public enum QuickNotesWidgetCopy {
    public static let signedOut = "请先在黄庭书院登录"
    public static let signedOutShort = "请先登录"

    // 养气功课
    public static let practiceTitle = "养气功课"
    public static let practiceUnit = "分"
    public static let practiceNotRecorded = "今天还没有记录"
    public static func practiceLine(score: Int) -> String { "今日 \(score) 分" }

    /// 供测试逐条检查措辞。
    public static var allText: [String] {
        [
            signedOut, signedOutShort,
            practiceTitle, practiceUnit, practiceNotRecorded, practiceLine(score: 72),
        ] + (0...100).map { ScoreCopy.phrase(for: $0) }
    }
}
