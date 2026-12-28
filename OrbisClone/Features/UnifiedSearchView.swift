import SwiftUI

struct UnifiedSearchView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var submittedKey = ""
    @State private var searching = false
    @State private var didSearch = false
    @State private var bookResults: [OnlineBook] = []
    @State private var songResults: [Song] = []
    @State private var videoResults: [VideoBrief] = []
    @State private var addingKey: String?
    @State private var addedKeys: Set<String> = []
    @State private var showAllBooks = false
    @State private var showAllSongs = false
    @State private var showAllVideos = false
    @State private var pick: VideoPick?
    @State private var showOnlineSearch = false

    var body: some View {
        ZStack {
            pal.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                if searching {
                    LoadingRow(text: "正在同时搜索书库、音源与影视…")
                        .padding(.top, 30)
                    Spacer()
                } else if !didSearch {
                    ScrollView {
                        EmptyHint(
                            icon: "sparkles",
                            title: "聚合搜索",
                            detail: "一次输入，同时检索所有已启用的书源、音源与影视源；结果分「书库 / 音源 / 影库」三栏呈现。"
                        )
                        .padding(.top, 44)
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 22) {
                            booksSection
                            songsSection
                            videosSection
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                        .padding(.bottom, 30)
                    }
                }
            }
        }
        .sheet(item: $pick) { p in
            VideoDetailView(source: p.source, brief: p.brief)
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
        .sheet(isPresented: $showOnlineSearch) {
            OnlineSearchView(initialQuery: submittedKey)
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
    }

    // MARK: 顶部搜索栏

    private var topBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(pal.sub)
                TextField("搜索书、歌、影视…", text: $query)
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
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .background(pal.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(searching || query.trimmingCharacters(in: .whitespaces).isEmpty)
            .opacity(searching || query.trimmingCharacters(in: .whitespaces).isEmpty ? 0.6 : 1)

            Button(action: { dismiss() }) {
                Text("关闭")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(pal.sub)
                    .frame(height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    // MARK: 书库

    private var booksSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "书库", trailing: bookResults.isEmpty ? "无结果" : "\(bookResults.count) 条")
            if bookResults.isEmpty {
                Text("未在已启用的书源中找到《\(submittedKey)》")
                    .font(.system(size: 12))
                    .foregroundColor(pal.sub)
            } else {
                let limit = showAllBooks ? bookResults.count : min(4, bookResults.count)
                VStack(spacing: 0) {
                    ForEach(0..<limit, id: \.self) { i in
                        bookRow(bookResults[i])
                        if i < limit - 1 {
                            Divider().background(pal.line)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .cardStyle(corner: 14)

                HStack(spacing: 14) {
                    if bookResults.count > 4 {
                        Button(showAllBooks ? "收起" : "展开全部 \(bookResults.count) 条") {
                            showAllBooks.toggle()
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(pal.accent)
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    Button("在书库中查看") { showOnlineSearch = true }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(pal.accent)
                        .buttonStyle(.plain)
                }
            }
        }
    }

    private func bookRow(_ o: OnlineBook) -> some View {
        let key = o.sourceId + "|" + o.bookUrl
        return HStack(spacing: 10) {
            Poster(url: o.cover, corner: 6)
                .frame(width: 36, height: 50)
            VStack(alignment: .leading, spacing: 3) {
                Text(o.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(pal.ink)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if !o.author.isEmpty {
                        Text(o.author)
                            .font(.system(size: 10))
                            .foregroundColor(pal.sub)
                            .lineLimit(1)
                    }
                    TagChip(text: o.sourceName, tint: pal.accent)
                }
            }
            Spacer(minLength: 4)
            if addingKey == key {
                ProgressView()
            } else if isOnShelf(o) {
                Text("已在书架")
                    .font(.system(size: 11))
                    .foregroundColor(pal.sub)
            } else {
                Button(action: { Task { await addBook(o) } }) {
                    Text("加入")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(pal.accent)
                        .clipShape(Capsule())
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 6)
    }

    // MARK: 音源

    private var songsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "音源", trailing: songResults.isEmpty ? "无结果" : "\(songResults.count) 首")
            if songResults.isEmpty {
                Text("未在已启用的音源中找到《\(submittedKey)》")
                    .font(.system(size: 12))
                    .foregroundColor(pal.sub)
            } else {
                let limit = showAllSongs ? songResults.count : min(6, songResults.count)
                VStack(spacing: 0) {
                    ForEach(0..<limit, id: \.self) { i in
                        let s = songResults[i]
                        SongRow(song: s, isCurrent: player.current?.id == s.id) {
                            Task { await player.playList(songResults, at: i, store: store) }
                        }
                        if i < limit - 1 {
                            Divider().background(pal.line)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .cardStyle(corner: 14)

                if songResults.count > 6 {
                    Button(showAllSongs ? "收起" : "展开全部 \(songResults.count) 首") {
                        showAllSongs.toggle()
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(pal.accent)
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: 影库

    private var videosSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "影库", trailing: videoResults.isEmpty ? "无结果" : "\(videoResults.count) 条")
            if videoResults.isEmpty {
                Text("未在已启用的影视源中找到《\(submittedKey)》")
                    .font(.system(size: 12))
                    .foregroundColor(pal.sub)
            } else {
                let limit = showAllVideos ? videoResults.count : min(4, videoResults.count)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], alignment: .leading, spacing: 14) {
                    ForEach(0..<limit, id: \.self) { i in
                        let b = videoResults[i]
                        Button(action: { openVideo(b) }) {
                            VideoCard(brief: b)
                        }
                        .buttonStyle(.plain)
                    }
                }
                if videoResults.count > 4 {
                    Button(showAllVideos ? "收起" : "展开全部 \(videoResults.count) 条") {
                        showAllVideos.toggle()
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(pal.accent)
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: 逻辑

    private func isOnShelf(_ o: OnlineBook) -> Bool {
        if addedKeys.contains(o.sourceId + "|" + o.bookUrl) { return true }
        return store.state.books.contains(where: { $0.sourceId == o.sourceId && $0.sourceBookUrl == o.bookUrl })
    }

    @MainActor
    private func addBook(_ o: OnlineBook) async {
        let key = o.sourceId + "|" + o.bookUrl
        if addingKey == key || isOnShelf(o) { return }
        guard let src = store.state.bookSources.first(where: { $0.id == o.sourceId }) else {
            store.showToast("书源不存在")
            return
        }
        addingKey = key
        let res = await BookService.prepareForShelf(source: src, online: o)
        addingKey = nil
        if let id = store.addPreparedBook(res) {
            addedKeys.insert(key)
            store.showToast("已加入书架：\(o.title)")
            if let b = store.book(by: id), !b.coverURL.isEmpty {
                store.downloadCover(for: id, urlString: b.coverURL)
            }
        }
    }

    private func openVideo(_ b: VideoBrief) {
        guard let src = store.state.videoSources.first(where: { $0.id == b.sourceId }) else {
            store.showToast("该片源已删除")
            return
        }
        pick = VideoPick(source: src, brief: b)
    }

    @MainActor
    private func runSearch() {
        let k = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.isEmpty || searching { return }
        searching = true
        didSearch = false
        submittedKey = k
        bookResults = []
        songResults = []
        videoResults = []
        showAllBooks = false
        showAllSongs = false
        showAllVideos = false
        let sourcesB = store.state.bookSources
        let sourcesA = store.state.audioSources
        let sourcesV = store.state.videoSources
        Task {
            async let rb = BookService.searchAll(sources: sourcesB, key: k)
            async let ra = AudioService.searchAll(sources: sourcesA, key: k)
            async let rv = VideoService.searchAll(sources: sourcesV, key: k)
            let (books, songs, videos) = await (rb, ra, rv)
            bookResults = books
            songResults = songs
            videoResults = videos
            searching = false
            didSearch = true
        }
    }
}