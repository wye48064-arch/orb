import SwiftUI
import Combine
import UIKit
import UniformTypeIdentifiers
import PhotosUI
import AVFoundation

struct VideoPick: Identifiable {
    var id: String { brief.id }
    let source: VideoSource
    let brief: VideoBrief
}

// MARK: - 通用：把一条观影记录还原成播放上下文（支持影视源 / 本地视频 / 网络链接）

@MainActor
func orbisHistoryContext(_ h: VideoHistory, store: AppStore) async -> PlayContext? {
    if h.sourceId == "local" || h.sourceId == "netlink" {
        var playURL = h.url
        if h.sourceId == "local" {
            if let v = store.state.localVideos.first(where: { $0.id == h.vodId }) {
                let fileURL = store.localVideoURL(v)
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    playURL = fileURL.absoluteString
                }
            }
        }
        guard !playURL.isEmpty else { return nil }
        let epTitle = h.episodeName.isEmpty ? h.title : h.episodeName
        let ep = VideoEpisode(id: 0, title: epTitle, url: playURL)
        return PlayContext(
            sourceId: h.sourceId,
            sourceName: h.sourceName,
            vodId: h.vodId,
            title: h.title,
            poster: "",
            lines: [VideoLine(id: 0, name: h.sourceName, episodes: [ep])],
            lineIndex: 0,
            episodeIndex: 0
        )
    }
    guard let src = store.state.videoSources.first(where: { $0.id == h.sourceId }) else { return nil }
    let detail = await VideoService.fetchDetail(source: src, vodId: h.vodId)
    return VideoService.makeContext(
        source: src,
        vodId: h.vodId,
        title: h.title,
        poster: h.poster,
        detail: detail,
        lineIndex: h.lineIndex,
        episodeIndex: h.episodeIndex,
        preferURL: h.url
    )
}

// MARK: - 影库首页（SenPlayer 风格：全屏轮播 + 继续观看 + 热门推荐）

