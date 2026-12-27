import ComposableArchitecture
import DesignSystem
import NetworkKit
import PlayerFeature
import SwiftUI

@Reducer
public struct FavoritesFeature {
    @ObservableState
    public struct State: Equatable {
        public var items: [FavoriteItem] = []
        public var covers: [String: String] = [:]
        public var isLoading = false
        public var toast: String?
        public var isClearConfirmPresented = false

        public init() {}
    }

    public enum Action: BindableAction, Equatable {
        case binding(BindingAction<State>)
        case onAppear
        case loaded([FavoriteItem])
        case coversLoaded([String: String])
        case failed
        case play(FavoriteItem)
        case delete(FavoriteItem)
        case deleted(String)
        case clearAllTapped
        case clearAllConfirmed
        case cleared
        case toast(String)
    }

    @Dependency(\.library) var library
    @Dependency(\.playback) var playback

    private enum CancelID { case historyRefresh, play }

    public init() {}

    private func reload() -> Effect<Action> {
        .run { send in
            do {
                // Prefer the shelf already on device so trial gating does not wait on albums().
                var albums = library.cachedAlbums()
                if albums == nil {
                    albums = try? await library.albums()
                }
                let items = try await library.favorites()
                let filtered: [FavoriteItem]
                if let albums {
                    let gate = await LibraryVisibility.gate(albums: albums) { id in
                        if let cached = library.cachedItems(id), !cached.isEmpty { return cached }
                        return (try? await library.items(id)) ?? []
                    }
                    filtered = items.filter { gate.allowsEpisode(sutraId: $0.sutraId, itemId: $0.itemId) }
                } else {
                    filtered = items
                }
                // Persist the list the page actually shows (already trial-gated).
                LocalFavorites.shared.replace(filtered)
                await send(.loaded(filtered))
            } catch {
                await send(.failed)
            }
        }
    }

    public var body: some ReducerOf<Self> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding:
                return .none

            case .onAppear:
                // Show the last list at once; the server list replaces it when it arrives.
                if state.items.isEmpty {
                    state.items = library.cachedFavorites()
                }
                let ids = Set(state.items.map(\.sutraId).filter { !$0.isEmpty })
                var seeded: [String: String] = [:]
                for id in ids {
                    if let url = library.cachedCoverURL(id) { seeded[id] = url }
                }
                if !seeded.isEmpty {
                    state.covers.merge(seeded) { _, new in new }
                }
                CoverLookup.prefetch(signed: state.covers, fallbacks: state.items.map(\.cover))
                let missing = ids.subtracting(state.covers.keys)
                state.isLoading = state.items.isEmpty
                return .merge(
                    reload(),
                    // histories() 会更新本机历史。进页时刷新，切歌时不等全量分页请求。
                    .run { [library] _ in
                        _ = try? await library.histories()
                    }
                    .cancellable(id: CancelID.historyRefresh, cancelInFlight: true),
                    missing.isEmpty
                        ? .none
                        : .run { send in
                            await send(.coversLoaded(await CoverLookup.signed(for: missing, library: library)))
                        }
                )

            case let .loaded(items):
                state.isLoading = false
                state.items = items
                CoverLookup.prefetch(signed: state.covers, fallbacks: items.map(\.cover))
                let missing = Set(items.map(\.sutraId)).subtracting(state.covers.keys)
                return missing.isEmpty
                    ? .none
                    : .run { send in
                        await send(.coversLoaded(await CoverLookup.signed(for: missing, library: library)))
                    }

            case let .coversLoaded(covers):
                state.covers.merge(covers) { _, new in new }
                CoverLookup.prefetch(signed: covers)
                return .none

            case .failed:
                state.isLoading = false
                state.toast = "加载失败"
                return .none

            case let .play(item):
                guard let index = state.items.firstIndex(where: { $0.itemId == item.itemId }) else { return .none }
                return .run { [items = state.items, covers = state.covers, library, playback] _ in
                    let tracks = items.map { favorite in
                        var track = QueueTrack(favorite: favorite)
                        if let cover = covers[favorite.sutraId] { track.imageUrl = URL(string: cover) }
                        return track
                    }
                    // 包含尚未上传的本机进度，同一集取最新一条。
                    let saved = library.cachedHistories().first { $0.itemId == item.itemId }?.lastPositionSeconds ?? 0
                    try Task.checkCancellation()
                    await playback.play(tracks, index, true, Double(max(0, saved)))
                }
                .cancellable(id: CancelID.play, cancelInFlight: true)

            case let .delete(item):
                return .run { send in
                    do {
                        try await library.deleteFavorite(item.serverId)
                        await send(.deleted(item.id))
                    } catch {
                        await send(.toast("取消收藏失败"))
                    }
                }

            case let .deleted(id):
                state.items.removeAll { $0.id == id }
                return .none

            case .clearAllTapped:
                state.isClearConfirmPresented = true
                return .none

            case .clearAllConfirmed:
                return .run { send in
                    do {
                        try await library.deleteAllFavorites()
                        await send(.cleared)
                    } catch {
                        await send(.toast("清空失败"))
                    }
                }

            case .cleared:
                state.items = []
                state.toast = "已清空"
                return .none

            case let .toast(message):
                state.toast = message
                return .none
            }
        }
    }
}

struct FavoritesView: View {
    @Perception.Bindable var store: StoreOf<FavoritesFeature>

    var body: some View {
        WithPerceptionTracking {
            List {
                ForEach(store.items) { item in
                    Button {
                        store.send(.play(item))
                    } label: {
                        LibraryTrackRow(
                            title: item.title.isEmpty ? "未命名章节" : item.title,
                            subtitle: item.sutraName,
                            cover: CoverLookup.url(store.covers[item.sutraId], fallback: item.cover)
                        )
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets())
                    .swipeActions {
                        Button("取消收藏", role: .destructive) { store.send(.delete(item)) }
                    }
                }
            }
            .listStyle(.plain)
            .overlay {
                if store.isLoading {
                    ProgressView()
                } else if store.items.isEmpty {
                    HTZEmptyView("还没有收藏", image: HTZImage.favorite)
                }
            }
            .refreshable { store.send(.onAppear) }
            .htzPage("我的收藏") {
                if !store.items.isEmpty {
                    Button("清空") { store.send(.clearAllTapped) }
                }
            }
            .htzConfirmSheet(
                isPresented: $store.isClearConfirmPresented,
                message: "要清空所有收藏记录吗？"
            ) { store.send(.clearAllConfirmed) }
            .htzToast($store.toast)
            .onAppear { store.send(.onAppear) }
        }
    }
}
