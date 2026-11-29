import Foundation

/// 小组件上的字。集中放在一处，方便一起审读，也方便测试检查：
/// 只往上说，不写「还差」「连续」「断」；善本空的一天用中性的话，不催；宽两秒不写成情绪管理。
public enum QuickNotesWidgetCopy {
    public static let signedOut = "请先在黄庭书院登录"
    public static let signedOutShort = "请先登录"

    // 养气功课
    public static let practiceTitle = "养气功课"
    public static let practiceUnit = "分"
    public static let practiceNotRecorded = "今天还没有记录"
    public static func practiceLine(score: Int) -> String { "今日 \(score) 分" }

    // 善本
    public static let deedTitle = "善本"
    public static let deedUnit = "条"
    public static let deedTodayLabel = "今日记录"
    /// 和善本页「今天记下的」空状态同一句：不催。
    public static let deedEmpty = "想记的时候再记，不记也没关系。"
    public static func deedTotal(_ total: Int) -> String { "累计 \(total) 条" }
    public static func deedLine(today: Int) -> String { "今日 \(today) 条" }

    /// 供测试逐条检查措辞。
    public static var allText: [String] {
        [
            signedOut, signedOutShort,
            practiceTitle, practiceUnit, practiceNotRecorded, practiceLine(score: 72),
            deedTitle, deedUnit, deedTodayLabel, deedEmpty, deedTotal(120), deedLine(today: 3),
        ] + (0...100).map { ScoreCopy.phrase(for: $0) }
    }
}