struct VideoLibraryView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal

    @State private var showSearch = false
    @State private var showSources = false
    @State private var showRecords = false
    @State private var showLibrary = false
    @State private var pick: VideoPick?
    @State private var browseSource: VideoSource?
    @State private var playCtx: PlayContext?
    @State private var openingId: String?

    @State private var selectedSourceId = ""
    @State private var items: [VideoBrief] = []
    @State private var feedPage = 1
    @State private var feedLoading = false
    @State private var feedLoadingMore = false
    @State private var feedHasMore = true
    @State private var feedError = ""
    @State private var feedRequestId = UUID()
    @State private var heroPage = 0
    @State private var started = false

    private let heroTimer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    private let recommendColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    private var enabledSources: [VideoSource] {
        store.state.videoSources.filter { $0.enabled }
    }

    private var currentSource: VideoSource? {
        enabledSources.first(where: { $0.id == selectedSourceId }) ?? enabledSources.first
    }

    private var heroItems: [VideoBrief] {
        Array(items.filter { !$0.poster.isEmpty }.prefix(6))
    }

    private var recommendItems: [VideoBrief] {
        let heroIds = Set(heroItems.map { $0.id })
        return items.filter { !heroIds.contains($0.id) }
    }

    var body: some View {
        ZStack {
            OrbisBackdrop(pal: pal).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    topBar
                    searchEntry
                    if enabledSources.isEmpty {
                        noSourceCard
                    } else {
                        heroSection
                        quickActions
                        continueWatchingSection
                        recommendSection
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 110)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .sheet(isPresented: $showSearch) {
            VideoSearchView()
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
        .sheet(isPresented: $showRecords) {
            VideoRecordsView(initialSegment: 0)
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
        .sheet(isPresented: $showLibrary) {
            VideoResourceLibraryView()
                .environmentObject(store)
                .environment(\.orbis, pal)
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
        .onAppear {
            if !started {
                started = true
                ensureSourceAndLoad()
            }
        }
        .onChange(of: store.state.videoSources) { _ in
            ensureSourceAndLoad()
        }
        .onReceive(heroTimer) { _ in
            guard heroItems.count > 1, !feedLoading else { return }
            withAnimation(.easeInOut(duration: 0.5)) {
                heroPage = (heroPage + 1) % heroItems.count
            }
        }
    }

    // MARK: 顶栏

    private var topSubtitle: String {
        var parts: [String] = []
        parts.append("\(enabledSources.count) 个启用片源")
        if let s = currentSource { parts.append(s.name) }
        if feedLoading { parts.append("载入中…") } else if !items.isEmpty { parts.append("共 \(items.count) 部") }
        return parts.joined(separator: " · ")
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("影视")
                    .font(.system(size: 30, weight: .semibold, design: .serif))
                    .foregroundColor(pal.ink)
                Text(topSubtitle)
                    .font(.system(size: 11))
                    .foregroundColor(pal.sub)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(action: { showSearch = true }) { topIcon("magnifyingglass") }
                .buttonStyle(.plain)
            Button(action: { showRecords = true }) { topIcon("clock.arrow.circlepath") }
                .buttonStyle(.plain)
            Button(action: { showLibrary = true }) { topIcon("square.grid.2x2") }
                .buttonStyle(.plain)
        }
    }

    private func topIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .medium))
            .foregroundColor(pal.ink)
            .frame(width: 38, height: 38)
            .liquidGlassCircle(
                fillOpacity: 0.58,
                depth: 0.6,
                interactive: true
            )
    }

    private var searchEntry: some View {
        Button(action: { showSearch = true }) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(pal.sub)
                Text("搜索电影 / 剧集 / 综艺")
                    .foregroundColor(pal.sub)
                    .font(.system(size: 14))
                Spacer()
                TagChip(text: "多片源", tint: pal.accent)
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .liquidGlassCapsule(
                fillOpacity: 0.58,
                depth: 0.7,
                interactive: true
            )
        }
        .buttonStyle(.plain)
    }

    private var noSourceCard: some View {
        VStack(spacing: 12) {
            EmptyHint(icon: "film", title: "还没有启用的影视源", detail: "点右上角资源库进入片源管理，一键导入 LibreTV 片源列表或恢复 6 个预置片源")
            HStack(spacing: 10) {
                Button(action: { showSources = true }) {
                    Text("管理影视源")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(pal.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                Button(action: {
                    store.restoreDefaultVideoSources()
                    store.showToast("已恢复 6 个预置片源")
                }) {
                    Text("恢复预置片源")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(pal.accent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .cardStyle(corner: 12)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .cardStyle(corner: 18)
    }

    // MARK: 全屏轮播

    @ViewBuilder
    private var heroSection: some View {
        if heroItems.isEmpty {
            if feedLoading {
                ZStack {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(pal.card.opacity(0.55))
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("正在加载影片推荐…")
                            .font(.system(size: 12))
                            .foregroundColor(pal.sub)
                    }
                }
                .frame(height: 300)
            } else {
                VStack(spacing: 10) {
                    EmptyHint(icon: "film", title: "暂时没有加载到内容", detail: feedError.isEmpty ? "当前片源可能暂时不可用，换一个片源或稍后重试" : feedError)
                    Button(action: { loadFeed(reset: true) }) {
                        Text("重新加载")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 24)
                            .frame(height: 38)
                            .background(pal.accent)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity)
                .padding(14)
                .cardStyle(corner: 20)
            }
        } else {
            VStack(spacing: 10) {
                TabView(selection: $heroPage) {
                    ForEach(Array(heroItems.enumerated()), id: \.offset) { idx, b in
                        VideoHeroSlide(
                            brief: b,
                            opening: openingId == b.id,
                            onPlay: { playBrief(b) },
                            onDetail: { openDetail(b) }
                        )
                        .tag(idx)
                    }
                }
                .tabViewStyle(PageTabViewStyle(indexDisplayMode: .never))
                .frame(height: 420)
                VideoHeroDots(
                    count: heroItems.count,
                    index: heroPage,
                    accent: pal.accent,
                    idle: pal.sub
                )
            }
            .padding(.horizontal, -16)
        }
    }

    // MARK: 快捷入口

    private var quickActions: some View {
        HStack(spacing: 10) {
            quickAction(title: "搜索", icon: "magnifyingglass") { showSearch = true }
            quickAction(title: "片库", icon: "square.grid.2x2") {
                if let s = currentSource {
                    browseSource = s
                } else {
                    showSources = true
                }
            }
            quickAction(title: "记录", icon: "clock.arrow.circlepath") { showRecords = true }
            quickAction(title: "资源库", icon: "rectangle.grid.2x2") { showLibrary = true }
        }
    }

    private func quickAction(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(pal.accent)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(pal.ink)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .cardStyle(corner: 16)
        }
        .buttonStyle(.plain)
    }

    // MARK: 继续观看

    @ViewBuilder
    private var continueWatchingSection: some View {
        if !store.state.videoHistory.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("继续观看")
                        .font(.system(.headline, design: .serif))
                        .foregroundColor(pal.ink)
                    Spacer()
                    Button("全部记录") { showRecords = true }
                        .font(.system(size: 12))
                        .foregroundColor(pal.accent)
                        .buttonStyle(.plain)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Array(store.state.videoHistory.prefix(12))) { h in
                            Button(action: { openHistory(h) }) {
                                ContinueWatchingCard(h: h, opening: openingId == h.id, accent: pal.accent)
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

    // MARK: 热门推荐

    private var recommendSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("热门推荐")
                    .font(.system(.headline, design: .serif))
                    .foregroundColor(pal.ink)
                Spacer()
                if feedLoadingMore {
                    ProgressView().scaleEffect(0.7)
                } else if let s = currentSource {
                    Text(s.name)
                        .font(.system(size: 11))
                        .foregroundColor(pal.sub)
                        .lineLimit(1)
                }
            }

            if enabledSources.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(enabledSources) { s in
                            sourceChip(s)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if recommendItems.isEmpty {
                if feedLoading {
                    LoadingRow(text: "正在加载推荐…")
                } else if feedHasMore {
                    LoadingRow(text: "正在加载更多…")
                        .onAppear { loadFeed(reset: false) }
                } else {
                    Text("该片源暂时没有更多推荐")
                        .font(.system(size: 12))
                        .foregroundColor(pal.sub)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                }
            } else {
                LazyVGrid(columns: recommendColumns, alignment: .leading, spacing: 14) {
                    ForEach(recommendItems) { b in
                        Button(action: { openDetail(b) }) {
                            VideoPosterTile(brief: b)
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            if b.id == recommendItems.last?.id {
                                loadFeed(reset: false)
                            }
                        }
                    }
                }
                if feedLoadingMore {
                    LoadingRow(text: "加载更多…")
                } else if !feedHasMore {
                    Text("没有更多了")
                        .font(.system(size: 11))
                        .foregroundColor(pal.sub)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
            }
        }
    }

    private func sourceChip(_ s: VideoSource) -> some View {
        let selected = currentSource?.id == s.id
        return Button(action: { selectSource(s) }) {
            Text(s.name)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundColor(selected ? .white : pal.sub)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(selected ? pal.accent : pal.card)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(pal.line, lineWidth: selected ? 0 : 0.6))
        }
        .buttonStyle(.plain)
    }

    // MARK: 数据加载

    private func ensureSourceAndLoad() {
        if let s = currentSource {
            if selectedSourceId != s.id {
                selectedSourceId = s.id
                loadFeed(reset: true)
            } else if items.isEmpty && !feedLoading {
                loadFeed(reset: true)
            }
        } else {
            selectedSourceId = ""
            items = []
            feedLoading = false
            feedLoadingMore = false
            feedError = ""
        }
    }

    private func selectSource(_ s: VideoSource) {
        guard selectedSourceId != s.id else { return }
        if store.state.hapticsEnabled { Haptics.tap() }
        selectedSourceId = s.id
        loadFeed(reset: true)
    }

    @MainActor
    private func loadFeed(reset: Bool) {
        guard let source = currentSource else {
            items = []
            feedLoading = false
            feedLoadingMore = false
            feedError = ""
            return
        }
        if reset {
            let req = UUID()
            feedRequestId = req
            feedLoading = true
            feedLoadingMore = false
            feedError = ""
            feedHasMore = true
            feedPage = 1
            heroPage = 0
            items = []
            Task {
                let list = await VideoService.fetchList(source: source, page: 1)
                guard self.feedRequestId == req else { return }
                self.items = list
                self.feedPage = 2
                self.feedHasMore = list.count >= 16
                self.feedLoading = false
                if list.isEmpty {
                    self.feedError = "「\(source.name)」暂时没有返回内容，换一个片源试试"
                }
            }
        } else {
            guard !feedLoading, !feedLoadingMore, feedHasMore else { return }
            let req = feedRequestId
            let page = feedPage
            feedLoadingMore = true
            Task {
                let list = await VideoService.fetchList(source: source, page: page)
                guard self.feedRequestId == req else { return }
                let known = Set(self.items.map { $0.id })
                let fresh = list.filter { !known.contains($0.id) }
                self.items.append(contentsOf: fresh)
                self.feedPage += 1
                self.feedHasMore = list.count >= 16 && !fresh.isEmpty
                self.feedLoadingMore = false
            }
        }
    }

    // MARK: 交互

    private func openDetail(_ b: VideoBrief) {
        guard let src = store.state.videoSources.first(where: { $0.id == b.sourceId }) else {
            store.showToast("该片源已删除")
            return
        }
        pick = VideoPick(source: src, brief: b)
    }

    private func playBrief(_ b: VideoBrief) {
        guard let src = store.state.videoSources.first(where: { $0.id == b.sourceId }) else {
            store.showToast("该片源已删除")
            return
        }
        guard openingId == nil else { return }
        openingId = b.id
        Task {
            let detail = await VideoService.fetchDetail(source: src, vodId: b.vodId)
            openingId = nil
            if let ctx = VideoService.makeContext(
                source: src, vodId: b.vodId, title: b.title, poster: b.poster,
                detail: detail, lineIndex: 0, episodeIndex: 0
            ) {
                playCtx = ctx
            } else {
                store.showToast("无法播放：片源详情获取失败")
            }
        }
    }

    private func openHistory(_ h: VideoHistory) {
        guard openingId == nil else { return }
        openingId = h.id
        Task {
            let ctx = await orbisHistoryContext(h, store: store)
            openingId = nil
            if let ctx = ctx {
                playCtx = ctx
            } else {
                store.showToast("无法恢复播放：片源详情获取失败或片源已删除")
            }
        }
    }
}

// MARK: - 轮播单页

struct VideoHeroSlide: View {
    let brief: VideoBrief
    let opening: Bool
    let onPlay: () -> Void
    let onDetail: () -> Void

    private var hasScore: Bool {
        !brief.score.isEmpty && brief.score != "0.0" && brief.score != "0"
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomLeading) {
                RemoteImage(url: brief.poster)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()

                LinearGradient(
                    colors: [
                        Color.black.opacity(0.18),
                        Color.black.opacity(0.10),
                        Color.black.opacity(0.88)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 6) {
                        Text(brief.sourceName)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.18))
                            .clipShape(Capsule())
                        if !brief.typeName.isEmpty {
                            Text(brief.typeName)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(.white.opacity(0.85))
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.white.opacity(0.12))
                                .clipShape(Capsule())
                        }
                    }

                    Text(brief.title)
                        .font(.system(size: 30, weight: .bold, design: .serif))
                        .foregroundColor(.white)
                        .lineLimit(2)
                        .shadow(color: Color.black.opacity(0.35), radius: 8, y: 2)

                    HStack(spacing: 8) {
                        if hasScore {
                            HStack(spacing: 3) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 10))
                                    .foregroundColor(Color(hex: "ffd166"))
                                Text(brief.score)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(Color(hex: "ffd166"))
                            }
                        }
                        if !brief.year.isEmpty { Text(brief.year) }
                        if !brief.area.isEmpty { Text(brief.area) }
                        if !brief.remark.isEmpty {
                            Text(brief.remark)
                                .lineLimit(1)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                        .stroke(Color.white.opacity(0.55), lineWidth: 0.8)
                                )
                        }
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.86))

                    if !brief.brief.isEmpty {
                        Text(brief.brief)
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.74))
                            .lineLimit(2)
                            .lineSpacing(2)
                    }

                    HStack(spacing: 10) {
                        Button(action: onPlay) {
                            HStack(spacing: 6) {
                                if opening {
                                    ProgressView()
                                        .tint(.black)
                                        .scaleEffect(0.8)
                                } else {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 12))
                                }
                                Text(opening ? "正在打开…" : "立即播放")
                                    .font(.system(size: 14, weight: .semibold))
                            }
                            .foregroundColor(.black)
                            .padding(.horizontal, 20)
                            .frame(height: 42)
                            .background(Color.white)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(opening)

                        Button(action: onDetail) {
                            HStack(spacing: 5) {
                                Image(systemName: "info.circle")
                                    .font(.system(size: 12))
                                Text("详情")
                                    .font(.system(size: 14, weight: .semibold))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 18)
                            .frame(height: 42)
                            .background(Color.white.opacity(0.16))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
                .padding(.trailing, 16)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .frame(height: 420)
    }
}

