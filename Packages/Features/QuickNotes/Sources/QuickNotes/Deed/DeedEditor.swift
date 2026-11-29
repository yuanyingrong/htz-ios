import ComposableArchitecture
import DesignSystem
import Foundation
import NetworkKit
import PhotosUI
import SwiftUI
import QuickNotesCore

/// The 善本 editor: one screen, type what you did, optionally pick a category and tags, add photos,
/// choose who can see it, optionally backfill the time.
/// Used inline on the 善本 page for new entries and pushed as its own page to edit an old one.
///
/// Saving writes to the phone first (works offline, the widget updates at once); the sync engine
/// sends it to the server afterwards (`DeedSync`).
@Reducer
public struct DeedEditorFeature {
    @ObservableState
    public struct State: Equatable {
        public var editingID: UUID?
        public var createdAt: Date?
        /// 新记的默认分享到善本圈，每一条都可以改成只自己看。
        public var visibility: DeedVisibility = .shared
        public var content = ""
        /// 选中的分类（服务端的分类 id，可以多个）。
        public var categoryIDs: [String] = []
        public var tagIDs: [String] = []
        /// 已经上传的图片（文件 ID），以及它们现在能打开的地址。
        public var photos: [String] = []
        public var photoURLs: [String: String] = [:]
        public var uploading = 0
        public var catalog = DeedCatalog.builtIn
        public var showsTags = false
        /// `nil` means "now"; set when the user backfills another time (always set while editing).
        public var customDate: Date?
        public var isDeleteConfirmPresented = false
        public var toast: String?

        // 编辑老记录时带着的，保存时原样带回去
        var serverID: String?
        var syncState: DeedSyncState?
        var source: DeedSource = .app

        public init() {}

        public init(editing entry: DeedEntry) {
            editingID = entry.id
            createdAt = entry.createdAt
            visibility = entry.visibility
            content = entry.content
            categoryIDs = entry.effectiveCategoryIDs
            tagIDs = entry.tagIDs
            photos = entry.photos
            customDate = entry.occurredAt
            serverID = entry.serverID
            syncState = entry.sync
            source = entry.source
        }

        var isEditing: Bool { editingID != nil }
        var trimmed: String { content.trimmingCharacters(in: .whitespacesAndNewlines) }
        /// 图片还在上传时先别保存，免得存下一条少了图的。
        var canSave: Bool { !trimmed.isEmpty && uploading == 0 }
        /// 旧版记的、还没同意放到服务端的那些，只在本机：不能分享，也不能加图片。
        var canShare: Bool { syncState != .localOnly }

        /// 周小结按四施统计：取选中的分类里第一个对得上四施的。
        public var kind: DeedKind? { categoryIDs.compactMap(DeedKind.init(categoryID:)).first }

        mutating func toggleCategory(_ id: String) {
            if let index = categoryIDs.firstIndex(of: id) {
                categoryIDs.remove(at: index)
            } else if categoryIDs.count < DeedEditorFeature.maxCategories {
                categoryIDs.append(id)
            }
        }

        /// 保存之后这条记录处在什么同步状态。
        func nextSyncState() -> DeedSyncState {
            switch syncState {
            case nil: return .pendingCreate
            case .localOnly: return .localOnly
            case .pendingCreate: return .pendingCreate
            case .pendingUpdate, .synced, .pendingDelete: return .pendingUpdate
            // 被拒绝的改了内容再保存，重新发：发过的发修改，没发成过的重新发新建
            case .rejected: return serverID == nil ? .pendingCreate : .pendingUpdate
            }
        }
    }

    public enum Action: BindableAction, Equatable {
        case binding(BindingAction<State>)
        case onAppear
        case catalogRefreshed(DeedCatalog)
        case categoryTapped(String)
        case kindTapped(DeedKind)
        case tagTapped(String)
        case photoPicked(Data)
        case photoUploaded(String)
        case photoFailed(ShanbenError?)
        case photoURLsLoaded([String: String])
        case photoRemoved(String)
        case backfillTapped
        case saveTapped
        case deleteTapped
        case deleteConfirmed
        case delegate(Delegate)

