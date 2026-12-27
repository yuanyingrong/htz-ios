import DesignSystem
import SwiftUI

// MARK: - Tab Configuration

/// Configuration for a single tab in the custom tab bar.
struct TabConfig: Identifiable {
    let id: Int
    let title: String
    let icon: String

    init(id: Int, title: String, icon: String) {
        self.id = id
        self.title = title
        self.icon = icon
    }
}

// MARK: - Custom Tab View

/// Tab container styled after the Android app: a flat white bar with a hairline top divider.
struct CustomTabView<Content: View>: View {
    @Binding var selection: Int
    let tabs: [TabConfig]
    var tabBarHeight: CGFloat
    var selectedColor: Color
    @ViewBuilder let content: (Int) -> Content

    init(
        selection: Binding<Int>,
        tabs: [TabConfig],
        tabBarHeight: CGFloat = HTZMetric.tabBarHeight,
        selectedColor: Color = .accentColor,
        @ViewBuilder content: @escaping (Int) -> Content
    ) {
        self._selection = selection
        self.tabs = tabs
        self.tabBarHeight = tabBarHeight
        self.selectedColor = selectedColor
        self.content = content
    }

    var body: some View {
        // The bar is drawn on each tab's NavigationStack root (via `htzTabRoot`), not as a
        // sibling overlay. A pushed page then covers it; popping reveals it with the root.
        TabPages(selection: selection, tabs: tabs, content: content)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.htzTabBarAccessory, AnyView(tabBar))
    }

    private var tabBar: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Color(red: 238 / 255, green: 238 / 255, blue: 238 / 255))
                .frame(height: 0.5)
            HStack(spacing: 0) {
                ForEach(tabs) { tab in
                    TabBarItemView(
                        title: tab.title,
                        icon: tab.icon,
                        isSelected: selection == tab.id,
                        accentColor: selectedColor
                    )
                    .onTapGesture { selection = tab.id }
                }
            }
            .frame(height: tabBarHeight)
        }
        // Home-indicator white fill is handled by `htzTabRoot` (layout height, not
        // a clipped ignoresSafeArea background).
        .background(Color.white)
    }
}

/// Tab page host with no knowledge of tab-bar visibility — identity stays stable across chrome changes.
private struct TabPages<Content: View>: View {
    let selection: Int
    let tabs: [TabConfig]
    @ViewBuilder let content: (Int) -> Content

    var body: some View {
        ZStack {
            ForEach(tabs) { tab in
                content(tab.id)
                    .opacity(selection == tab.id ? 1 : 0)
                    .allowsHitTesting(selection == tab.id)
                    .zIndex(selection == tab.id ? 1 : 0)
            }
        }
    }
}

// MARK: - Tab Bar Item View

private struct TabBarItemView: View {
    let title: String
    let icon: String
    let isSelected: Bool
    let accentColor: Color

    private let unselectedColor = Color(red: 138 / 255, green: 138 / 255, blue: 138 / 255)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: icon)
                .htzFont(21, weight: isSelected ? .semibold : .regular)
                // 各个图标高矮不一，固定图标行高，四个标题才在一条线上。
                .frame(height: 28)
                .scaleEffect(isSelected && !reduceMotion ? 1.08 : 1)
                .animation(.spring(response: 0.3, dampingFraction: 0.55), value: isSelected)
            Text(title)
                .htzFont(11)
        }
        .foregroundColor(isSelected ? accentColor : unselectedColor)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }
}