struct VideoHeroDots: View {
    let count: Int
    let index: Int
    let accent: Color
    let idle: Color

    var body: some View {
        if count > 1 {
            HStack(spacing: 5) {
                ForEach(0..<count, id: \.self) { i in
                    Capsule()
                        .fill(i == index ? accent : idle.opacity(0.35))
                        .frame(width: i == index ? 18 : 6, height: 6)
                        .animation(.easeInOut(duration: 0.2), value: index)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - 继续观看横滑卡片

struct ContinueWatchingCard: View {
    let h: VideoHistory
    let opening: Bool
    let accent: Color

    private var ratio: Double {
        let r = h.duration > 0 ? h.progress / h.duration : 0
        return min(1, max(0, r))
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Poster(url: h.poster, corner: 14)
                .frame(width: 196, height: 110)

            LinearGradient(
                colors: [Color.clear, Color.black.opacity(0.78)],
                startPoint: .center,
                endPoint: .bottom
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 14))
                        .foregroundColor(.white.opacity(0.92))
                    Spacer(minLength: 0)
                    if ratio > 0 {
                        Text("\(Int((ratio * 100).rounded()))%")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white.opacity(0.9))
                    }
                }
                Text(h.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(opening ? "正在载入…" : (h.episodeName.isEmpty ? "第 \(h.episodeIndex + 1) 集" : h.episodeName))
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.78))
                    .lineLimit(1)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.28))
                        Capsule()
                            .fill(accent)
                            .frame(width: geo.size.width * CGFloat(ratio))
                    }
                }
                .frame(height: 3)
            }
            .padding(10)
            .frame(width: 196, height: 110, alignment: .bottomLeading)

            if opening {
                ZStack {
                    Color.black.opacity(0.35)
                    ProgressView().tint(.white)
                }
                .frame(width: 196, height: 110)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .frame(width: 196, height: 110)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - 三列推荐海报

struct VideoPosterTile: View {
    @Environment(\.orbis) private var pal
    let brief: VideoBrief

    private var metaText: String {
        var parts: [String] = []
        if !brief.year.isEmpty { parts.append(brief.year) }
        if !brief.area.isEmpty { parts.append(brief.area) }
        if parts.isEmpty {
            if !brief.typeName.isEmpty { parts.append(brief.typeName) }
            else { parts.append(brief.sourceName) }
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .bottomLeading) {
                Poster(url: brief.poster, corner: 12)
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.45)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                if !brief.remark.isEmpty {
                    Text(brief.remark)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.55))
                        .clipShape(Capsule())
                        .padding(6)
                }
            }
            Text(brief.title)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(pal.ink)
                .lineLimit(1)
            Text(metaText)
                .font(.system(size: 9))
                .foregroundColor(pal.sub)
                .lineLimit(1)
        }
    }
}