        public enum Delegate: Equatable {
            case finished(Change)

            public enum Change: Equatable {
                case created, updated, deleted
            }
        }
    }

    static let maxCategories = 5
    static let maxTags = 10
    static let maxPhotos = 9

    @Dependency(\.deedStore) var store
    @Dependency(\.deedCatalog) var catalog
    @Dependency(\.shanben) var shanben
    @Dependency(\.date.now) var now
    @Dependency(\.uuid) var uuid

    public init() {}

    public var body: some ReducerOf<Self> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding, .delegate:
                return .none

            case .onAppear:
                state.catalog = catalog.cached()
                let pending = state.photos.filter { state.photoURLs[$0] == nil }
                return .merge(
                    .run { send in
                        if let fresh = await catalog.refresh() { await send(.catalogRefreshed(fresh)) }
                    },
                    loadPhotoURLs(pending)
                )

            case let .catalogRefreshed(fresh):
                state.catalog = fresh
                return .none

            case let .categoryTapped(id):
                state.toggleCategory(id)
                return .none

            case let .kindTapped(kind):
                state.toggleCategory(kind.categoryID)
                return .none

            case let .tagTapped(id):
                if let index = state.tagIDs.firstIndex(of: id) {
                    state.tagIDs.remove(at: index)
                } else if state.tagIDs.count < Self.maxTags {
                    state.tagIDs.append(id)
                }
                return .none

            case .backfillTapped:
                state.customDate = state.customDate == nil ? now : nil
                return .none

            // ----- 图片 -----
            case let .photoPicked(jpeg):
                guard state.photos.count + state.uploading < Self.maxPhotos else { return .none }
                state.uploading += 1
                return .run { send in
                    do {
                        await send(.photoUploaded(try await shanben.uploadPhoto(jpeg)))
                    } catch {
                        await send(.photoFailed(error as? ShanbenError))
                    }
                }

            case let .photoUploaded(id):
                state.uploading = max(0, state.uploading - 1)
                state.photos.append(id)
                return loadPhotoURLs([id])

            case let .photoFailed(error):
                state.uploading = max(0, state.uploading - 1)
                switch error {
                case .offline, .server: state.toast = "现在连不上网，这张图片没传上去，稍后再加"
                case .unauthorized: state.toast = "请重新登录后再加图片"
                default: state.toast = "这张图片没能上传，换一张试试"
                }
                return .none

            case let .photoURLsLoaded(urls):
                state.photoURLs.merge(urls) { _, new in new }
                return .none

            case let .photoRemoved(id):
                state.photos.removeAll { $0 == id }
                return .none

            // ----- 保存 / 删除 -----
            case .saveTapped:
                guard state.canSave else { return .none }
                let occurred = min(state.customDate ?? now, now)
                let entry = DeedEntry(
                    id: state.editingID ?? uuid(),
                    content: state.trimmed,
                    kind: state.kind,
                    occurredAt: occurred,
                    createdAt: state.createdAt ?? now,
                    updatedAt: now,
                    visibility: state.canShare ? state.visibility : .private,
                    categoryIDs: state.categoryIDs,
                    tagIDs: state.tagIDs,
                    photos: state.canShare ? state.photos : [],
                    serverID: state.serverID,
                    sync: state.nextSyncState(),
                    source: state.source
                )
                if state.isEditing {
                    store.replace(entry)
                    return .send(.delegate(.finished(.updated)))
                }
                store.add(entry)
                state.content = ""
                state.categoryIDs = []
                state.tagIDs = []
                state.photos = []
                state.customDate = nil
                state.toast = "已记下"
                return .send(.delegate(.finished(.created)))

            case .deleteTapped:
                state.isDeleteConfirmPresented = true
                return .none

            case .deleteConfirmed:
                guard let id = state.editingID else { return .none }
                store.remove(id)
                return .send(.delegate(.finished(.deleted)))
            }
        }
    }

    private func loadPhotoURLs(_ ids: [String]) -> Effect<Action> {
        guard !ids.isEmpty else { return .none }
        return .run { send in
            if let urls = try? await shanben.photoURLs(ids) { await send(.photoURLsLoaded(urls)) }
        }
    }
}

