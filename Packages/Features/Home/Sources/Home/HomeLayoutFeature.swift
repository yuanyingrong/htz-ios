import ComposableArchitecture
import DesignSystem
import SwiftUI

/// 自定义首页：显示或隐藏每张卡片，并拖动排序。
@Reducer
public struct HomeLayoutFeature {
    @ObservableState
    public struct State: Equatable {
        public var layout = HomeLayout.default
        public var showsDailyCourse: Bool

        public init(showsDailyCourse: Bool) {
            self.showsDailyCourse = showsDailyCourse
        }

        var items: [HomeItem] { layout.available(showsDailyCourse: showsDailyCourse) }
    }

    public enum Action: Equatable {
        case onAppear
        case toggled(HomeItem, Bool)
        case moved(IndexSet, Int)
        case resetTapped
    }

    @Dependency(\.homeLayout) var client

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .onAppear:
                state.layout = client.load()
                return .none

            case let .toggled(item, shown):
                state.layout.setShown(item, shown)
                client.save(state.layout)
                return .none

            case let .moved(source, destination):
                state.layout.move(within: state.items, from: source, to: destination)
                client.save(state.layout)
                return .none

            case .resetTapped:
                state.layout = .default
                client.save(state.layout)
                return .none
            }
        }
    }
}

struct HomeLayoutView: View {
    let store: StoreOf<HomeLayoutFeature>

    var body: some View {
        WithPerceptionTracking {
            List {
                Section {
                    ForEach(store.items, id: \.self) { item in
                        HStack(spacing: 12) {
                            Image(systemName: item.icon)
                                .htzFont(16, weight: .medium)
                                .foregroundColor(HTZColor.statsAccent)
                                .frame(width: HTZSpacing.iconColumn)
                            Text(item.title)
                                .htzFont(HTZType.cardTitle)
                                .foregroundColor(store.layout.isShown(item) ? HTZColor.title : HTZColor.hint)
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { store.layout.isShown(item) },
                                set: { store.send(.toggled(item, $0)) }
                            ))
                            .labelsHidden()
                            .tint(HTZColor.switchOn)
                        }
                        .frame(minHeight: HTZSpacing.minTap)
                    }
                    .onMove { store.send(.moved($0, $1)) }
                } header: {
                    Text("打开的显示在首页，按住右边的把手上下拖动调整顺序")
                        .htzFont(HTZType.caption)
                        .foregroundColor(HTZColor.hint)
                        .textCase(nil)
                } footer: {
                    Text("这里只决定首页上显示什么。藏起来的卡片不会删除里面的内容。")
                        .htzFont(HTZType.caption)
                        .foregroundColor(HTZColor.hint)
                        .padding(.top, 6)
                }

                Section {
                    Button("恢复默认") { store.send(.resetTapped) }
                        .htzFont(HTZType.body)
                        .foregroundColor(HTZColor.statsAccent)
                }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .htzPage("自定义首页")
            .onAppear { store.send(.onAppear) }
        }
    }
}