// MARK: - 影视搜索页

struct VideoSearchView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var results: [VideoBrief] = []
    @State private var searching = false
    @State private var searched = false
    @State private var pick: VideoPick?
    @FocusState private var focused: Bool

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                OrbisBackdrop(pal: pal).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        searchBar
                        if searching {
                            LoadingRow(text: "正在并行搜索 \(store.state.videoSources.filter { $0.enabled }.count) 个片源…")
                        } else if searched {
                            searchResults
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                SectionHeader(title: "搜索提示", trailing: "苹果 CMS 多片源")
                                Text("输入片名、演员或类型，回车后会在所有启用的片源中并行搜索；点右上角可以切换或管理片源。")
                                    .font(.system(size: 12))
                                    .foregroundColor(pal.sub)
                                    .lineSpacing(3)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .cardStyle(corner: 16)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 30)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("搜索影视")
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                focused = true
            }
        }
    }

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
                    .focused($focused)
                    .onSubmit { runSearch() }
                if !query.isEmpty {
                    Button(action: { query = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(pal.sub.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .liquidGlassCapsule(
                fillOpacity: 0.60,
                depth: 0.6
            )

            Button(action: { runSearch() }) {
                Text("搜索")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 40)
                    .liquidGlassCapsule(
                        tint: pal.accent,
                        fillOpacity: 0.82,
                        depth: 0.7,
                        interactive: true
                    )
            }
            .buttonStyle(.plain)
            .disabled(searching || query.trimmingCharacters(in: .whitespaces).isEmpty)
            .opacity(searching || query.trimmingCharacters(in: .whitespaces).isEmpty ? 0.6 : 1)
        }
    }

    @ViewBuilder
    private var searchResults: some View {
        if results.isEmpty {
            EmptyHint(icon: "film", title: "没有找到相关影视", detail: "换个关键词试试；不同片源收录内容不同，也可以在资源库里启用更多片源")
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
                .buttonStyle(.plain)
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

    private func openDetail(_ b: VideoBrief) {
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

// MARK: - 资源库（对应截图：大标题 + 搜索 + 两列圆角功能卡片）

struct VideoResourceLibraryView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var showSearch = false
    @State private var showSources = false
    @State private var showRecords = false
    @State private var recordsInitial = 0
    @State private var showLocalVideos = false
    @State private var showNetLink = false
    @State private var showSettings = false
    @State private var browseSource: VideoSource?
    @State private var showBrowsePicker = false

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private var enabledSources: [VideoSource] {
        store.state.videoSources.filter { $0.enabled }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                OrbisBackdrop(pal: pal).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        header
                        searchEntry
                        LazyVGrid(columns: columns, spacing: 12) {
                            resourceCard(title: "本地视频", subtitle: "\(store.state.localVideos.count) 个文件", icon: "folder.fill", tint: Color(hex: "4f8f88")) {
                                showLocalVideos = true
                            }
                            resourceCard(title: "网络链接", subtitle: "m3u8 / mp4 直接播放", icon: "link", tint: Color(hex: "3f5f8a")) {
                                showNetLink = true
                            }
                            resourceCard(title: "影视搜索", subtitle: "\(enabledSources.count) 个启用片源", icon: "magnifyingglass", tint: pal.accent) {
                                showSearch = true
                            }
                            resourceCard(title: "片库浏览", subtitle: "分类 · 分页 · 选集", icon: "square.grid.2x2.fill", tint: Color(hex: "7a5c9e")) {
                                openBrowse()
                            }
                            resourceCard(title: "观看记录", subtitle: "\(store.state.videoHistory.count) 条记录", icon: "clock.arrow.circlepath", tint: Color(hex: "a8503c")) {
                                recordsInitial = 1
                                showRecords = true
                            }
                            resourceCard(title: "我的收藏", subtitle: "\(store.state.videoFavorites.count) 部影视", icon: "heart.fill", tint: Color(hex: "c0566a")) {
                                recordsInitial = 2
                                showRecords = true
                            }
                            resourceCard(title: "片源管理", subtitle: "\(store.state.videoSources.count) 个片源", icon: "film.fill", tint: Color(hex: "6b5136")) {
                                showSources = true
                            }
                            resourceCard(title: "播放与外观设置", subtitle: "底栏 · 倍速 · 画面 · 主题", icon: "gearshape.fill", tint: Color(hex: "555a66")) {
                                showSettings = true
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("关于资源库")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(pal.sub)
                            Text("本地视频支持从系统文件与相册导入，离线用 AVPlayer 硬解播放；网络链接支持 HLS（m3u8）与 mp4 直链；影视源采用苹果 CMS VOD 协议，可一键导入 LibreTV 片源清单。")
                                .font(.system(size: 11))
                                .foregroundColor(pal.sub)
                                .lineSpacing(3)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardStyle(corner: 16)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 34)
                }
            }
            .navigationBarHidden(true)
            .sheet(isPresented: $showSearch) {
                VideoSearchView()
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
            .sheet(isPresented: $showSources) {
                VideoSourceView()
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
            .sheet(isPresented: $showRecords) {
                VideoRecordsView(initialSegment: recordsInitial)
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
            .sheet(isPresented: $showLocalVideos) {
                LocalVideosView()
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
            .sheet(isPresented: $showNetLink) {
                NetworkLinkView()
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
            .sheet(item: $browseSource) { s in
                VideoBrowseView(source: s)
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
            .confirmationDialog("选择片源片库", isPresented: $showBrowsePicker, titleVisibility: .visible) {
                ForEach(enabledSources) { s in
                    Button(s.name) { browseSource = s }
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("资源库")
                    .font(.system(size: 32, weight: .bold, design: .serif))
                    .foregroundColor(pal.ink)
                Text("本地与在线 · 全部播放入口")
                    .font(.system(size: 11))
                    .foregroundColor(pal.sub)
            }
            Spacer()
            Button(action: { dismiss() }) {
                Text("完成")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(pal.accent)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .liquidGlassCapsule(
                        fillOpacity: 0.56,
                        depth: 0.6,
                        interactive: true
                    )
            }
            .buttonStyle(.plain)
        }
    }

    private var searchEntry: some View {
        Button(action: { showSearch = true }) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(pal.sub)
                Text("搜索电影 / 剧集 / 综艺")
                    .foregroundColor(pal.sub)
                    .font(.system(size: 14))
                Spacer()
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .liquidGlassCapsule(
                fillOpacity: 0.58,
                depth: 0.7,
                interactive: true
            )
        }
        .buttonStyle(.plain)
    }

    private func resourceCard(title: String, subtitle: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(tint.opacity(0.16))
                        .frame(width: 40, height: 40)
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundColor(tint)
                }
                Spacer(minLength: 0)
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(pal.ink)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundColor(pal.sub)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 118)
            .padding(14)
            .cardStyle(corner: 18)
        }
        .buttonStyle(.plain)
    }

    private func openBrowse() {
        if enabledSources.isEmpty {
            store.showToast("请先启用至少一个影视源")
            showSources = true
        } else if enabledSources.count == 1, let s = enabledSources.first {
            browseSource = s
        } else {
            showBrowsePicker = true
        }
    }
}

// MARK: - 本地视频（文件导入 + 相册导入）

struct LocalMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("orbis-photo-\(UUID().uuidString).\(ext)")
            if FileManager.default.fileExists(atPath: copy.path) {
                try FileManager.default.removeItem(at: copy)
            }
            try FileManager.default.copyItem(at: received.file, to: copy)
            return LocalMovie(url: copy)
        }
    }
}

struct LocalVideosView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var showFilePicker = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var playCtx: PlayContext?
    @State private var importing = false

    private let videoTypes: [UTType] = [.movie, .video, .mpeg4Movie, .quickTimeMovie, .mpeg2Video]

    var body: some View {
        NavigationStack {
            ZStack {
                OrbisBackdrop(pal: pal).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        importBar
                        if importing {
                            LoadingRow(text: "正在导入视频…")
                        }
                        if store.state.localVideos.isEmpty {
                            EmptyHint(icon: "folder", title: "还没有本地视频", detail: "点上方按钮从系统「文件」或「相册」导入视频；导入后会复制到 App 内，离线也能播放")
                                .cardStyle()
                        } else {
                            SectionHeader(title: "本地视频", trailing: "\(store.state.localVideos.count) 个")
                            VStack(spacing: 0) {
                                ForEach(store.state.localVideos) { v in
                                    localRow(v)
                                    if v.id != store.state.localVideos.last?.id {
                                        Divider().background(pal.line)
                                    }
                                }
                            }
                            .padding(.horizontal, 12)
                            .cardStyle(corner: 16)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 30)
                }
            }
            .navigationTitle("本地视频")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundColor(pal.accent)
                }
            }
            .sheet(isPresented: $showFilePicker) {
                DocumentPicker(
                    contentTypes: videoTypes,
                    allowsMultipleSelection: true,
                    onPick: { urls in
                        showFilePicker = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            importURLs(urls)
                        }
                    },
                    onCancel: { showFilePicker = false }
                )
            }
            .onChange(of: pickerItems) { items in
                importFromPhotos(items)
            }
            .fullScreenCover(item: $playCtx) { ctx in
                VideoPlayerView(ctx: ctx)
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
        }
    }

    private var importBar: some View {
        HStack(spacing: 10) {
            Button(action: { showFilePicker = true }) {
                HStack(spacing: 6) {
                    Image(systemName: "folder.badge.plus")
                    Text("从文件导入")
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(pal.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .cardStyle(corner: 12)
            }
            .buttonStyle(.plain)

            PhotosPicker(selection: $pickerItems, maxSelectionCount: 5, matching: .videos) {
                HStack(spacing: 6) {
                    Image(systemName: "photo.on.rectangle")
                    Text("从相册导入")
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(pal.accent)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private func localRow(_ v: LocalVideo) -> some View {
        Button(action: { playLocal(v) }) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(pal.accentSoft)
                        .frame(width: 56, height: 42)
                    Image(systemName: v.origin == "photos" ? "photo.on.rectangle" : "film")
                        .font(.system(size: 16))
                        .foregroundColor(pal.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(v.title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(pal.ink)
                        .lineLimit(1)
                    Text("\(v.origin == "photos" ? "相册导入" : "文件导入") · \(Fmt.fileSize(v.sizeBytes)) · \(Fmt.relativeDate(v.addedAt))")
                        .font(.system(size: 10))
                        .foregroundColor(pal.sub)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 24))
                    .foregroundColor(pal.accent)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive, action: {
                store.removeLocalVideo(v)
                store.showToast("已删除本地视频")
            }) {
                Label("删除视频", systemImage: "trash")
            }
        }
    }

    private func playLocal(_ v: LocalVideo) {
        let url = store.localVideoURL(v)
        guard FileManager.default.fileExists(atPath: url.path) else {
            store.showToast("视频文件已不存在")
            return
        }
        let ep = VideoEpisode(id: 0, title: "本地播放", url: url.absoluteString)
        playCtx = PlayContext(
            sourceId: "local",
            sourceName: "本地视频",
            vodId: v.id,
            title: v.title,
            poster: "",
            lines: [VideoLine(id: 0, name: "本地视频", episodes: [ep])],
            lineIndex: 0,
            episodeIndex: 0
        )
    }

    private func importURLs(_ urls: [URL]) {
        importing = true
        var ok = 0
        for u in urls {
            if store.importLocalVideo(from: u, origin: "files") != nil {
                ok += 1
            }
        }
        importing = false
        if ok > 0 {
            if store.state.hapticsEnabled { Haptics.success() }
            store.showToast("已导入 \(ok) 个本地视频")
        } else if !urls.isEmpty {
            store.showToast("导入失败：无法读取所选视频")
        }
    }

    private func importFromPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        pickerItems = []
        importing = true
        store.showToast("正在从相册导入…")
        Task { @MainActor in
            var ok = 0
            for item in items {
                if let movie = try? await item.loadTransferable(type: LocalMovie.self) {
                    if store.importLocalVideo(from: movie.url, origin: "photos") != nil {
                        ok += 1
                    }
                    try? FileManager.default.removeItem(at: movie.url)
                }
            }
            importing = false
            if ok > 0 {
                if store.state.hapticsEnabled { Haptics.success() }
                store.showToast("已从相册导入 \(ok) 个视频")
            } else {
                store.showToast("相册导入失败：请选择本地相册中的视频")
            }
        }
    }
}

// MARK: - 网络链接播放

struct NetworkLinkView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var urlText = ""
    @State private var titleText = ""
    @State private var playCtx: PlayContext?

    var body: some View {
        NavigationStack {
            ZStack {
                OrbisBackdrop(pal: pal).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionHeader(title: "网络链接播放", trailing: "m3u8 / mp4 / HLS")
                            Text("粘贴视频直链即可用内置 AVPlayer 播放（支持 HLS m3u8、mp4 等）；播放记录会自动保存到「继续观看」。")
                                .font(.system(size: 11))
                                .foregroundColor(pal.sub)
                                .lineSpacing(3)
                            TextField("https://example.com/stream.m3u8", text: $urlText)
                                .font(.system(size: 13))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .padding(.horizontal, 12)
                                .frame(height: 42)
                                .background(pal.card)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(pal.line, lineWidth: 0.8)
                                )
                            TextField("标题（可选，留空自动取名）", text: $titleText)
                                .font(.system(size: 13))
                                .padding(.horizontal, 12)
                                .frame(height: 42)
                                .background(pal.card)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(pal.line, lineWidth: 0.8)
                                )
                            Button(action: startPlay) {
                                HStack(spacing: 6) {
                                    Image(systemName: "play.fill")
                                    Text("开始播放")
                                }
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(pal.accent)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .opacity(urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.55 : 1)
                        }
                        .padding(14)
                        .cardStyle(corner: 16)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 30)
                }
            }
            .navigationTitle("网络链接")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundColor(pal.accent)
                }
            }
            .fullScreenCover(item: $playCtx) { ctx in
                VideoPlayerView(ctx: ctx)
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
        }
    }

    private func startPlay() {
        let raw = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            store.showToast("请输入有效的 http / https 链接")
            return
        }
        let title = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle: String
        if !title.isEmpty {
            finalTitle = title
        } else if !url.lastPathComponent.isEmpty {
            finalTitle = url.lastPathComponent
        } else {
            finalTitle = url.host ?? "网络视频"
        }
        let ep = VideoEpisode(id: 0, title: "网络播放", url: raw)
        playCtx = PlayContext(
            sourceId: "netlink",
            sourceName: "网络链接",
            vodId: UUID().uuidString,
            title: finalTitle,
            poster: "",
            lines: [VideoLine(id: 0, name: "网络链接", episodes: [ep])],
            lineIndex: 0,
            episodeIndex: 0
        )
    }
}

