import SwiftUI
import ComposableArchitecture
import DesignSystem
import NetworkKit
import PlayerFeature

public struct AlbumTabView: View {
    @Perception.Bindable var store: StoreOf<AlbumsFeature>
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    public init(store: StoreOf<AlbumsFeature>) {
        self.store = store
    }

    private var columns: [GridItem] {
        if horizontalSizeClass == .regular {
            return [GridItem(.adaptive(minimum: 150, maximum: 200), spacing: 16, alignment: .top)]
        }
        // 顶对齐：专辑名换成两行时，同一排的封面仍在一条线上。
        return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3)
    }

    public var body: some View {
        WithPerceptionTracking {
            NavigationStack(path: $store.scope(state: \.path, action: \.path)) {
                VStack(spacing: 0) {
                    LibrarySearchBar(onSearch: { store.send(.searchTapped) })
                    ScrollView {
                        VStack(alignment: .leading, spacing: HTZSpacing.cardGap) {
                            if let recent = store.recent, let album = store.recentAlbum {
                                RecentListenCard(album: album, itemTitle: recent.title) {
                                    store.send(.albumTapped(album))
                                } onResume: {
                                    store.send(.resumeRecent)
                                }
                            }

                            HTZSectionHeader("所有专辑")
                                .padding(.top, 4)

                            if store.isLoading && store.albums.isEmpty {
                                ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                            } else if let error = store.errorMessage, store.albums.isEmpty {
                                VStack(spacing: 12) {
                                    Text(error)
                                        .htzFont(14)
                                        .foregroundColor(HTZColor.hint)
                                        .multilineTextAlignment(.center)
                                    Button("重试") { store.send(.refresh) }
                                        .buttonStyle(HTZPillButtonStyle())
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 24)
                                .padding(.top, 40)
                            } else if store.albums.isEmpty {
                                VStack(spacing: 8) {
                                    Text("暂无可用专辑")
                                        .htzFont(15)
                                        .foregroundColor(HTZColor.title)
                                    Text("当前账号可见的内容会显示在这里。如已在其他平台获得收听权限，请绑定同一手机号后下拉刷新。")
                                        .htzFont(13)
                                        .foregroundColor(HTZColor.hint)
                                        .multilineTextAlignment(.center)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 24)
                                .padding(.top, 40)
                            } else {
                                LazyVGrid(columns: columns, spacing: 16) {
                                    ForEach(store.albums) { album in
                                        Button {
                                            store.send(.albumTapped(album))
                                        } label: {
                                            AlbumGridCell(album: album)
                                        }
                                        .buttonStyle(HTZCardButtonStyle())
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, HTZSpacing.pageHorizontal)
                        .padding(.top, 4)
                        .padding(.bottom, 120)
                    }
                    .refreshable { store.send(.refresh) }
                }
                .htzTabRoot()
                .toolbar(.hidden, for: .navigationBar)
                .onAppear { store.send(.onAppear) }
            } destination: { store in
                LibraryDestination(store: store)
            }
        }
    }
}

extension PlayerFeature.State {
    /// 取地址和缓冲期间 isPlaying 也可能为 true，此时还不能显示「播放中」。
    var playingAlbumID: String? {
        guard isPlaying, !isLoading, !didFinish, error == nil,
              let id = currentItem?.sutraId, !id.isEmpty else { return nil }
        return id
    }
}

private struct RecentListenCard: View {
    @Environment(\.playerStore) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let album: Album
    let itemTitle: String
    let onOpen: () -> Void
    let onResume: () -> Void

    var body: some View {
        WithPerceptionTracking {
            let playing = player.playingAlbumID == album.id
            HStack(spacing: 8) {
                Button(action: onOpen) {
                    details(title: playing ? (player.currentItem?.title ?? itemTitle) : itemTitle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 12)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(HTZPressButtonStyle())

                Button {
                    // 播放或加载同一专辑时直接打开播放器，不用历史进度覆盖当前播放位置。
                    if playing || (player.isLoading && player.currentItem?.sutraId == album.id) {
                        player.send(.openFullPlayer)
                    } else {
                        onResume()
                    }
                } label: {
                    HStack(spacing: 4) {
                        if playing {
                            HTZAnimatedBars(isAnimating: !reduceMotion, color: .white)
                                .frame(width: 14, height: 14)
                                .accessibilityHidden(true)
                        }
                        Text(playing ? "播放中" : "继续收听")
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(HTZPillButtonStyle())
                .padding(.trailing, 12)
            }
            .background(HTZColor.card, in: RoundedRectangle(cornerRadius: HTZRadius.card, style: .continuous))
        }
    }

    private func details(title: String) -> some View {
        HStack(spacing: 12) {
            HTZRemoteImage(album.imageUrl, radius: 6)
                .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text("最近收听")
                    .htzFont(12)
                    .foregroundColor(HTZColor.hint)
                Text(album.name)
                    .htzFont(HTZType.body, weight: .semibold)
                    .foregroundColor(HTZColor.title)
                    .lineLimit(1)
                Text(title)
                    .htzFont(12)
                    .foregroundColor(HTZColor.hint)
                    .lineLimit(1)
            }
        }
    }
}

private struct AlbumGridCell: View {
    let album: Album

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay(HTZRemoteImage(album.imageUrl, radius: HTZRadius.thumbnail))
            Text(album.name)
                .htzFont(HTZType.secondary)
                .foregroundColor(HTZColor.title)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .contentShape(Rectangle())
    }
}
