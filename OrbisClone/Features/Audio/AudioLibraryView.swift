import SwiftUI

struct AudioLibraryView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.orbis) private var pal

    @State private var segment = 0      // 0 歌曲 / 1 专辑 / 2 收藏
    @State private var query = ""
    @State private var results: [Song] = []
    @State private var searching = false
    @State private var searched = false
    @State private var showSources = false
    @State private var selectedAudioSourceId = ""
    @State private var searchTask: Task<Void, Never>?
    @State private var searchRequestId = UUID()
    /// 歌曲列表首次展示时的顺序快照：点播只高亮当前行，不因「最近播放」置顶而重排
    @State private var stableRecentIds: [String] = []

    private var orderedRecentSongs: [Song] {
        let recent = store.state.recentSongs
        guard !stableRecentIds.isEmpty else { return recent }
        var byId: [String: Song] = [:]
        for song in recent { byId[song.id] = song }
        var out: [Song] = []
        var seen = Set<String>()
        for id in stableRecentIds {
            if let song = byId[id], seen.insert(id).inserted {
                out.append(song)
            }
        }
        for song in recent where seen.insert(song.id).inserted {
            out.append(song)
        }
        return out
    }

    private var pageBackground: Color {
        pal.isDark ? Color.black : Color(.systemGroupedBackground)
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                pageBackground.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Picker("分类", selection: $segment) {
                            Text("歌曲").tag(0)
                            Text("专辑").tag(1)
                            Text("收藏").tag(2)
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 16)
                        .padding(.top, 2)
                        .tint(pal.accent)

                        Group {
                            switch segment {
                            case 1:
                                albumsContent
                            case 2:
                                favoritesContent
                            default:
                                songsContent
                            }
                        }
                    }
                    .padding(.bottom, 28)
                }
            }
            .navigationTitle("资料库")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    sourceMenu
                }
            }
            .searchable(
                text: $query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "搜索歌曲"
            )
            .onSubmit(of: .search) {
                searchTask?.cancel()
                searchTask = nil
                segment = 0
                runSearch()
            }
            .onChange(of: query) { newValue in
                if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    segment = 0
                }
                handleQueryChange(newValue)
            }
            .sheet(isPresented: $showSources) {
                AudioSourceView()
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
            .onAppear {
                if stableRecentIds.isEmpty {
                    stableRecentIds = store.state.recentSongs.map { $0.id }
                }
            }
            .onDisappear {
                searchTask?.cancel()
                searchTask = nil
            }
        }
    }

    // MARK: 左上角音源胶囊菜单

    private var enabledAudioSources: [AudioSource] {
        store.state.audioSources.filter { $0.enabled }
    }

    private var activeAudioSources: [AudioSource] {
        if !selectedAudioSourceId.isEmpty,
           let picked = enabledAudioSources.first(where: { $0.id == selectedAudioSourceId }) {
            return [picked]
        }
        return enabledAudioSources
    }

    private var activeSourceName: String {
        if !selectedAudioSourceId.isEmpty,
           let picked = enabledAudioSources.first(where: { $0.id == selectedAudioSourceId }) {
            return picked.name
        }
        return "全部音源"
    }

    private var sourceMenu: some View {
        Menu {
            Picker("音源", selection: $selectedAudioSourceId) {
                Text("全部已启用音源").tag("")
                ForEach(enabledAudioSources) { s in
                    Text(s.name).tag(s.id)
                }
            }
            Divider()
            Button { showSources = true } label: {
                Label("音源管理", systemImage: "slider.horizontal.3")
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "music.note.list")
                Text(activeSourceName)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.primary)
        }
    }

    // MARK: 歌曲

    @ViewBuilder
    private var songsContent: some View {
        if !trimmedQuery.isEmpty {
            if searching || !searched {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 56)
            } else if results.isEmpty {
                emptyHint(icon: "magnifyingglass", text: "没有找到歌曲")
            } else {
                songList(results)
            }
        } else if store.state.recentSongs.isEmpty {
            emptyHint(icon: "music.note", text: "还没有歌曲")
        } else {
            songList(orderedRecentSongs)
        }
    }

    // MARK: 专辑

    private var albumGroups: [AlbumGroup] {
        let pool = store.state.recentSongs + store.state.favorites
        var seen = Set<String>()
        var groups: [AlbumGroup] = []
        for song in pool {
            let title = song.album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未知专辑" : song.album
            let artist = song.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未知艺人" : song.artist
            let key = title + "|" + artist
            if seen.contains(key) { continue }
            seen.insert(key)
            var trackSeen = Set<String>()
            let tracks = pool.filter { item in
                let t = item.album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未知专辑" : item.album
                let a = item.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未知艺人" : item.artist
                return t == title && a == artist
            }.filter { trackSeen.insert($0.id).inserted }
            groups.append(
                AlbumGroup(
                    id: key,
                    title: title,
                    artist: artist,
                    cover: tracks.first?.cover ?? song.cover,
                    songs: tracks
                )
            )
        }
        return groups
    }

    @ViewBuilder
    private var albumsContent: some View {
        let albums = albumGroups
        if albums.isEmpty {
            emptyHint(icon: "square.stack", text: "还没有专辑")
        } else {
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14)
                ],
                alignment: .leading,
                spacing: 20
            ) {
                ForEach(albums) { album in
                    Button(action: { play(album.songs, at: 0) }) {
                        VStack(alignment: .leading, spacing: 6) {
                            Poster(url: album.cover, corner: 6)
                                .aspectRatio(1, contentMode: .fit)
                                .shadow(color: Color.black.opacity(pal.isDark ? 0.5 : 0.16), radius: 4, x: 0, y: 2)
                            Text(album.title)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(album.artist)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
        }
    }

    // MARK: 收藏

    @ViewBuilder
    private var favoritesContent: some View {
        if store.state.favorites.isEmpty {
            emptyHint(icon: "heart", text: "还没有收藏")
        } else {
            songList(store.state.favorites)
        }
    }

    // MARK: 通用列表

    private func songList(_ songs: [Song]) -> some View {
        VStack(spacing: 0) {
            ForEach(songs.indices, id: \.self) { i in
                SongRow(song: songs[i], isCurrent: player.current?.id == songs[i].id) {
                    play(songs, at: i)
                }
                if i < songs.count - 1 {
                    Divider().padding(.leading, 60)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
    }

    private func emptyHint(icon: String, text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 32, weight: .regular))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 72)
    }

    // MARK: 搜索与播放

    private func handleQueryChange(_ newValue: String) {
        searchTask?.cancel()
        searchTask = nil
        searchRequestId = UUID()
        searching = false
        searched = false
        let k = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.isEmpty {
            results = []
            return
        }
        searchTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            runSearch()
        }
    }

    @MainActor
    private func runSearch() {
        let k = trimmedQuery
        guard !k.isEmpty else { return }
        let sources = activeAudioSources
        let request = UUID()
        searchRequestId = request
        guard !sources.isEmpty else {
            results = []
            searching = false
            searched = true
            store.showToast("没有启用的音源")
            return
        }
        searching = true
        searched = false
        Task {
            let r = await AudioService.searchAll(sources: sources, key: k)
            guard searchRequestId == request else { return }
            results = r
            searching = false
            searched = true
        }
    }

    private func play(_ list: [Song], at index: Int) {
        guard list.indices.contains(index) else { return }
        Task { await player.playList(list, at: index, store: store) }
    }
}

private struct AlbumGroup: Identifiable {
    let id: String
    let title: String
    let artist: String
    let cover: String
    let songs: [Song]
}

// MARK: - 歌曲行（Apple Music 风格）

struct SongRow: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.orbis) private var pal
    let song: Song
    let isCurrent: Bool
    let onTap: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    Poster(url: song.cover, corner: 6)
                        .frame(width: 48, height: 48)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.name)
                            .font(.system(size: 15, weight: isCurrent ? .semibold : .regular))
                            .foregroundStyle(isCurrent ? pal.accent : Color.primary)
                            .lineLimit(1)
                        Text(song.artist.isEmpty ? "未知艺人" : song.artist)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isCurrent && player.loading {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 34)
            } else {
                Text(Fmt.duration(song.duration))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 34, alignment: .trailing)
            }

            Menu {
                Button {
                    store.toggleFavorite(song)
                } label: {
                    Label(
                        store.isFavorite(song) ? "取消收藏" : "收藏",
                        systemImage: store.isFavorite(song) ? "heart.fill" : "heart"
                    )
                }
                Button {
                    player.playNext(song)
                } label: {
                    Label("下一首播放", systemImage: "forward.end")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }
}