// MARK: - 记录页（对应截图：通用 / 观看 / 收藏 分段胶囊 + 汇总卡片）

struct VideoRecordsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var segment: Int
    @State private var playCtx: PlayContext?
    @State private var pick: VideoPick?
    @State private var openingId: String?
    @State private var showClearConfirm = false
    @State private var showLocalVideos = false
    @State private var showSources = false

    private let segmentTitles = ["通用", "观看", "收藏"]
    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    init(initialSegment: Int = 0) {
        _segment = State(initialValue: min(max(initialSegment, 0), 2))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                OrbisBackdrop(pal: pal).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        header
                        segmentBar
                        if segment == 0 {
                            generalTab
                        } else if segment == 1 {
                            historyTab
                        } else {
                            favoritesTab
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 34)
                }
            }
            .navigationBarHidden(true)
            .sheet(item: $pick) { p in
                VideoDetailView(source: p.source, brief: p.brief)
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
            .sheet(isPresented: $showLocalVideos) {
                LocalVideosView()
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
            .sheet(isPresented: $showSources) {
                VideoSourceView()
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
            .fullScreenCover(item: $playCtx) { ctx in
                VideoPlayerView(ctx: ctx)
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
            .confirmationDialog("清空全部观看记录", isPresented: $showClearConfirm, titleVisibility: .visible) {
                Button("清空记录", role: .destructive) {
                    store.state.videoHistory.removeAll()
                    store.showToast("已清空观看记录")
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("会删除全部继续观看与历史记录，不影响收藏和片源。")
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("记录")
                    .font(.system(size: 32, weight: .bold, design: .serif))
                    .foregroundColor(pal.ink)
                Text("继续观看 · 观影历史 · 我的收藏")
                    .font(.system(size: 11))
                    .foregroundColor(pal.sub)
            }
            Spacer()
            Button(action: { dismiss() }) {
                Text("完成")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(pal.accent)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .liquidGlassCapsule(
                        fillOpacity: 0.56,
                        depth: 0.6,
                        interactive: true
                    )
            }
            .buttonStyle(.plain)
        }
    }

    private var segmentBar: some View {
        HStack(spacing: 4) {
            ForEach(segmentTitles.indices, id: \.self) { i in
                let selected = segment == i
                Button(action: {
                    if store.state.hapticsEnabled { Haptics.tap() }
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                        segment = i
                    }
                }) {
                    Text(segmentTitles[i])
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .foregroundColor(selected ? pal.accent : pal.sub)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background {
                            if selected {
                                Capsule(style: .continuous)
                                    .fill(pal.accent.opacity(pal.isDark ? 0.24 : 0.13))
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(Color.white.opacity(pal.isDark ? 0.16 : 0.32), lineWidth: 0.5)
                                    )
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .liquidGlassCapsule(fillOpacity: 0.52, depth: 0.7)
    }

    // MARK: 通用

    @ViewBuilder
    private var generalTab: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            summaryCard(title: "继续观看", subtitle: "\(store.state.videoHistory.count) 条记录", icon: "play.rectangle.fill", tint: pal.accent) {
                withAnimation { segment = 1 }
            }
            summaryCard(title: "视频收藏", subtitle: "\(store.state.videoFavorites.count) 部影视", icon: "heart.fill", tint: Color(hex: "c0566a")) {
                withAnimation { segment = 2 }
            }
            summaryCard(title: "本地视频", subtitle: "\(store.state.localVideos.count) 个文件", icon: "folder.fill", tint: Color(hex: "4f8f88")) {
                showLocalVideos = true
            }
            summaryCard(title: "片源管理", subtitle: "\(store.state.videoSources.count) 个片源", icon: "film.fill", tint: Color(hex: "7a5c9e")) {
                showSources = true
            }
        }
        if store.state.videoHistory.isEmpty {
            EmptyHint(icon: "clock.arrow.circlepath", title: "还没有观看记录", detail: "去影库挑一部片，或从资源库导入本地 / 相册视频，播放后会自动记住进度")
                .cardStyle()
        } else {
            SectionHeader(title: "最近观看", trailing: "共 \(store.state.videoHistory.count) 条")
            VStack(spacing: 0) {
                ForEach(Array(store.state.videoHistory.prefix(4))) { h in
                    historyRow(h)
                    if h.id != store.state.videoHistory.prefix(4).last?.id {
                        Divider().background(pal.line)
                    }
                }
            }
            .padding(.horizontal, 12)
            .cardStyle(corner: 16)
        }
    }

    private func summaryCard(title: String, subtitle: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(tint.opacity(0.16))
                        .frame(width: 40, height: 40)
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundColor(tint)
                }
                Spacer(minLength: 0)
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(pal.ink)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundColor(pal.sub)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 108)
            .padding(14)
            .cardStyle(corner: 18)
        }
        .buttonStyle(.plain)
    }

    // MARK: 观看

    @ViewBuilder
    private var historyTab: some View {
        if store.state.videoHistory.isEmpty {
            EmptyHint(icon: "clock.arrow.circlepath", title: "还没有观看记录", detail: "播放任意影视、本地视频或网络链接后，都会自动出现在这里")
                .cardStyle()
        } else {
            HStack {
                Text("全部记录")
                    .font(.system(.headline, design: .serif))
                    .foregroundColor(pal.ink)
                Text("\(store.state.videoHistory.count) 条")
                    .font(.system(size: 11))
                    .foregroundColor(pal.sub)
                Spacer()
                Button("清空") { showClearConfirm = true }
                    .font(.system(size: 12))
                    .foregroundColor(.red)
                    .buttonStyle(.plain)
            }
            VStack(spacing: 0) {
                ForEach(store.state.videoHistory) { h in
                    historyRow(h)
                    if h.id != store.state.videoHistory.last?.id {
                        Divider().background(pal.line)
                    }
                }
            }
            .padding(.horizontal, 12)
            .cardStyle(corner: 16)
        }
    }

    private func historyRow(_ h: VideoHistory) -> some View {
        Button(action: { resume(h) }) {
            HStack(spacing: 12) {
                ZStack {
                    Poster(url: h.poster, corner: 10)
                        .frame(width: 62, height: 88)
                    if openingId == h.id {
                        ZStack {
                            Color.black.opacity(0.4)
                            ProgressView().tint(.white)
                        }
                        .frame(width: 62, height: 88)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(h.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(pal.ink)
                        .lineLimit(1)
                    Text("\(h.episodeName.isEmpty ? "第 \(h.episodeIndex + 1) 集" : h.episodeName) · \(h.sourceName)")
                        .font(.system(size: 11))
                        .foregroundColor(pal.sub)
                        .lineLimit(1)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(pal.line)
                            Capsule()
                                .fill(pal.accent)
                                .frame(width: geo.size.width * CGFloat(progressRatio(h)))
                        }
                    }
                    .frame(height: 4)
                    HStack {
                        Text(progressText(h))
                            .font(.system(size: 10))
                            .foregroundColor(pal.sub)
                        Spacer()
                        Text(Fmt.relativeDate(h.updatedAt))
                            .font(.system(size: 10))
                            .foregroundColor(pal.sub)
                    }
                }
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 22))
                    .foregroundColor(pal.accent.opacity(0.85))
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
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

    private func progressRatio(_ h: VideoHistory) -> Double {
        let r = h.duration > 0 ? h.progress / h.duration : 0
        return min(1, max(0, r))
    }

    private func progressText(_ h: VideoHistory) -> String {
        if h.duration > 0 {
            let pct = Int((progressRatio(h) * 100).rounded())
            return "已看 \(pct)% · \(Fmt.duration(h.progress)) / \(Fmt.duration(h.duration))"
        }
        if h.progress > 0 { return "看到 \(Fmt.duration(h.progress))" }
        return "刚打开"
    }

    // MARK: 收藏

    @ViewBuilder
    private var favoritesTab: some View {
        if store.state.videoFavorites.isEmpty {
            EmptyHint(icon: "heart", title: "还没有收藏影视", detail: "在影视详情页或播放页点右上角 ♥ 即可收藏，之后可在这里快速找到")
                .cardStyle()
        } else {
            HStack {
                Text("我的收藏")
                    .font(.system(.headline, design: .serif))
                    .foregroundColor(pal.ink)
                Text("\(store.state.videoFavorites.count) 部")
                    .font(.system(size: 11))
                    .foregroundColor(pal.sub)
                Spacer()
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                ForEach(store.state.videoFavorites) { f in
                    Button(action: { openFavorite(f) }) {
                        VideoCard(brief: f.videoBrief)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive, action: {
                            store.removeVideoFavorite(sourceId: f.sourceId, vodId: f.vodId)
                            store.showToast("已取消收藏")
                        }) {
                            Label("取消收藏", systemImage: "heart.slash")
                        }
                    }
                }
            }
        }
    }

    // MARK: 逻辑

    private func resume(_ h: VideoHistory) {
        guard openingId == nil else { return }
        openingId = h.id
        Task {
            let ctx = await orbisHistoryContext(h, store: store)
            openingId = nil
            if let ctx = ctx {
                playCtx = ctx
            } else {
                store.showToast("无法恢复播放：片源已删除或详情获取失败")
            }
        }
    }

    private func openFavorite(_ f: VideoFavorite) {
        guard let src = store.state.videoSources.first(where: { $0.id == f.sourceId }) else {
            store.showToast("该收藏对应的片源已删除")
            return
        }
        pick = VideoPick(source: src, brief: f.videoBrief)
    }
}

extension VideoFavorite {
    var videoBrief: VideoBrief {
        VideoBrief(
            sourceId: sourceId,
            sourceName: sourceName,
            vodId: vodId,
            title: title,
            poster: poster,
            remark: remark,
            year: year,
            area: area,
            typeName: typeName,
            actor: actor,
            director: director,
            brief: brief,
            score: score,
            categoryId: categoryId
        )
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