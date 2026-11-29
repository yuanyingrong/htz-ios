import DesignSystem
import SwiftUI
import QuickNotesCore

/// 善本 help: what to record, the four 施 with examples, 改过, and who can see it.
enum DeedGuide {
    struct Giving: Equatable {
        let title: String
        let meaning: String
        let examples: String
    }

    static let givings = [
        Giving(
            title: "财施",
            meaning: "用钱、物帮助别人。",
            examples: "给需要的人一点钱或物，请人吃一顿饭，捐一份力，替人付一次车费。"
        ),
        Giving(
            title: "法施",
            meaning: "用道理、知识帮助别人明白。",
            examples: "把学到的好道理讲给人听，帮人把难处想明白，教人一项本事，写下一段对人有益的话。"
        ),
        Giving(
            title: "无畏施",
            meaning: "让别人少一些害怕和不安。",
            examples: "人害怕时陪着，安慰、鼓励，替弱小的人说句公道话，帮人从慌乱里稳下来。"
        ),
        Giving(
            title: "方便施",
            meaning: "顺手给别人行方便。",
            examples: "让座、指路、扶一把、帮人拿东西、替人扶住门。"
        ),
    ]
}

extension DeedGuide {
    static let categoriesAndPhotos = [
        "分类和标签都可以不选，一条可以选几个。分类是帮你想到更多可以做的善；运营会不断补充，你看到的可能比这里写的更多。",
        "可以给一条加图片，最多 9 张。",
    ]

    /// 这些话要和实际行为一致：默认分享、每条可关、存在云端、旧记录要同意才上传。
    static let whoCanSee = [
        "新记的善本默认分享到「善本圈」，同学们能看到，互相看看都做了些什么、开阔视野。",
        "每一条记的时候，都可以关掉「分享到善本圈」，那就只有你自己看得到；记完之后也能改。",
        "记录同时存在这台手机和云端，换手机、重装 App 都不会丢。没有网络也能记，联网后会自动放上去。",
        "旧版记在这台手机上的，要你点了「放到云端」才会上传，放上去的默认只有你自己看得到。",
        "每周善行小结只有你点「生成卡片」「分享」时才会发出去，你也可以把某一条从卡片上取消勾选。",
        "这里没有连续天数，也不催你。",
    ]
}

struct DeedHelpView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                card("记什么") {
                    paragraph("只记善。做了一件对人有益的事，就记一笔，一两句话就够。不记恶，也不必写得完整。")
                    paragraph("想起来得晚也没关系，点「补记其他时间」，选当时的日期和时间再记。")
                }

                card("四种施（可以不选）") {
                    ForEach(DeedGuide.givings, id: \.title) { giving in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(giving.title)：\(giving.meaning)")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundColor(HTZColor.title)
                            Text("例：\(giving.examples)")
                                .font(.system(size: 14))
                                .foregroundColor(HTZColor.secondary)
                                .lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                card("改过") {
                    paragraph("改过也可以记。写你改正了什么、怎么改的，例如「今天忍住没有顶嘴，先听完了再说」。不必写错事本身。")
                }

                card("分类、标签和图片") {
                    ForEach(DeedGuide.categoriesAndPhotos, id: \.self) { paragraph($0) }
                }

                card("谁看得到") {
                    ForEach(DeedGuide.whoCanSee, id: \.self) { paragraph($0) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 40)
        }
        .htzPage("怎么记善")
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(HTZColor.navTitle)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
    }

    private func paragraph(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15))
            .foregroundColor(HTZColor.title)
            .lineSpacing(5)
            .fixedSize(horizontal: false, vertical: true)
    }
}
