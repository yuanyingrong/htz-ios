import DesignSystem
import SwiftUI
import QuickNotesCore

/// 黄庭禅观察表 side text, transcribed from the course sheet.
public enum ObservationGuide {
    public static let steps = [
        "认识心情（正处于什么情绪的当下）。",
        "感觉心情的位置（黄庭、心头、心轮）。",
        "看清心情的组合（酸痛麻痒冷热起伏）。",
        "看清心头气机的无相（听之以气）。",
        "任心头能量得其自在（观自在，而非观不在）。",
    ]

    public static let features = [
        "虽然「道心」跨越位置的限制，但那充满情绪挂碍的「人心」却是有位置的。",
        "黄庭禅不走消弭、平抚、转移、想象、导引、激励等时时勤拂拭或人为造作的路线，只是去「感受内心本来具足的那份纯净」，便立即获得安宁。",
        "黄庭禅让你在同一秒中同时拥有人的情感，并且享受觉者的安宁。",
        "黄庭禅让你在同一秒中同时拥有脑袋的思维，也享有觉者的无念。",
        "这学问必需由反复的练习而得，而非由思维或听而得。",
    ]
}

struct ObservationGuideView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                section("解脱情绪捆绑的五大步骤", items: ObservationGuide.steps)
                section("黄庭禅的五大特色", items: ObservationGuide.features)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 40)
        }
        .htzPage("步骤与特色")
    }

    private func section(_ title: String, items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(HTZColor.navTitle)
            ForEach(Array(items.enumerated()), id: \.offset) { index, text in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(index + 1)")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(HTZColor.statsAccent)
                        .frame(width: 18, alignment: .leading)
                    Text(text)
                        .font(.system(size: 15))
                        .foregroundColor(HTZColor.title)
                        .lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }
}
