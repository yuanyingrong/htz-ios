import ComposableArchitecture
import DesignSystem
import SwiftUI

/// 自定义日课: show or hide each card and drag them into the order you like.
@Reducer
public struct HubLayoutFeature {
    @ObservableState
    public struct State: Equatable {
        public var layout = HubLayout.default
        public var showsNotes: Bool
        public var showsCheckIn: Bool

        public init(showsNotes: Bool, showsCheckIn: Bool) {
            self.showsNotes = showsNotes
            self.showsCheckIn = showsCheckIn
        }

        /// The cards the editor lists: the parts switched on in 系统设置.
        var items: [HubItem] { layout.available(showsNotes: showsNotes, showsCheckIn: showsCheckIn) }
    }

    public enum Action: Equatable {
        case onAppear
        case toggled(HubItem, Bool)
        case moved(IndexSet, Int)
        case resetTapped
    }

    @Dependency(\.hubLayout) var client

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

public struct HubLayoutView: View {
    let store: StoreOf<HubLayoutFeature>

    public init(store: StoreOf<HubLayoutFeature>) {
        self.store = store
    }

    public var body: some View {
        WithPerceptionTracking {
            List {
                Section {
                    ForEach(store.items, id: \.self) { item in
                        HStack(spacing: 12) {
                            Image(systemName: item.icon)
                                .font(.system(size: 16))
                                .foregroundColor(HTZColor.statsAccent)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.system(size: 16))
                                    .foregroundColor(store.layout.isShown(item) ? HTZColor.title : HTZColor.hint)
                                if item.isPublic {
                                    Text("打卡圈内容公开")
                                        .font(.system(size: 11))
                                        .foregroundColor(HTZColor.hint)
                                }
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { store.layout.isShown(item) },
                                set: { store.send(.toggled(item, $0)) }
                            ))
                            .labelsHidden()
                            .tint(HTZColor.switchOn)
                        }
                        .frame(minHeight: 44)
                    }
                    .onMove { store.send(.moved($0, $1)) }
                } header: {
                    Text("打开的显示在日课页，按住右边的把手上下拖动调整顺序")
                        .font(.system(size: 12))
                        .foregroundColor(HTZColor.hint)
                        .textCase(nil)
                } footer: {
                    Text("这里只决定日课页上显示什么。藏起来的项目不会被删除，已经记下的内容、设好的闹铃和提醒都照旧。")
                        .font(.system(size: 12))
                        .foregroundColor(HTZColor.hint)
                        .padding(.top, 6)
                }

                Section {
                    Button("恢复默认") { store.send(.resetTapped) }
                        .font(.system(size: 15))
                        .foregroundColor(HTZColor.statsAccent)
                }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .htzPage("自定义日课")
            .onAppear { store.send(.onAppear) }
        }
    }
}
