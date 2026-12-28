import SwiftUI
import UIKit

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
    /// 歌曲列表顺序快照：进页面时按当时的「最近播放」顺序钉住。之后点播只高亮当前行：
    /// 即使 recentSongs 因为「最近播放置顶」发生变化也不重排（新出现的歌追加到末尾，被移除的歌从快照剔除）
    @State private var pinnedRecentIds: [String] = []
    @State private var pinnedAlbumOrder: [String] = []
    @State private var didPinRecentOrder = false

    private var orderedRecentSongs: [Song] {
        let recent = store.state.recentSongs
        guard didPinRecentOrder else { return recent }
        var byId: [String: Song] = [:]
        for song in recent { byId[song.id] = song }
        var out: [Song] = []
        var seen = Set<String>()
        for id in pinnedRecentIds {
            if let song = byId[id], seen.insert(id).inserted {
                out.append(song)
            }
        }
        // 兜底：快照里没有但 recentSongs 里有的（极端情况 onChange 漏掉）追加在末尾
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
                pinRecentOrderIfNeeded()
            }
            .onChange(of: store.state.recentSongs) { newValue in
                syncPinnedRecentOrder(with: newValue)
            }
            .onDisappear {
                searchTask?.cancel()
                searchTask = nil
            }
        }
    }

    /// 进页面时钉住当前顺序（只钉一次：之后播放置顶不会改变「歌曲」和「专辑」列表顺序）
    private func pinRecentOrderIfNeeded() {
        guard !didPinRecentOrder else { return }
        didPinRecentOrder = true
        pinnedRecentIds = store.state.recentSongs.map { $0.id }
        pinnedAlbumOrder = rawAlbumGroups.map { $0.id }
    }

    /// recentSongs 变化时只做「增量同步」：新歌 / 新专辑追加到列表末尾，消失的移除，已有相对顺序不动
    private func syncPinnedRecentOrder(with songs: [Song]) {
        guard didPinRecentOrder else { return }
        let alive = songs.map { $0.id }
        let aliveSet = Set(alive)
        let known = Set(pinnedRecentIds)
        let additions = alive.filter { !known.contains($0) }
        if !additions.isEmpty {
            pinnedRecentIds.append(contentsOf: additions)
        }
        pinnedRecentIds.removeAll { !aliveSet.contains($0) }

        // 专辑格同理：点播让 recentSongs 置顶重排时，专辑格不跟着跳
        let albumKeys = rawAlbumGroups.map { $0.id }
        let albumAlive = Set(albumKeys)
        let albumKnown = Set(pinnedAlbumOrder)
        let albumAdditions = albumKeys.filter { !albumKnown.contains($0) }
        if !albumAdditions.isEmpty {
            pinnedAlbumOrder.append(contentsOf: albumAdditions)
        }
        pinnedAlbumOrder.removeAll { !albumAlive.contains($0) }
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

    /// 钉住顺序后的专辑列表：点播置顶 recentSongs 不会让专辑格重排；新专辑追加到末尾
    private var albumGroups: [AlbumGroup] {
        let groups = rawAlbumGroups
        guard didPinRecentOrder, !pinnedAlbumOrder.isEmpty else { return groups }
        var byKey: [String: AlbumGroup] = [:]
        for g in groups { byKey[g.id] = g }
        var out: [AlbumGroup] = []
        var seenKey = Set<String>()
        for key in pinnedAlbumOrder {
            if let g = byKey[key], seenKey.insert(key).inserted {
                out.append(g)
            }
        }
        for g in groups where seenKey.insert(g.id).inserted {
            out.append(g)
        }
        return out
    }

    /// 按「最近播放 + 收藏」池子实时分组出的专辑（顺序随 recentSongs 变化）
    private var rawAlbumGroups: [AlbumGroup] {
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
                            AudioCover(url: album.cover, corner: 6)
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

// MARK: - 音频封面（带缓存、换图不闪）

/// 音频封面加载器（歌曲行 / 专辑格 / 迷你播放条共用）：
/// 1. 同步命中内存缓存（ImageMemoryCache），视图重建时首帧就有图，不经过占位图；
/// 2. 换封面时保留上一张图，直到新图下载解码完成才替换，不出现「占位图闪一下」；
/// 3. 同一 URL 不重复下载；空 / 非法 / 加载失败落到占位，不显示错图。
final class AudioCoverLoader: ObservableObject {
    @Published private(set) var image: UIImage?
    private var displayedURL: String = ""
    private var task: Task<Void, Never>?

    init(url: String) {
        if let cached = ImageMemoryCache.shared.image(for: url) {
            image = cached
            displayedURL = url
        }
    }

    @MainActor
    func load(_ url: String) {
        let key = url
        guard key != displayedURL else { return }
        displayedURL = key
        task?.cancel()
        task = nil
        guard !key.isEmpty else {
            image = nil
            return
        }
        if let cached = ImageMemoryCache.shared.image(for: key) {
            image = cached
            return
        }
        guard let link = URL(string: key),
              let scheme = link.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            image = nil
            return
        }
        task = Task { @MainActor [weak self] in
            var img: UIImage?
            if let (data, _) = try? await URLSession.shared.data(from: link) {
                img = UIImage(data: data)
            }
            guard let self = self, !Task.isCancelled, self.displayedURL == key else { return }
            if let img = img {
                ImageMemoryCache.shared.store(img, for: key)
                self.image = img
            } else {
                // 新封面确实下载失败：回落占位，宁可没有图也不留着上一首的封面
                self.image = nil
            }
        }
    }

    deinit {
        task?.cancel()
    }
}

/// 音频封面视图：内置缓存 + 换图不闪
struct AudioCover: View {
    let url: String
    var corner: CGFloat = 6
    @StateObject private var loader: AudioCoverLoader

    init(url: String, corner: CGFloat = 6) {
        self.url = url
        self.corner = corner
        _loader = StateObject(wrappedValue: AudioCoverLoader(url: url))
    }

    var body: some View {
        Color.clear
            .overlay {
                if let img = loader.image {
                    Image(uiImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    placeholder
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .task(id: url) {
                await loader.load(url)
            }
    }

    private var placeholder: some View {
        ZStack {
            Color(.systemGray5)
            Image(systemName: "photo")
                .font(.system(size: 20))
                .foregroundColor(.secondary.opacity(0.45))
        }
    }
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
                    AudioCover(url: song.cover, corner: 6)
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