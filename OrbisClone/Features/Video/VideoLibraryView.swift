import SwiftUI

struct VideoPick: Identifiable {
    var id: String { brief.id }
    let source: VideoSource
    let brief: VideoBrief
}

struct VideoLibraryView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal

    @State private var query = ""
    @State private var results: [VideoBrief] = []
    @State private var searching = false
    @State private var searched = false
    @State private var showSources = false
    @State private var pick: VideoPick?
    @State private var browseSource: VideoSource?
    @State private var playCtx: PlayContext?
    @State private var openingHistoryId: String?

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        ZStack {
            pal.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    searchBar
                    if searching {
                        LoadingRow(text: "正在并行搜索 \(store.state.videoSources.filter { $0.enabled }.count) 个片源…")
                    } else if searched {
                        searchResults
                    } else {
                        historySection
                        sourceSection
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 30)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .sheet(isPresented: $showSources) {
            VideoSourceView()
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
        .sheet(item: $pick) { p in
            VideoDetailView(source: p.source, brief: p.brief)
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
        .sheet(item: $browseSource) { s in
            VideoBrowseView(source: s)
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
        .fullScreenCover(item: $playCtx) { ctx in
            VideoPlayerView(ctx: ctx)
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
    }

    // MARK: 头部

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("影库")
                    .font(.system(size: 30, weight: .semibold, design: .serif))
                    .foregroundColor(pal.ink)
                Text("\(store.state.videoSources.filter { $0.enabled }.count) 个启用片源 · \(store.state.videoHistory.count) 条观影记录")
                    .font(.system(size: 12))
                    .foregroundColor(pal.sub)
            }
            Spacer()
            HeaderIconButton(symbol: "film", tint: pal.accent) { showSources = true }
        }
    }

    // MARK: 搜索

    private var searchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(pal.sub)
                TextField("电影 / 剧集 / 综艺", text: $query)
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
    }

    @ViewBuilder
    private var searchResults: some View {
        if results.isEmpty {
            EmptyHint(icon: "film", title: "没有找到相关影视", detail: "换个关键词试试；不同片源收录内容不同，也可以点右上角管理并启用更多片源")
        } else {
            HStack {
                Text("共 \(results.count) 条结果")
                    .font(.system(size: 10))
                    .foregroundColor(pal.sub)
                Spacer()
                Button("清除搜索") {
                    results = []
                    searched = false
                    query = ""
                }
                .font(.system(size: 11))
                .foregroundColor(pal.accent)
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                ForEach(results.indices, id: \.self) { i in
                    let b = results[i]
                    Button(action: { openDetail(b) }) {
                        VideoCard(brief: b)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: 观看记录

    private var historySection: some View {
        Group {
            if !store.state.videoHistory.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "继续观看", trailing: "\(store.state.videoHistory.count) 条")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(Array(store.state.videoHistory.prefix(10))) { h in
                                Button(action: { openHistory(h) }) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Poster(url: h.poster, corner: 10)
                                            .frame(width: 132, height: 80)
                                            .overlay(alignment: .bottomLeading) {
                                                GeometryReader { geo in
                                                    ZStack(alignment: .leading) {
                                                        Capsule().fill(Color.white.opacity(0.25))
                                                        Capsule()
                                                            .fill(pal.accent)
                                                            .frame(width: geo.size.width * CGFloat(min(1, max(0, h.duration > 0 ? h.progress / h.duration : 0))))
                                                    }
                                                }
                                                .frame(height: 3)
                                                .padding(.horizontal, 6)
                                                .padding(.bottom, 5)
                                            }
                                        Text(h.title)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundColor(pal.ink)
                                            .lineLimit(1)
                                            .frame(width: 132, alignment: .leading)
                                        Text(openingHistoryId == h.id ? "载入中…" : h.episodeName)
                                            .font(.system(size: 10))
                                            .foregroundColor(pal.sub)
                                            .lineLimit(1)
                                            .frame(width: 132, alignment: .leading)
                                    }
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive, action: {
                                        store.removeVideoHistory(vodId: h.vodId, sourceId: h.sourceId)
                                    }) {
                                        Label("删除记录", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    // MARK: 我的片源

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "我的片源", trailing: "点按进入片库浏览")
            if store.state.videoSources.isEmpty {
                EmptyHint(icon: "film", title: "还没有影视源", detail: "点右上角进入片源管理，一键导入 LibreTV 片源列表或恢复预置片源")
                    .cardStyle()
                Button(action: { showSources = true }) {
                    Text("管理影视源")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(pal.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            } else {
                VStack(spacing: 0) {
                    ForEach(store.state.videoSources) { s in
                        Button(action: {
                            if s.enabled {
                                browseSource = s
                            } else {
                                store.showToast("该片源已停用，请先在片源管理中启用")
                            }
                        }) {
                            HStack(spacing: 12) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(pal.accentSoft)
                                        .frame(width: 38, height: 38)
                                    Image(systemName: "play.tv")
                                        .font(.system(size: 15))
                                        .foregroundColor(pal.accent)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(s.name)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(s.enabled ? pal.ink : pal.sub)
                                            .lineLimit(1)
                                        if !s.group.isEmpty {
                                            TagChip(text: s.group, tint: pal.sub)
                                        }
                                    }
                                    Text(URL(string: s.api)?.host ?? s.api)
                                        .font(.system(size: 10))
                                        .foregroundColor(pal.sub)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if s.enabled {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(pal.sub.opacity(0.6))
                                } else {
                                    Text("已停用")
                                        .font(.system(size: 10))
                                        .foregroundColor(pal.sub)
                                }
                            }
                            .padding(.vertical, 9)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if s.id != store.state.videoSources.last?.id {
                            Divider().background(pal.line)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .cardStyle(corner: 16)
            }
        }
    }

    // MARK: 逻辑

    private func openDetail(_ b: VideoBrief) {
        guard let src = store.state.videoSources.first(where: { $0.id == b.sourceId }) else {
            store.showToast("该片源已删除")
            return
        }
        pick = VideoPick(source: src, brief: b)
    }

    private func openHistory(_ h: VideoHistory) {
        guard let src = store.state.videoSources.first(where: { $0.id == h.sourceId }) else {
            store.showToast("该记录对应的片源已删除")
            return
        }
        openingHistoryId = h.id
        Task {
            let detail = await VideoService.fetchDetail(source: src, vodId: h.vodId)
            openingHistoryId = nil
            if let ctx = VideoService.makeContext(
                source: src, vodId: h.vodId, title: h.title, poster: h.poster,
                detail: detail, lineIndex: h.lineIndex, episodeIndex: h.episodeIndex, preferURL: h.url
            ) {
                playCtx = ctx
            } else {
                store.showToast("无法恢复播放：片源详情获取失败")
            }
        }
    }

    @MainActor
    private func runSearch() {
        let k = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.isEmpty || searching { return }
        searching = true
        searched = false
        results = []
        let sources = store.state.videoSources.filter { $0.enabled }
        if sources.isEmpty {
            searching = false
            store.showToast("没有启用的影视源，请先到片源管理启用")
            return
        }
        Task {
            let r = await VideoService.searchAll(sources: sources, key: k)
            results = r
            searching = false
            searched = true
        }
    }
}

// MARK: - 影视卡片

struct VideoCard: View {
    @Environment(\.orbis) private var pal
    let brief: VideoBrief

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Poster(url: brief.poster, corner: 10)
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                if !brief.remark.isEmpty {
                    Text(brief.remark)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.6))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .padding(5)
                }
            }
            Text(brief.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(pal.ink)
                .lineLimit(1)
            Text(meta)
                .font(.system(size: 10))
                .foregroundColor(pal.sub)
                .lineLimit(1)
        }
    }

    private var meta: String {
        var parts: [String] = []
        if !brief.typeName.isEmpty { parts.append(brief.typeName) }
        if !brief.year.isEmpty { parts.append(brief.year) }
        if parts.isEmpty { parts.append(brief.sourceName) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - 片库浏览（分类 + 分页）

struct VideoBrowseView: View {
    let source: VideoSource
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var categories: [VideoCategory] = []
    @State private var selectedCategory = ""
    @State private var items: [VideoBrief] = []
    @State private var page = 1
    @State private var loading = false
    @State private var loadingMore = false
    @State private var hasMore = true
    @State private var pick: VideoPick?
    @State private var started = false

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                pal.bg.ignoresSafeArea()
                VStack(spacing: 0) {
                    categoryBar
                    ScrollView {
                        if loading && items.isEmpty {
                            LoadingRow(text: "正在加载片库…")
                                .padding(.top, 30)
                        } else if items.isEmpty {
                            EmptyHint(icon: "film", title: "该片源暂无内容", detail: "片源可能暂时失效或需要换分类，可在片源管理切换其他片源")
                                .padding(.top, 30)
                        } else {
                            LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                                ForEach(items.indices, id: \.self) { i in
                                    Button(action: { pick = VideoPick(source: source, brief: items[i]) }) {
                                        VideoCard(brief: items[i])
                                    }
                                    .buttonStyle(.plain)
                                    .onAppear {
                                        if i >= items.count - 4 && hasMore && !loadingMore && !loading {
                                            loadPage(reset: false)
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 12)
                            .padding(.bottom, 16)

                            if loadingMore {
                                LoadingRow(text: "加载更多…")
                            } else if !hasMore {
                                Text("没有更多了")
                                    .font(.caption)
                                    .foregroundColor(pal.sub)
                                    .padding(.vertical, 14)
                            }
                        }
                    }
                }
            }
            .navigationTitle(source.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundColor(pal.accent)
                }
            }
            .sheet(item: $pick) { p in
                VideoDetailView(source: p.source, brief: p.brief)
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
        }
        .onAppear {
            if !started {
                started = true
                loadPage(reset: true)
                Task {
                    let cats = await VideoService.fetchCategories(source: source)
                    categories = cats
                }
            }
        }
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryChip(title: "全部", id: "")
                ForEach(categories) { c in
                    categoryChip(title: c.name, id: c.id)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private func categoryChip(title: String, id: String) -> some View {
        let selected = selectedCategory == id
        return Button(action: {
            if selectedCategory != id {
                selectedCategory = id
                loadPage(reset: true)
            }
        }) {
            Text(title)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundColor(selected ? .white : pal.sub)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(selected ? pal.accent : pal.card)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(pal.line, lineWidth: selected ? 0 : 0.6))
        }
        .buttonStyle(.plain)
    }

    @MainActor
    private func loadPage(reset: Bool) {
        if loading || loadingMore { return }
        if reset {
            loading = true
            page = 1
            hasMore = true
            items = []
        } else {
            loadingMore = true
        }
        let targetPage = reset ? 1 : page
        let cat = selectedCategory
        Task {
            let list = await VideoService.fetchList(source: source, categoryId: cat, page: targetPage)
            if reset {
                items = list
                page = 2
                hasMore = list.count >= 16
                loading = false
            } else {
                items.append(contentsOf: list)
                page += 1
                hasMore = list.count >= 16
                loadingMore = false
            }
        }
    }
}