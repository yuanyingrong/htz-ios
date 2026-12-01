import DesignSystem
import NetworkKit
import SwiftUI

/// 选择闹钟关联的专辑与单集音频：先选专辑，再选该专辑下的具体一集。
struct AlarmAudioPickerView: View {
    let selected: AlarmAudio?
    let onSelect: (AlarmAudio) -> Void
    let onClear: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var albums: [Album] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var searchText = ""

    private var filteredAlbums: [Album] {
        let key = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return albums }
        return albums.filter { $0.name.localizedCaseInsensitiveContains(key) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView("加载专辑中…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage {
                    VStack(spacing: 12) {
                        Text(errorMessage)
                            .font(.system(size: 14))
                            .foregroundColor(HTZColor.secondary)
                        Button("重试") { Task { await loadAlbums() } }
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(HTZColor.statsAccent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if filteredAlbums.isEmpty {
                    Text("没有找到专辑")
                        .font(.system(size: 14))
                        .foregroundColor(HTZColor.hint)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        if selected != nil {
                            Section {
                                Button(role: .destructive) {
                                    onClear()
                                    dismiss()
                                } label: {
                                    Text("不播放音频（仅响铃）")
                                }
                            }
                        }
                        Section("选择专辑") {
                            ForEach(filteredAlbums) { album in
                                NavigationLink {
                                    AlarmEpisodePickerView(
                                        album: album,
                                        selectedItemId: selected?.albumId == album.id ? selected?.itemId : nil,
                                        onPick: { item in
                                            onSelect(AlarmAudio(
                                                albumId: album.id,
                                                albumTitle: album.name,
                                                itemId: item.id,
                                                itemTitle: item.title ?? album.name
                                            ))
                                            dismiss()
                                        }
                                    )
                                } label: {
                                    HStack {
                                        Text(album.name)
                                            .font(.system(size: 15))
                                            .foregroundColor(HTZColor.title)
                                        Spacer()
                                        if selected?.albumId == album.id {
                                            Image(systemName: "checkmark")
                                                .foregroundColor(HTZColor.statsAccent)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("选择专辑音频")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "搜索专辑")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .task { await loadAlbums() }
    }

    private func loadAlbums() async {
        isLoading = true
        errorMessage = nil
        do {
            albums = try await LibraryAPI.loadAlbums()
        } catch {
            errorMessage = "专辑加载失败，请检查网络后重试"
        }
        isLoading = false
    }
}

private struct AlarmEpisodePickerView: View {
    let album: Album
    let selectedItemId: String?
    let onPick: (SutraItem) -> Void

    @State private var items: [SutraItem] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if isLoading {
                ProgressView("加载曲目中…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                VStack(spacing: 12) {
                    Text(errorMessage)
                        .font(.system(size: 14))
                        .foregroundColor(HTZColor.secondary)
                    Button("重试") { Task { await loadItems() } }
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(HTZColor.statsAccent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                Text("这个专辑暂时没有曲目")
                    .font(.system(size: 14))
                    .foregroundColor(HTZColor.hint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(items) { item in
                    Button {
                        onPick(item)
                    } label: {
                        HStack {
                            Text(item.title ?? "未命名曲目")
                                .font(.system(size: 15))
                                .foregroundColor(HTZColor.title)
                                .lineLimit(2)
                            Spacer()
                            if selectedItemId == item.id {
                                Image(systemName: "checkmark")
                                    .foregroundColor(HTZColor.statsAccent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle(album.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadItems() }
    }

    private func loadItems() async {
        isLoading = true
        errorMessage = nil
        do {
            items = try await LibraryAPI.items(sutraId: album.id)
        } catch {
            errorMessage = "曲目加载失败，请检查网络后重试"
        }
        isLoading = false
    }
}