// MARK: - Views

/// The editor card itself (no page chrome), so it can sit on the 善本 page.
struct DeedEditorCard: View {
    @Perception.Bindable var store: StoreOf<DeedEditorFeature>
    @State private var picks: [PhotosPickerItem] = []

    var body: some View {
        WithPerceptionTracking {
            VStack(alignment: .leading, spacing: 14) {
                TextField(
                    "做了一件对人有益的事，记一笔。这里只记善，不记恶。",
                    text: $store.content,
                    axis: .vertical
                )
                .font(.system(size: 16))
                .lineLimit(3...6)
                .padding(12)
                .background(HTZColor.page, in: RoundedRectangle(cornerRadius: HTZRadius.sm))

                if store.canShare { photos }

                categories

                if store.catalog.tags.isEmpty == false {
                    tags
                }

                if store.categoryIDs.contains(DeedKind.amends.categoryID) {
                    Text("记下你改正了什么、怎么改的，不必写错事本身。")
                        .font(.system(size: 13))
                        .foregroundColor(HTZColor.hint)
                }

                BackfillRow(
                    date: store.customDate,
                    allowsReset: !store.isEditing,
                    onToggle: { store.send(.backfillTapped) },
                    onChange: { store.customDate = $0 }
                )

                visibility

                Button(store.isEditing ? "保存修改" : "记下") { store.send(.saveTapped) }
                    .buttonStyle(HTZPrimaryButtonStyle())
                    .disabled(!store.canSave)
                    .opacity(store.canSave ? 1 : 0.4)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HTZColor.card)
            .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
            .htzToast($store.toast)
            .onAppear { store.send(.onAppear) }
        }
    }

