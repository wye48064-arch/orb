import SwiftUI

struct AudioLibraryView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.orbis) private var pal

    @State private var mode = 0
    @State private var query = ""
    @State private var results: [Song] = []
    @State private var searching = false
    @State private var searched = false
    @State private var showSources = false

    var body: some View {
        ZStack {
            pal.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    modeBar
                    switch mode {
                    case 1:
                        favoritesList
                    case 2:
                        recentList
                    default:
                        searchArea
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 30)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .sheet(isPresented: $showSources) {
            AudioSourceView()
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
    }

    // MARK: 头部

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("音库")
                    .font(.system(size: 30, weight: .semibold, design: .serif))
                    .foregroundColor(pal.ink)
                Text("\(store.state.audioSources.filter { $0.enabled }.count) 个启用音源 · \(store.state.favorites.count) 首收藏")
                    .font(.system(size: 12))
                    .foregroundColor(pal.sub)
            }
            Spacer()
            HeaderIconButton(symbol: "waveform", tint: pal.accent) { showSources = true }
        }
    }

    // MARK: 模式切换

    private var modeBar: some View {
        HStack(spacing: 8) {
            modeChip(title: "搜索", index: 0)
            modeChip(title: "收藏 \(store.state.favorites.count)", index: 1)
            modeChip(title: "最近 \(store.state.recentSongs.count)", index: 2)
        }
    }

    private func modeChip(title: String, index: Int) -> some View {
        let selected = mode == index
        return Button(action: { mode = index }) {
            Text(title)
                .font(.system(size: 13, weight: selected ? .semibold : .regular))
                .foregroundColor(selected ? .white : pal.sub)
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .background(selected ? pal.accent : pal.card)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(pal.line, lineWidth: selected ? 0 : 0.6)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: 搜索

    private var searchArea: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(pal.sub)
                    TextField("歌曲 / 歌手 / 专辑", text: $query)
                        .font(.system(size: 14))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { runSearch() }
                    if !query.isEmpty {
                        Button(action: { query = "" }) {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(pal.sub.opacity(0.6))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(pal.card)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(pal.line, lineWidth: 0.6)
                )

                Button(action: { runSearch() }) {
                    Text("搜索")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 40)
                        .background(pal.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(searching || query.trimmingCharacters(in: .whitespaces).isEmpty)
                .opacity(searching || query.trimmingCharacters(in: .whitespaces).isEmpty ? 0.6 : 1)
            }

            if searching {
                LoadingRow(text: "正在搜索已启用的音源…")
            } else if searched {
                if results.isEmpty {
                    EmptyHint(icon: "music.note.list", title: "没有找到歌曲", detail: "换个关键词试试；网易云直连仅免费歌曲可直接播放，VIP 歌曲可切到 Apple iTunes 试听 30 秒片段")
                } else {
                    Text("共 \(results.count) 首 · 点按整列表循环播放")
                        .font(.system(size: 10))
                        .foregroundColor(pal.sub)
                    VStack(spacing: 0) {
                        ForEach(results.indices, id: \.self) { i in
                            SongRow(song: results[i], isCurrent: player.current?.id == results[i].id) {
                                play(results, at: i)
                            }
                            if i < results.count - 1 {
                                Divider().background(pal.line)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .cardStyle(corner: 16)
                }
            } else {
                EmptyHint(
                    icon: "waveform",
                    title: "搜一首歌",
                    detail: "会同时检索所有已启用音源：网易云直连、Apple iTunes 试听、GD 聚合音源与自定义音源"
                )
                .cardStyle()
            }
        }
    }

    // MARK: 收藏

    private var favoritesList: some View {
        Group {
            if store.state.favorites.isEmpty {
                EmptyHint(icon: "heart", title: "还没有收藏", detail: "在歌曲行右侧点 ♥ 即可收藏")
                    .cardStyle()
            } else {
                VStack(spacing: 0) {
                    ForEach(store.state.favorites.indices, id: \.self) { i in
                        let s = store.state.favorites[i]
                        SongRow(song: s, isCurrent: player.current?.id == s.id) {
                            play(store.state.favorites, at: i)
                        }
                        if i < store.state.favorites.count - 1 {
                            Divider().background(pal.line)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .cardStyle(corner: 16)
            }
        }
    }

    // MARK: 最近

    private var recentList: some View {
        Group {
            if store.state.recentSongs.isEmpty {
                EmptyHint(icon: "clock", title: "还没有播放记录", detail: "播放过的歌曲会自动出现在这里")
                    .cardStyle()
            } else {
                VStack(spacing: 0) {
                    ForEach(store.state.recentSongs.indices, id: \.self) { i in
                        let s = store.state.recentSongs[i]
                        SongRow(song: s, isCurrent: player.current?.id == s.id) {
                            play(store.state.recentSongs, at: i)
                        }
                        if i < store.state.recentSongs.count - 1 {
                            Divider().background(pal.line)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .cardStyle(corner: 16)
            }
        }
    }

    // MARK: 逻辑

    private func play(_ list: [Song], at index: Int) {
        Task { await player.playList(list, at: index, store: store) }
    }

    @MainActor
    private func runSearch() {
        let k = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.isEmpty || searching { return }
        searching = true
        searched = false
        results = []
        let sources = store.state.audioSources.filter { $0.enabled }
        if sources.isEmpty {
            searching = false
            store.showToast("没有启用的音源，请先去音源管理开启")
            return
        }
        Task {
            let r = await AudioService.searchAll(sources: sources, key: k)
            results = r
            searching = false
            searched = true
        }
    }
}

// MARK: - 歌曲行

struct SongRow: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.orbis) private var pal
    let song: Song
    let isCurrent: Bool
    let onTap: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Poster(url: song.cover, corner: 8)
                .frame(width: 46, height: 46)

            VStack(alignment: .leading, spacing: 2) {
                Text(song.name)
                    .font(.system(size: 14, weight: isCurrent ? .semibold : .regular))
                    .foregroundColor(isCurrent ? pal.accent : pal.ink)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(pal.sub)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if isCurrent && player.loading {
                ProgressView()
            } else {
                Text(Fmt.duration(song.duration))
                    .font(.system(size: 11))
                    .foregroundColor(pal.sub)
            }

            Button(action: { store.toggleFavorite(song) }) {
                Image(systemName: store.isFavorite(song) ? "heart.fill" : "heart")
                    .font(.system(size: 14))
                    .foregroundColor(store.isFavorite(song) ? pal.accent : pal.sub)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture { onTap() }
    }

    private var subtitle: String {
        var parts: [String] = []
        if !song.artist.isEmpty { parts.append(song.artist) }
        if !song.album.isEmpty { parts.append(song.album) }
        if parts.isEmpty { parts.append(kindLabel) }
        return parts.joined(separator: " · ")
    }

    private var kindLabel: String {
        switch song.kind {
        case "netease": return "网易云"
        case "itunes": return "iTunes 试听"
        case "gd": return "GD 聚合"
        case "custom": return "自定义音源"
        default: return "未知来源"
        }
    }
}