    // MARK: Pieces

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 14, weight: selected ? .semibold : .regular))
            .foregroundColor(selected ? .white : HTZColor.title)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(Capsule().fill(selected ? HTZColor.statsAccent : HTZColor.page))
            .buttonStyle(.plain)
    }

    private var categories: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(store.catalog.topLevel) { category in
                        chip(category.name, selected: store.categoryIDs.contains(category.id)) {
                            store.send(.categoryTapped(category.id))
                        }
                    }
                }
            }
            // 选中的分类下面如果还有细化方向，在下面一行列出来
            ForEach(store.catalog.topLevel.filter { store.categoryIDs.contains($0.id) && !$0.children.isEmpty }) { parent in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Text(parent.name)
                            .font(.system(size: 12))
                            .foregroundColor(HTZColor.hint)
                        ForEach(store.catalog.children(of: parent.id)) { child in
                            chip(child.name, selected: store.categoryIDs.contains(child.id)) {
                                store.send(.categoryTapped(child.id))
                            }
                        }
                    }
                }
            }
        }
    }

    private var tags: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                store.showsTags.toggle()
            } label: {
                HStack(spacing: 4) {
                    Text(store.tagIDs.isEmpty ? "加标签（场景、对象，可不选）" : "标签 \(store.tagIDs.count) 个")
                    Image(systemName: store.showsTags ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11))
                }
                .font(.system(size: 13))
                .foregroundColor(HTZColor.statsAccent)
            }
            .buttonStyle(.plain)

            if store.showsTags {
                ForEach(store.catalog.tagGroups, id: \.key) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(group.title)
                            .font(.system(size: 12))
                            .foregroundColor(HTZColor.hint)
                        DeedFlowLayout(spacing: 8) {
                            ForEach(group.tags) { tag in
                                chip(tag.name, selected: store.tagIDs.contains(tag.id)) {
                                    store.send(.tagTapped(tag.id))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var photos: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(store.photos, id: \.self) { id in
                        ZStack(alignment: .topTrailing) {
                            Group {
                                if let url = store.photoURLs[id] {
                                    HTZRemoteImage(url, radius: 8)
                                } else {
                                    RoundedRectangle(cornerRadius: 8).fill(HTZColor.page)
                                }
                            }
                            .frame(width: 64, height: 64)
                            Button {
                                store.send(.photoRemoved(id))
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 18))
                                    .foregroundStyle(.white, Color.black.opacity(0.55))
                            }
                            .buttonStyle(.plain)
                            .padding(3)
                            .accessibilityLabel("移除这张图片")
                        }
                    }
                    if store.uploading > 0 {
                        ProgressView()
                            .frame(width: 64, height: 64)
                            .background(RoundedRectangle(cornerRadius: 8).fill(HTZColor.page))
                    }
                    if store.photos.count + store.uploading < DeedEditorFeature.maxPhotos {
                        PhotosPicker(
                            selection: $picks,
                            maxSelectionCount: DeedEditorFeature.maxPhotos - store.photos.count - store.uploading,
                            matching: .images
                        ) {
                            VStack(spacing: 4) {
                                Image(systemName: "photo.badge.plus")
                                    .font(.system(size: 20))
                                Text("加图片")
                                    .font(.system(size: 11))
                            }
                            .foregroundColor(HTZColor.statsAccent)
                            .frame(width: 64, height: 64)
                            .background(RoundedRectangle(cornerRadius: 8).fill(HTZColor.page))
                        }
                    }
                }
            }
        }
        .onChange(of: picks) { items in
            guard !items.isEmpty else { return }
            picks = []
            Task {
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let jpeg = await Task.detached(priority: .userInitiated, operation: { DeedImage.jpeg(from: data) }).value {
                        store.send(.photoPicked(jpeg))
                    } else {
                        store.send(.photoFailed(nil))
                    }
                }
            }
        }
    }

    private var visibility: some View {
        VStack(alignment: .leading, spacing: 4) {
            if store.canShare {
                Toggle(isOn: Binding(
                    get: { store.visibility == .shared },
                    set: { store.visibility = $0 ? .shared : .private }
                )) {
                    Text("分享到善本圈")
                        .font(.system(size: 15))
                        .foregroundColor(HTZColor.title)
                }
                .tint(HTZColor.statsAccent)
                Text(store.visibility == .shared ? "同学们在善本圈里能看到这一条，也可以随时改成只有自己看。" : "只有你自己看得到。")
                    .font(.system(size: 12))
                    .foregroundColor(HTZColor.hint)
            } else {
                Text("这一条还只在这台手机上。放到云端之后，才能分享和加图片。")
                    .font(.system(size: 12))
                    .foregroundColor(HTZColor.hint)
            }
        }
    }
}

/// 标签多了会换行。
struct DeedFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: proposal.width ?? rows.maxWidth, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(width: bounds.width, subviews: subviews)
        for item in rows.items {
            subviews[item.index].place(
                at: CGPoint(x: bounds.minX + item.origin.x, y: bounds.minY + item.origin.y),
                proposal: ProposedViewSize(item.size)
            )
        }
    }

    private struct Item { let index: Int; let origin: CGPoint; let size: CGSize }
    private struct Arrangement { var items: [Item] = []; var height: CGFloat = 0; var maxWidth: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> Arrangement {
        var result = Arrangement()
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            result.items.append(Item(index: index, origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            result.maxWidth = max(result.maxWidth, x - spacing)
        }
        result.height = y + rowHeight
        return result
    }
}

/// Pushed page for changing or deleting an earlier entry.
public struct DeedEditView: View {
    @Perception.Bindable var store: StoreOf<DeedEditorFeature>

    public init(store: StoreOf<DeedEditorFeature>) {
        self.store = store
    }

    public var body: some View {
        WithPerceptionTracking {
            ScrollView {
                VStack(spacing: 14) {
                    DeedEditorCard(store: store)
                    Button("删除这一条") { store.send(.deleteTapped) }
                        .font(.system(size: 15))
                        .foregroundColor(HTZColor.danger)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(HTZColor.card)
                        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
            .htzPage("修改这一条")
            .htzConfirmSheet(
                isPresented: $store.isDeleteConfirmPresented,
                message: "要删除这一条记录吗？"
            ) { store.send(.deleteConfirmed) }
        }
    }
}
