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

// MARK: - 影库首页（沉浸式：TMDB 默认源 · 全屏 Hero · 磨砂玻璃 · 左上角数据源切换）

struct VideoLibraryView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal

    @State private var showSearch = false
    @State private var showSources = false
    @State private var showRecords = false
    @State private var showLibrary = false
    @State private var recordsSegment = 0
    @State private var pick: VideoPick?
    @State private var tmdbPick: VideoBrief?
    @State private var browseSource: VideoSource?
    @State private var playCtx: PlayContext?
    @State private var openingId: String?

    @State private var selectedSourceId = TMDBService.sourceId
    @State private var items: [VideoBrief] = []
    @State private var feedPage = 1
    @State private var feedLoading = false
    @State private var feedLoadingMore = false
    @State private var feedHasMore = true
    @State private var feedError = ""
    @State private var feedRequestId = UUID()
    @State private var heroPage = 0
    @State private var tmdbSections: [TMDBService.SectionData] = []
    @State private var sectionPick: TMDBService.SectionData?
    @State private var started = false
    @State private var showSourceMenu = false

    private let heroTimer = Timer.publish(every: 6, on: .main, in: .common).autoconnect()

    private let recommendColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    private var enabledSources: [VideoSource] {
        store.state.videoSources.filter { $0.enabled }
    }

    private var isTMDB: Bool { selectedSourceId == TMDBService.sourceId }

    private var currentSource: VideoSource? {
        guard !isTMDB else { return nil }
        return enabledSources.first(where: { $0.id == selectedSourceId }) ?? enabledSources.first
    }

    private var currentSourceName: String {
        if isTMDB { return TMDBService.sourceName }
        return currentSource?.name ?? "选择数据源"
    }

    private var currentSourceIcon: String {
        isTMDB ? "sparkles.tv.fill" : "play.tv.fill"
    }

    private var pickerSources: [VideoSource] {
        [TMDBService.source] + enabledSources
    }

    private var heroItems: [VideoBrief] {
        Array(items.filter { !($0.backdrop.isEmpty ? $0.poster : $0.backdrop).isEmpty }.prefix(6))
    }

    private var recommendItems: [VideoBrief] {
        let heroIds = Set(heroItems.map { $0.id })
        return items.filter { !heroIds.contains($0.id) }
    }

    private var currentHero: VideoBrief? {
        guard heroPage >= 0, heroPage < heroItems.count else { return heroItems.first }
        return heroItems[heroPage]
    }

    private var heroBackdropURL: String {
        guard let b = currentHero else { return "" }
        return b.backdrop.isEmpty ? b.poster : b.backdrop
    }

    var body: some View {
        ZStack(alignment: .top) {
            GeometryReader { geo in
                let heroH = max(430, geo.size.height * 0.67)
                ZStack(alignment: .top) {
                    heroBackdropLayer(width: geo.size.width, height: geo.size.height + 140)

                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 0) {
                            heroSection(height: heroH)
                            belowHeroContent
                        }
                    }
                    .ignoresSafeArea(edges: .top)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }

            // 顶栏与菜单放在内容 GeometryReader 之外的最上层，避免触摸被轮播 TabView 抢走
            topControls
                .frame(maxWidth: .infinity, alignment: .top)
                .zIndex(20)

            if showSourceMenu {
                sourceMenuOverlay
                    .zIndex(30)
                    .transition(.opacity)
            }
        }
        .sheet(isPresented: $showSearch) {
            VideoSearchView()
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
        .sheet(isPresented: $showRecords) {
            VideoRecordsView(initialSegment: recordsSegment)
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
        .fullScreenCover(item: $pick) { p in
            VideoDetailView(source: p.source, brief: p.brief)
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
        .fullScreenCover(item: $sectionPick) { sec in
            TMDBSectionListView(section: sec)
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
        .fullScreenCover(item: $tmdbPick) { b in
            TMDBPlayView(brief: b)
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
                loadFeed(reset: true)
            }
        }
        .onChange(of: store.state.videoSources) { _ in
            if !isTMDB && !enabledSources.contains(where: { $0.id == selectedSourceId }) {
                selectedSourceId = TMDBService.sourceId
                loadFeed(reset: true)
            }
        }
        .onChange(of: heroItems.count) { _ in
            if heroPage >= heroItems.count { heroPage = 0 }
        }
        .onReceive(heroTimer) { _ in
            guard heroItems.count > 1, !feedLoading, !showSourceMenu else { return }
            withAnimation(.easeInOut(duration: 0.55)) {
                heroPage = (heroPage + 1) % heroItems.count
            }
        }
    }

    // MARK: 随当前海报变化的磨砂玻璃背景（整页无缝过渡）

    private func heroBackdropLayer(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            Color(hex: "080a10")
            if !heroBackdropURL.isEmpty {
                RemoteImage(url: heroBackdropURL)
                    .frame(width: width, height: height)
                    .clipped()
                    .scaleEffect(1.34)
                    .blur(radius: 46)
                    .saturation(1.15)
                    .opacity(0.96)
                    .animation(.easeInOut(duration: 0.55), value: heroBackdropURL)
            }
            // 与 Hero 使用同一张主视觉的模糊延展：中段保持海报原色与柔光，越往下越沉，
            // 让下方「继续观看」像 WeBox 一样从同一画面里自然浮现，而不是硬切到纯黑。
            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0.26), location: 0.0),
                    .init(color: Color(hex: "0a0c12").opacity(0.08), location: 0.30),
                    .init(color: Color(hex: "0a0c12").opacity(0.34), location: 0.58),
                    .init(color: Color(hex: "090b11").opacity(0.70), location: 0.82),
                    .init(color: Color(hex: "080a10").opacity(0.94), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }

    // MARK: 顶部悬浮控件（左上角数据源切换 + 右上角资源库 / 收藏）

    private var topControls: some View {
        HStack(spacing: 10) {
            Button(action: {
                if store.state.hapticsEnabled { Haptics.tap() }
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                    showSourceMenu.toggle()
                }
            }) {
                HStack(spacing: 6) {
                    Image(systemName: currentSourceIcon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(hex: "ffb45e"))
                    Text(currentSourceName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.white.opacity(0.62))
                        .rotationEffect(.degrees(showSourceMenu ? 180 : 0))
                }
                .padding(.horizontal, 13)
                .frame(height: 38)
                .contentShape(Capsule(style: .continuous))
                .liquidGlassCapsule(
                    tint: Color.white.opacity(0.08),
                    fillOpacity: 0.36,
                    depth: 0.7,
                    interactive: true
                )
                .frame(height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换数据源，当前 \(currentSourceName)")

            Spacer(minLength: 6)

            Button(action: {
                if store.state.hapticsEnabled { Haptics.tap() }
                showLibrary = true
            }) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
                    .liquidGlassCircle(
                        tint: Color.white.opacity(0.06),
                        fillOpacity: 0.34,
                        depth: 0.7,
                        interactive: true
                    )
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("资源库")

            Button(action: {
                if store.state.hapticsEnabled { Haptics.tap() }
                recordsSegment = 2
                showRecords = true
            }) {
                Image(systemName: "heart")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
                    .liquidGlassCircle(
                        tint: Color.white.opacity(0.06),
                        fillOpacity: 0.34,
                        depth: 0.7,
                        interactive: true
                    )
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("我的收藏")
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .frame(maxWidth: .infinity)
    }

    // MARK: 左上角数据源菜单（参考 WeBox：刷新首页 / 媒体管理 / 切换线路 / 片源列表 / 片源管理）

    private var sourceMenuOverlay: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.22)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.18)) { showSourceMenu = false }
                }

            VStack(alignment: .leading, spacing: 0) {
                menuRow(icon: "arrow.clockwise", title: "刷新首页") {
                    withAnimation(.easeOut(duration: 0.18)) { showSourceMenu = false }
                    loadFeed(reset: true)
                }
                menuRow(icon: "square.grid.2x2", title: "资源库") {
                    withAnimation(.easeOut(duration: 0.18)) { showSourceMenu = false }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { showLibrary = true }
                }
                menuRow(icon: "clock.arrow.circlepath", title: "观看记录") {
                    withAnimation(.easeOut(duration: 0.18)) { showSourceMenu = false }
                    recordsSegment = 0
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { showRecords = true }
                }

                Divider().overlay(Color.white.opacity(0.10)).padding(.vertical, 6).padding(.horizontal, 14)

                Text("切换数据源")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white.opacity(0.45))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 2) {
                        ForEach(pickerSources) { s in
                            let selected = selectedSourceId == s.id
                            Button(action: { selectSource(s) }) {
                                HStack(spacing: 10) {
                                    Image(systemName: s.id == TMDBService.sourceId ? "sparkles.tv.fill" : "play.tv.fill")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundColor(s.id == TMDBService.sourceId ? Color(hex: "ffb45e") : .white.opacity(0.82))
                                        .frame(width: 20)
                                    Text(s.name)
                                        .font(.system(size: 14, weight: selected ? .semibold : .regular))
                                        .foregroundColor(.white)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundColor(OrbisTheme.glassBlue)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .frame(height: 42)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 294)

                Divider().overlay(Color.white.opacity(0.10)).padding(.vertical, 6).padding(.horizontal, 14)

                menuRow(icon: "gearshape", title: "片源管理") {
                    withAnimation(.easeOut(duration: 0.18)) { showSourceMenu = false }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { showSources = true }
                }
            }
            .frame(width: 236)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(Color(hex: "141821").opacity(0.60))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.7)
                    )
                    .shadow(color: Color.black.opacity(0.34), radius: 22, y: 10)
            }
            .padding(.horizontal, 16)
            .padding(.top, 50)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func menuRow(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white.opacity(0.82))
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 14))
                    .foregroundColor(.white)
                Spacer()
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: 全屏 Hero 轮播

    @ViewBuilder
    private func heroSection(height: CGFloat) -> some View {
        if heroItems.isEmpty {
            ZStack {
                LinearGradient(
                    colors: [Color(hex: "0b1428"), Color(hex: "080a10")],
                    startPoint: .top,
                    endPoint: .bottom
                )
                VStack(spacing: 12) {
                    if feedLoading {
                        ProgressView().tint(.white)
                        Text(isTMDB ? "正在加载 TMDB 本周趋势…" : "正在加载影片推荐…")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.72))
                    } else {
                        Image(systemName: "film.stack")
                            .font(.system(size: 30, weight: .light))
                            .foregroundColor(.white.opacity(0.62))
                        Text("暂时没有加载到内容")
                            .font(.system(size: 17, weight: .semibold, design: .rounded))
                            .foregroundColor(.white)
                        Text(feedError.isEmpty ? "换一个数据源或稍后重试" : feedError)
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.62))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 40)
                        HStack(spacing: 10) {
                            Button(action: { loadFeed(reset: true) }) {
                                Text("重新加载")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 20)
                                    .frame(height: 40)
                                    .liquidGlassCapsule(tint: OrbisTheme.glassBlue.opacity(0.8), fillOpacity: 0.85, depth: 0.7, interactive: true)
                            }
                            .buttonStyle(.plain)
                            Button(action: { withAnimation { showSourceMenu = true } }) {
                                Text("切换数据源")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 20)
                                    .frame(height: 40)
                                    .liquidGlassCapsule(tint: Color.white.opacity(0.08), fillOpacity: 0.4, depth: 0.7, interactive: true)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(.bottom, 30)
            }
            .frame(height: height)
            .ignoresSafeArea(edges: .top)
        } else {
            ZStack(alignment: .bottom) {
                TabView(selection: $heroPage) {
                    ForEach(Array(heroItems.enumerated()), id: \.offset) { idx, b in
                        VideoHeroSlide(
                            brief: b,
                            height: height,
                            opening: openingId == b.id,
                            onTap: { openBrief(b) }
                        )
                        .tag(idx)
                    }
                }
                .tabViewStyle(PageTabViewStyle(indexDisplayMode: .never))
                .frame(height: height)

                VideoHeroDots(count: heroItems.count, index: heroPage, accent: .white, idle: .white)
                    .padding(.bottom, 10)
                    .allowsHitTesting(false)
            }
            .frame(height: height)
        }
    }

    // MARK: Hero 下方内容（继续观看 + 热门推荐）

    private var belowHeroContent: some View {
        VStack(alignment: .leading, spacing: 24) {
            if store.state.videoHistory.isEmpty {
                continueWatchingEmpty
            } else {
                continueWatchingSection
            }
            if isTMDB && !tmdbSections.isEmpty {
                tmdbCategoryChips
                ForEach(tmdbSections) { sec in
                    tmdbSectionRow(sec)
                }
            } else {
                recommendSection
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 132)
    }

    private var continueWatchingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Text("继续观看")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                Spacer()
                Button(action: {
                    recordsSegment = 0
                    showRecords = true
                }) {
                    HStack(spacing: 3) {
                        Text("\(store.state.videoHistory.count)")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white.opacity(0.66))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("全部观看记录")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(Array(store.state.videoHistory.prefix(15))) { h in
                        Button(action: { openHistory(h) }) {
                            VStack(alignment: .leading, spacing: 6) {
                                ContinueWatchingCard(h: h, opening: openingId == h.id, accent: .white)
                                Text(h.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                    .frame(width: 208, alignment: .leading)
                                Text(h.episodeName.isEmpty ? "第 \(h.episodeIndex + 1) 集" : h.episodeName)
                                    .font(.system(size: 11))
                                    .foregroundColor(.white.opacity(0.52))
                                    .lineLimit(1)
                                    .frame(width: 208, alignment: .leading)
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
                .padding(.trailing, 8)
            }
        }
    }

    private var continueWatchingEmpty: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("继续观看")
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundColor(.white)
            HStack(spacing: 12) {
                Image(systemName: "play.circle")
                    .font(.system(size: 24, weight: .light))
                    .foregroundColor(.white.opacity(0.58))
                VStack(alignment: .leading, spacing: 2) {
                    Text("还没有观看记录")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white.opacity(0.9))
                    Text("播放任意影片后，这里会出现进度与一键续播")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.52))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.white.opacity(0.05))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.7)
                    )
            }
        }
    }

    // MARK: TMDB 分类胶囊与分区横滚

    private var tmdbCategoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(tmdbSections.filter { $0.id != "trending" }) { sec in
                    Button(action: { sectionPick = sec }) {
                        Text(sec.title)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 18)
                            .frame(height: 42)
                            .liquidGlassCapsule(tint: Color.white.opacity(0.08), fillOpacity: 0.36, depth: 0.7, interactive: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func tmdbSectionRow(_ sec: TMDBService.SectionData) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(sec.title)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                Spacer()
                Button(action: { sectionPick = sec }) {
                    HStack(spacing: 3) {
                        Text("更多")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white.opacity(0.66))
                }
                .buttonStyle(.plain)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(sec.items) { b in
                        Button(action: { openBrief(b) }) {
                            tmdbPosterCard(b)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    /// 分区海报卡：海报 + 评分徽章 + 片名 + 年份·类型
    private func tmdbPosterCard(_ b: VideoBrief) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .bottomTrailing) {
                Poster(url: b.poster, corner: 12)
                    .frame(width: 112, height: 168)
                if !b.score.isEmpty && b.score != "0.0" {
                    HStack(spacing: 3) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 8, weight: .bold))
                        Text(b.score)
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundColor(Color(hex: "ffd166"))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.62))
                    .clipShape(Capsule())
                    .padding(6)
                }
            }
            Text(b.title)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.white)
                .lineLimit(1)
            Text([b.year, b.typeName].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.52))
                .lineLimit(1)
        }
        .frame(width: 112, alignment: .leading)
    }

    private var recommendSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(isTMDB ? "TMDB 本周趋势" : "热门推荐")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                Spacer()
                if feedLoadingMore {
                    ProgressView().tint(.white).scaleEffect(0.7)
                } else {
                    Text(isTMDB ? (store.state.tmdbKey.isEmpty ? "内置精选" : "实时") : currentSourceName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white.opacity(0.48))
                        .lineLimit(1)
                }
            }

            if recommendItems.isEmpty {
                if feedLoading {
                    HStack(spacing: 8) {
                        ProgressView().tint(.white).scaleEffect(0.7)
                        Text("正在加载推荐…").font(.system(size: 12)).foregroundColor(.white.opacity(0.55))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 26)
                } else if feedHasMore {
                    HStack(spacing: 8) {
                        ProgressView().tint(.white).scaleEffect(0.7)
                        Text("正在加载更多…").font(.system(size: 12)).foregroundColor(.white.opacity(0.55))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 26)
                    .onAppear { loadFeed(reset: false) }
                } else {
                    Text("该数据源暂时没有更多推荐")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.45))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                }
            } else {
                LazyVGrid(columns: recommendColumns, alignment: .leading, spacing: 14) {
                    ForEach(recommendItems) { b in
                        Button(action: { openBrief(b) }) {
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
                    HStack(spacing: 8) {
                        ProgressView().tint(.white).scaleEffect(0.7)
                        Text("加载更多…").font(.system(size: 12)).foregroundColor(.white.opacity(0.5))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                } else if !feedHasMore {
                    Text("没有更多了")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.36))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
            }
        }
    }

    // MARK: 数据加载

    private func selectSource(_ s: VideoSource) {
        if store.state.hapticsEnabled { Haptics.tap() }
        withAnimation(.easeOut(duration: 0.18)) { showSourceMenu = false }
        guard selectedSourceId != s.id else { return }
        selectedSourceId = s.id
        loadFeed(reset: true)
    }

    @MainActor
    private func loadFeed(reset: Bool) {
        if reset {
            if !isTMDB && currentSource == nil {
                selectedSourceId = TMDBService.sourceId
                loadFeed(reset: true)
                return
            }
            let req = UUID()
            feedRequestId = req
            feedLoading = true
            feedLoadingMore = false
            feedError = ""
            feedHasMore = true
            feedPage = 1
            heroPage = 0
            items = []
            tmdbSections = []

            let tmdb = isTMDB
            let key = store.state.tmdbKey
            let source = currentSource
            Task {
                // TMDB 时趋势与分区并行拉取，分区不拖慢 Hero 出现
                async let sectionsTask: [TMDBService.SectionData] = tmdb
                    ? TMDBService.fetchSections(key: key) : []
                let list: [VideoBrief]
                if tmdb {
                    list = await TMDBService.fetchTrending(page: 1, key: key)
                } else if let source = source {
                    list = await VideoService.fetchList(source: source, page: 1)
                } else {
                    list = []
                }
                guard self.feedRequestId == req else { return }
                self.items = list
                if tmdb {
                    self.tmdbSections = await sectionsTask
                    guard self.feedRequestId == req else { return }
                }
                self.feedPage = 2
                self.feedHasMore = list.count >= 16
                self.feedLoading = false
                if list.isEmpty {
                    self.feedError = tmdb
                        ? "TMDB 暂时没有返回内容，请检查网络后重试"
                        : "「\(source?.name ?? "片源")」暂时没有返回内容，换一个数据源试试"
                }
            }
        } else {
            guard !feedLoading, !feedLoadingMore, feedHasMore else { return }
            let req = feedRequestId
            let page = feedPage
            let tmdb = isTMDB
            let key = store.state.tmdbKey
            let source = currentSource
            feedLoadingMore = true
            Task {
                let list: [VideoBrief]
                if tmdb {
                    list = await TMDBService.fetchTrending(page: page, key: key)
                } else if let source = source {
                    list = await VideoService.fetchList(source: source, page: page)
                } else {
                    list = []
                }
                guard self.feedRequestId == req else { return }
                let known = Set(self.items.map { $0.id })
                let fresh = list.filter { !known.contains($0.id) }
                self.items.append(contentsOf: fresh)
                self.feedPage += 1
                if tmdb {
                    self.feedHasMore = !fresh.isEmpty && page < 3
                } else {
                    self.feedHasMore = list.count >= 16 && !fresh.isEmpty
                }
                self.feedLoadingMore = false
            }
        }
    }

    // MARK: 交互

    /// 统一入口：TMDB 条目立即打开「播放资源页」，页内并行聚合已启用片源，零等待；
    /// CMS 条目直接进详情页。
    private func openBrief(_ b: VideoBrief) {
        if b.sourceId == TMDBService.sourceId {
            if store.state.hapticsEnabled { Haptics.tap() }
            tmdbPick = b
            return
        }
        guard let src = store.state.videoSources.first(where: { $0.id == b.sourceId }) else {
            store.showToast("该片源已删除")
            return
        }
        if store.state.hapticsEnabled { Haptics.tap() }
        pick = VideoPick(source: src, brief: b)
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

// MARK: - TMDB 分区列表页（分类胶囊 / 更多 入口，整页呈现）

struct TMDBSectionListView: View {
    let section: TMDBService.SectionData
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss
    @State private var tmdbPick: VideoBrief?

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                Color(hex: "080a10").ignoresSafeArea()
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                        ForEach(section.items) { b in
                            Button(action: { tmdbPick = b }) {
                                VideoPosterTile(brief: b)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 30)
                }
            }
            .navigationTitle(section.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundColor(pal.accent)
                }
            }
        }
        .preferredColorScheme(.dark)
        .fullScreenCover(item: $tmdbPick) { b in
            TMDBPlayView(brief: b)
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
    }
}

// MARK: - 全屏沉浸式 Hero 单页（参考 WeBox：整屏海报 + 底部渐变融入磨砂背景 + 大标题/简介/圆点）

struct VideoHeroSlide: View {
    let brief: VideoBrief
    let height: CGFloat
    let opening: Bool
    let onTap: () -> Void

    private var hasScore: Bool {
        !brief.score.isEmpty && brief.score != "0.0" && brief.score != "0"
    }

    private var artURL: String {
        // 竖版海报与全屏 2:3 比例几乎一致，裁切最少，沉浸感接近 WeBox 的整屏主视觉
        brief.poster.isEmpty ? brief.backdrop : brief.poster
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                // 主视觉底部渐隐到透明，让下方的同一张图模糊背景自然透出来，消除 Hero 与内容区的硬边
                RemoteImage(url: artURL)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .white, location: 0.0),
                                .init(color: .white, location: 0.66),
                                .init(color: .white.opacity(0.88), location: 0.80),
                                .init(color: .white.opacity(0.44), location: 0.92),
                                .init(color: .white.opacity(0.0), location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                // 顶部压暗保证状态栏/顶栏清晰；底部压暗只在文字区达到峰值，最后 8% 渐隐回透明与背景衔接
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.34), location: 0.0),
                        .init(color: Color.black.opacity(0.03), location: 0.20),
                        .init(color: Color.clear, location: 0.44),
                        .init(color: Color(hex: "090b12").opacity(0.10), location: 0.64),
                        .init(color: Color(hex: "090b12").opacity(0.40), location: 0.82),
                        .init(color: Color(hex: "090b12").opacity(0.46), location: 0.92),
                        .init(color: Color(hex: "090b12").opacity(0.0), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(spacing: 9) {
                    Text(brief.title)
                        .font(.system(size: 36, weight: .heavy, design: .rounded))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.70)
                        .shadow(color: Color.black.opacity(0.45), radius: 14, y: 4)

                    HStack(spacing: 6) {
                        if hasScore {
                            Image(systemName: "star.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(Color(hex: "ffd166"))
                            Text(brief.score)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Color(hex: "ffd166"))
                        }
                        if !brief.year.isEmpty {
                            metaDot
                            Text(brief.year)
                        }
                        if !brief.typeName.isEmpty {
                            metaDot
                            Text(brief.typeName)
                        }
                        if !brief.area.isEmpty {
                            metaDot
                            Text(brief.area)
                        }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.88))

                    if !brief.brief.isEmpty {
                        Text(brief.brief)
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.72))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .lineSpacing(3)
                            .padding(.horizontal, 6)
                    }

                    if opening {
                        HStack(spacing: 6) {
                            ProgressView().tint(.white).scaleEffect(0.75)
                            Text("正在匹配可播放片源…")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.white.opacity(0.75))
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(.horizontal, 26)
                .padding(.bottom, 34)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { onTap() }
        }
        .frame(height: height)
    }

    private var metaDot: some View {
        Circle()
            .fill(Color.white.opacity(0.45))
            .frame(width: 3, height: 3)
    }
}

struct VideoHeroDots: View {
    let count: Int
    let index: Int
    let accent: Color
    let idle: Color

    var body: some View {
        if count > 1 {
            HStack(spacing: 7) {
                ForEach(0..<count, id: \.self) { i in
                    Circle()
                        .fill(i == index ? Color.white : Color.white.opacity(0.32))
                        .frame(width: 6, height: 6)
                        .scaleEffect(i == index ? 1.15 : 1.0)
                        .animation(.easeInOut(duration: 0.22), value: index)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - TMDB 播放资源页（参考 WeBox 播放页：全出血主视觉 + 大标题/评分/元数据 + 白色主播放按钮 + 线路/资源卡片）

struct TMDBPlayView: View {
    let brief: VideoBrief

    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var resultsBySource: [String: [VideoBrief]] = [:]
    @State private var loadingIds: Set<String> = []
    @State private var selectedFilter = "__all__"
    @State private var detailPick: VideoPick?
    @State private var playCtx: PlayContext?
    @State private var startingPlay = false
    @State private var showSources = false
    @State private var requestId = UUID()
    @State private var started = false

    private var enabledSources: [VideoSource] {
        store.state.videoSources.filter { $0.enabled }
    }

    private var artURL: String {
        if !brief.backdrop.isEmpty { return brief.backdrop }
        if !brief.poster.isEmpty { return brief.poster }
        return ""
    }

    private var hasScore: Bool {
        !brief.score.isEmpty && brief.score != "0.0" && brief.score != "0"
    }

    private var totalHits: Int {
        resultsBySource.values.reduce(0) { $0 + $1.count }
    }

    private var isLoadingAny: Bool { !loadingIds.isEmpty }
    private var allDone: Bool { !enabledSources.isEmpty && loadingIds.isEmpty }

    private var metaLine: String {
        var parts: [String] = []
        if !brief.year.isEmpty { parts.append(brief.year) }
        if !brief.area.isEmpty { parts.append(brief.area) }
        parts.append("TMDB")
        return parts.joined(separator: " · ")
    }

    /// 按已启用片源顺序取第一个匹配结果，供大号「播放」按钮一键进入线路/选集页
    private var topHit: VideoPick? {
        for s in enabledSources {
            if let first = resultsBySource[s.id]?.first {
                return VideoPick(source: s, brief: first)
            }
        }
        return nil
    }

    private var visibleSources: [VideoSource] {
        if selectedFilter == "__all__" { return enabledSources }
        return enabledSources.filter { $0.id == selectedFilter }
    }

    private var zeroSources: [VideoSource] {
        enabledSources.filter { s in
            !loadingIds.contains(s.id) && (resultsBySource[s.id]?.isEmpty ?? false)
        }
    }

    private var statusText: String {
        if enabledSources.isEmpty { return "未启用影视源" }
        if isLoadingAny {
            if totalHits > 0 { return "已找到 \(totalHits) 个，仍在搜索…" }
            return "正在搜索 \(loadingIds.count) 个片源…"
        }
        return totalHits > 0 ? "已匹配 \(totalHits) 个可播放资源" : "未找到可播放资源"
    }

    private var primaryTitle: String {
        if startingPlay { return "正在打开播放…" }
        if topHit != nil { return "播放" }
        if enabledSources.isEmpty { return "启用影视源" }
        if isLoadingAny { return "正在匹配资源…" }
        return "重新匹配"
    }

    private var primaryDisabled: Bool {
        startingPlay || (topHit == nil && isLoadingAny)
    }

    var body: some View {
        ZStack(alignment: .top) {
            GeometryReader { geo in
                let heroH = max(500, geo.size.height * 0.64)
                ZStack(alignment: .top) {
                    playBackdrop(width: geo.size.width, height: geo.size.height + 160)

                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 0) {
                            heroSection(width: geo.size.width, height: heroH)
                            resourceSection
                        }
                    }
                    .ignoresSafeArea(edges: .top)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }

            topBar
                .frame(maxWidth: .infinity, alignment: .top)
                .zIndex(20)
        }
        .task(id: brief.id) {
            guard !started else { return }
            started = true
            await load()
        }
        .onChange(of: store.state.videoSources) { _ in
            Task { await load() }
        }
        .sheet(isPresented: $showSources) {
            VideoSourceView()
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
        .fullScreenCover(item: $detailPick) { p in
            VideoDetailView(source: p.source, brief: p.brief)
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
        .fullScreenCover(item: $playCtx) { ctx in
            VideoPlayerView(ctx: ctx)
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
    }

    // MARK: 全屏模糊背景

    private func playBackdrop(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            Color(hex: "090808")
            if !artURL.isEmpty {
                RemoteImage(url: artURL)
                    .frame(width: width, height: height)
                    .clipped()
                    .scaleEffect(1.32)
                    .blur(radius: 52)
                    .saturation(1.1)
                    .opacity(0.82)
            }
            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0.18), location: 0.0),
                    .init(color: Color(hex: "0d0a0a").opacity(0.26), location: 0.34),
                    .init(color: Color(hex: "0e0b0b").opacity(0.62), location: 0.58),
                    .init(color: Color(hex: "0b0909").opacity(0.88), location: 0.78),
                    .init(color: Color(hex: "090808").opacity(0.97), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }

    // MARK: 顶栏（参考截图：左上返回圆钮 + 右上功能胶囊）

    private var topBar: some View {
        HStack(spacing: 10) {
            Button(action: {
                if store.state.hapticsEnabled { Haptics.tap() }
                dismiss()
            }) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 42, height: 42)
                    .contentShape(Circle())
                    .liquidGlassCircle(
                        tint: Color(hex: "8f4636").opacity(0.55),
                        fillOpacity: 0.42,
                        depth: 0.7,
                        interactive: true
                    )
                    .frame(width: 42, height: 42)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回")

            Spacer(minLength: 6)

            HStack(spacing: 0) {
                Button(action: { Task { await load() } }) {
                    Group {
                        if isLoadingAny {
                            ProgressView().tint(.white).scaleEffect(0.7)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 15, weight: .semibold))
                        }
                    }
                    .foregroundColor(.white)
                    .frame(width: 46, height: 42)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("重新匹配资源")

                Button(action: {
                    if store.state.hapticsEnabled { Haptics.tap() }
                    showSources = true
                }) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 46, height: 42)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("管理片源")
            }
            .liquidGlassCapsule(
                tint: Color.white.opacity(0.08),
                fillOpacity: 0.36,
                depth: 0.7,
                interactive: false
            )
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    // MARK: Hero 主视觉 + 标题 + 播放按钮 + 简介

    private func heroSection(width: CGFloat, height: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            if !artURL.isEmpty {
                RemoteImage(url: artURL)
                    .frame(width: width, height: height)
                    .clipped()
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .white, location: 0.0),
                                .init(color: .white, location: 0.68),
                                .init(color: .white.opacity(0.86), location: 0.82),
                                .init(color: .white.opacity(0.38), location: 0.94),
                                .init(color: .white.opacity(0.0), location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            } else {
                Color.clear.frame(width: width, height: height)
            }

            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0.34), location: 0.0),
                    .init(color: Color.black.opacity(0.04), location: 0.24),
                    .init(color: Color.clear, location: 0.46),
                    .init(color: Color(hex: "0d0909").opacity(0.22), location: 0.66),
                    .init(color: Color(hex: "0d0909").opacity(0.62), location: 0.84),
                    .init(color: Color(hex: "0b0909").opacity(0.30), location: 0.96),
                    .init(color: Color(hex: "0b0909").opacity(0.0), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(spacing: 9) {
                Text(brief.title)
                    .font(.system(size: 34, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.66)
                    .shadow(color: Color.black.opacity(0.5), radius: 14, y: 4)

                HStack(spacing: 8) {
                    if hasScore {
                        HStack(spacing: 4) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Color(hex: "ff5a4f"))
                            Text(brief.score)
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                    if !brief.typeName.isEmpty {
                        Text(brief.typeName)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white.opacity(0.9))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.5), lineWidth: 1)
                            )
                    }
                }

                Text(metaLine)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.86))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                primaryButton
                    .padding(.top, 8)
                    .padding(.horizontal, 10)

                HStack(spacing: 24) {
                    heroCircle(icon: "arrow.clockwise") {
                        Task { await load() }
                    }
                    heroCircle(icon: "slider.horizontal.3") {
                        if store.state.hapticsEnabled { Haptics.tap() }
                        showSources = true
                    }
                }
                .padding(.top, 2)

                if !brief.brief.isEmpty {
                    Text(brief.brief)
                        .font(.system(size: 12.5))
                        .foregroundColor(.white.opacity(0.78))
                        .lineSpacing(3)
                        .multilineTextAlignment(.leading)
                        .lineLimit(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
        .frame(width: width, height: height)
    }

    private var primaryButton: some View {
        Button(action: primaryAction) {
            HStack(spacing: 8) {
                if startingPlay || (topHit == nil && isLoadingAny) {
                    ProgressView().tint(.black).scaleEffect(0.8)
                } else {
                    Image(systemName: topHit == nil && allDone ? "arrow.clockwise" : "play.fill")
                        .font(.system(size: 16, weight: .bold))
                }
                Text(primaryTitle)
                    .font(.system(size: 16, weight: .semibold))
            }
            .foregroundColor(Color(hex: "111114"))
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .contentShape(Capsule(style: .continuous))
            .background(Color.white.opacity(0.95))
            .clipShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(primaryDisabled)
        .opacity(primaryDisabled ? 0.72 : 1)
    }

    private func heroCircle(icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.white.opacity(0.92))
                .frame(width: 42, height: 42)
                .contentShape(Circle())
                .liquidGlassCircle(
                    tint: Color.white.opacity(0.06),
                    fillOpacity: 0.36,
                    depth: 0.7,
                    interactive: true
                )
                .frame(width: 42, height: 42)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private func primaryAction() {
        if let top = topHit {
            if store.state.hapticsEnabled { Haptics.tap() }
            startPlay(top)
            return
        }
        if enabledSources.isEmpty {
            if store.state.hapticsEnabled { Haptics.tap() }
            showSources = true
            return
        }
        guard !isLoadingAny else { return }
        Task { await load() }
    }

    /// 大号「播放」直接拉取首条资源的详情并进入播放器；资源卡片仍可进详情页自由切换线路与选集
    private func startPlay(_ p: VideoPick) {
        guard !startingPlay else { return }
        startingPlay = true
        Task {
            let detail = await VideoService.fetchDetail(source: p.source, vodId: p.brief.vodId)
            let h = store.videoHistory(sourceId: p.source.id, vodId: p.brief.vodId)
            let ctx = VideoService.makeContext(
                source: p.source,
                vodId: p.brief.vodId,
                title: p.brief.title,
                poster: p.brief.poster,
                detail: detail,
                lineIndex: h?.lineIndex ?? 0,
                episodeIndex: h?.episodeIndex ?? 0
            )
            startingPlay = false
            if let ctx = ctx {
                playCtx = ctx
            } else {
                store.showToast("无法播放：该资源暂时没有可用线路，点下方资源卡片可换线路")
            }
        }
    }

    // MARK: 资源选择（片源胶囊 + 每条线路的卡片）

    private var resourceSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("选择播放资源")
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                Spacer(minLength: 8)
                Text(statusText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.55))
                    .lineLimit(1)
            }

            if !enabledSources.isEmpty {
                chipsRow
            }

            if enabledSources.isEmpty {
                noSourcesCard
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(visibleSources) { s in
                        sourceBlock(s)
                    }
                    if allDone && totalHits == 0 {
                        noHitsCard
                    }
                    if allDone && totalHits > 0 && !zeroSources.isEmpty {
                        Text("未匹配到片源：\(zeroSources.map { $0.name }.joined(separator: "、"))")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.42))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 2)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 46)
    }

    private var chipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(id: "__all__", title: "全部", icon: "square.stack.3d.up.fill", count: totalHits, loading: isLoadingAny)
                ForEach(enabledSources) { s in
                    filterChip(
                        id: s.id,
                        title: s.name,
                        icon: "play.tv.fill",
                        count: resultsBySource[s.id]?.count ?? 0,
                        loading: loadingIds.contains(s.id)
                    )
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func filterChip(id: String, title: String, icon: String, count: Int, loading: Bool) -> some View {
        let selected = selectedFilter == id
        return Button(action: {
            if store.state.hapticsEnabled { Haptics.tap() }
            withAnimation(.easeOut(duration: 0.18)) { selectedFilter = id }
        }) {
            HStack(spacing: 5) {
                if loading {
                    ProgressView()
                        .tint(selected ? Color.black : Color.white)
                        .scaleEffect(0.62)
                        .frame(width: 12, height: 12)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                if !loading {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .semibold))
                        .opacity(0.62)
                }
            }
            .foregroundColor(selected ? Color(hex: "111114") : .white.opacity(0.9))
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(selected ? Color.white : Color.white.opacity(0.13))
            .clipShape(Capsule(style: .continuous))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(selected ? 0 : 0.12), lineWidth: 0.7)
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func sourceBlock(_ s: VideoSource) -> some View {
        if loadingIds.contains(s.id) {
            HStack(spacing: 8) {
                ProgressView().tint(.white).scaleEffect(0.75)
                Text("正在匹配「\(s.name)」的播放线路…")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.6))
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
        } else if let hits = resultsBySource[s.id], !hits.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "play.tv.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Color(hex: "ffb45e"))
                    Text(s.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                    Text("\(hits.count) 个资源")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.48))
                    Spacer(minLength: 0)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(hits) { hit in
                            resourceCard(source: s, hit: hit)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        } else if selectedFilter == s.id {
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .light))
                    .foregroundColor(.white.opacity(0.5))
                Text("「\(s.name)」未找到《\(brief.title)》")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white.opacity(0.78))
                    .multilineTextAlignment(.center)
                Text("可以换一个片源，或点右上角管理片源启用更多影视源")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.48))
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            .padding(.horizontal, 16)
            .playGlassCard(corner: 18)
        }
    }

    private func resourceCard(source s: VideoSource, hit: VideoBrief) -> some View {
        let thumb = hit.poster.isEmpty ? (hit.backdrop.isEmpty ? artURL : hit.backdrop) : hit.poster
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button(action: {
            if store.state.hapticsEnabled { Haptics.tap() }
            detailPick = VideoPick(source: s, brief: hit)
        }) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topLeading) {
                    Poster(url: thumb, corner: 16)
                        .frame(width: 248, height: 140)
                    LinearGradient(
                        colors: [Color.clear, Color.black.opacity(0.52)],
                        startPoint: .center,
                        endPoint: .bottom
                    )
                    .clipShape(shape)

                    Text(s.name)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.55))
                        .clipShape(Capsule())
                        .padding(8)

                    if !hit.remark.isEmpty {
                        VStack {
                            Spacer(minLength: 0)
                            HStack {
                                Spacer(minLength: 0)
                                Text(hit.remark)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.black.opacity(0.55))
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(8)
                    }
                }
                .frame(width: 248, height: 140)
                .clipShape(shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))

                Text(hit.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(resourceMeta(hit))
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.52))
                    .lineLimit(1)
                if !hit.actor.isEmpty || !hit.brief.isEmpty {
                    Text(hit.actor.isEmpty ? hit.brief : "主演：\(hit.actor)")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.42))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(width: 248, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func resourceMeta(_ hit: VideoBrief) -> String {
        var parts: [String] = []
        if !hit.year.isEmpty { parts.append(hit.year) }
        if !hit.area.isEmpty { parts.append(hit.area) }
        if !hit.typeName.isEmpty { parts.append(hit.typeName) }
        if !hit.remark.isEmpty { parts.append(hit.remark) }
        return parts.isEmpty ? s_nameFallback(hit) : parts.joined(separator: " · ")
    }

    private func s_nameFallback(_ hit: VideoBrief) -> String {
        hit.sourceName.isEmpty ? "可播放资源" : hit.sourceName
    }

    private var noSourcesCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                .font(.system(size: 26, weight: .light))
                .foregroundColor(Color(hex: "ffb45e"))
            Text("还没有启用影视源")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
            Text("TMDB 负责发现影片；启用一个或多个苹果 CMS 影视源后，这里会自动并行匹配可播放线路。")
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.6))
                .multilineTextAlignment(.center)
                .lineSpacing(3)
            Button(action: {
                if store.state.hapticsEnabled { Haptics.tap() }
                showSources = true
            }) {
                Text("管理片源")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 22)
                    .frame(height: 40)
                    .contentShape(Capsule())
                    .liquidGlassCapsule(
                        tint: OrbisTheme.glassBlue.opacity(0.85),
                        fillOpacity: 0.88,
                        depth: 0.8,
                        interactive: true
                    )
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 18)
        .padding(.vertical, 22)
        .playGlassCard(corner: 20)
    }

    private var noHitsCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "film.stack")
                .font(.system(size: 24, weight: .light))
                .foregroundColor(.white.opacity(0.5))
            Text("未找到可播放资源")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
            Text("已搜索 \(enabledSources.count) 个启用片源，可能是片名不一致或片源暂时不可用。可以重新匹配或启用更多片源。")
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.58))
                .multilineTextAlignment(.center)
                .lineSpacing(3)
            HStack(spacing: 10) {
                Button(action: { Task { await load() } }) {
                    Text("重新匹配")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 20)
                        .frame(height: 40)
                        .contentShape(Capsule())
                        .liquidGlassCapsule(tint: OrbisTheme.glassBlue.opacity(0.85), fillOpacity: 0.88, depth: 0.8, interactive: true)
                }
                .buttonStyle(.plain)
                Button(action: { showSources = true }) {
                    Text("管理片源")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 20)
                        .frame(height: 40)
                        .contentShape(Capsule())
                        .liquidGlassCapsule(tint: Color.white.opacity(0.08), fillOpacity: 0.36, depth: 0.7, interactive: true)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 18)
        .padding(.vertical, 22)
        .playGlassCard(corner: 20)
    }

    // MARK: 并行匹配（每完成一个片源就刷新一次）

    @MainActor
    private func load() async {
        let sources = enabledSources
        let req = UUID()
        requestId = req
        selectedFilter = "__all__"
        resultsBySource = [:]
        loadingIds = Set(sources.map { $0.id })
        guard !sources.isEmpty else { return }
        let title = brief.title
        await withTaskGroup(of: (String, [VideoBrief]).self) { group in
            for s in sources {
                group.addTask {
                    let list = await VideoService.fetchList(source: s, key: title, page: 1)
                    return (s.id, list)
                }
            }
            for await (sid, list) in group {
                guard !Task.isCancelled, self.requestId == req else { continue }
                self.resultsBySource[sid] = Self.ranked(list, query: title)
                self.loadingIds.remove(sid)
            }
        }
    }

    private static func ranked(_ list: [VideoBrief], query: String) -> [VideoBrief] {
        let q = normalized(query)
        guard !q.isEmpty else { return list }
        return list.sorted { a, b in
            score(a.title, q) > score(b.title, q)
        }
    }

    private static func normalized(_ s: String) -> String {
        String(s.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    private static func score(_ title: String, _ q: String) -> Int {
        let t = normalized(title)
        if t == q { return 3 }
        if t.hasPrefix(q) || q.hasPrefix(t) { return 2 }
        if t.contains(q) || q.contains(t) { return 1 }
        return 0
    }
}

private extension View {
    func playGlassCard(corner: CGFloat = 20) -> some View {
        self.background {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .fill(Color.white.opacity(0.04))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.7)
                )
        }
    }
}

// MARK: - 继续观看横滑卡片（WeBox 风格：16:9 大图 + 已播/总时长 + 白色进度条）

struct ContinueWatchingCard: View {
    let h: VideoHistory
    let opening: Bool
    let accent: Color

    private var ratio: Double {
        let r = h.duration > 0 ? h.progress / h.duration : 0
        return min(1, max(0, r))
    }

    private var timeText: String {
        if h.duration > 0 {
            return "\(Fmt.duration(h.progress)) / \(Fmt.duration(h.duration))"
        }
        return "\(Int((ratio * 100).rounded()))%"
    }

    var body: some View {
        ZStack {
            Poster(url: h.poster, corner: 14)
                .frame(width: 208, height: 117)

            LinearGradient(
                colors: [Color.clear, Color.black.opacity(0.16), Color.black.opacity(0.78)],
                startPoint: .top,
                endPoint: .bottom
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 6) {
                Spacer(minLength: 0)
                HStack(spacing: 5) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 9, weight: .bold))
                    Text(timeText)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundColor(.white.opacity(0.94))

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.28))
                        Capsule()
                            .fill(Color.white)
                            .frame(width: max(3, geo.size.width * CGFloat(ratio)))
                    }
                }
                .frame(height: 3)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 9)
            .frame(width: 208, height: 117, alignment: .bottomLeading)

            if opening {
                ZStack {
                    Color.black.opacity(0.38)
                    ProgressView().tint(.white)
                }
                .frame(width: 208, height: 117)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .frame(width: 208, height: 117)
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
            .fullScreenCover(item: $pick) { p in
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
    @State private var browseSource: VideoSource?
    @State private var showBrowsePicker = false
    @State private var allSourcesHint = false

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
                            resourceCard(title: "本地视频", subtitle: "\(store.state.localVideos.count) 个文件", icon: "folder.fill", tint: Color(hex: "5ac8c0")) {
                                showLocalVideos = true
                            }
                            resourceCard(title: "网络链接", subtitle: "m3u8 / mp4 直接播放", icon: "link", tint: Color(hex: "6aa7ff")) {
                                showNetLink = true
                            }
                            resourceCard(title: "影视搜索", subtitle: "\(enabledSources.count) 个启用片源", icon: "magnifyingglass", tint: pal.accent) {
                                showSearch = true
                            }
                            resourceCard(title: "片库浏览", subtitle: "分类 · 分页 · 选集", icon: "square.grid.2x2.fill", tint: Color(hex: "b58cff")) {
                                openBrowse()
                            }
                            resourceCard(title: "观看记录", subtitle: "\(store.state.videoHistory.count) 条记录", icon: "clock.arrow.circlepath", tint: Color(hex: "ff8a6b")) {
                                recordsInitial = 1
                                showRecords = true
                            }
                            resourceCard(title: "我的收藏", subtitle: "\(store.state.videoFavorites.count) 部影视", icon: "heart.fill", tint: Color(hex: "ff7d9c")) {
                                recordsInitial = 2
                                showRecords = true
                            }
                            resourceCard(title: "片源管理", subtitle: "\(store.state.videoSources.count) 个片源", icon: "film.fill", tint: Color(hex: "f0b45a")) {
                                showSources = true
                            }
                            resourceCard(title: "TMDB 数据源", subtitle: store.state.tmdbKey.isEmpty ? "当前：内置本周趋势" : "当前：实时 TMDB API", icon: "sparkles.tv.fill", tint: Color(hex: "5b9bff")) {
                                allSourcesHint = true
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
            .alert("TMDB 数据源", isPresented: $allSourcesHint) {
                Button("好", role: .cancel) {}
            } message: {
                Text("影库首页默认使用 TMDB 作为发现源，点左上角来源胶囊可随时切换。关闭资源库后，从底栏进入「设置 → 影视数据源 · TMDB」可填写 API Key；留空时使用内置的本周趋势精选。")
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
                    .font(.system(size: 34, weight: .bold, design: .rounded))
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
    private let showsDoneButton: Bool
    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    init(initialSegment: Int = 0, showsDoneButton: Bool = true) {
        _segment = State(initialValue: min(max(initialSegment, 0), 2))
        self.showsDoneButton = showsDoneButton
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
            .fullScreenCover(item: $pick) { p in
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
            if showsDoneButton {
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
            summaryCard(title: "视频收藏", subtitle: "\(store.state.videoFavorites.count) 部影视", icon: "heart.fill", tint: Color(hex: "ff7d9c")) {
                withAnimation { segment = 2 }
            }
            summaryCard(title: "本地视频", subtitle: "\(store.state.localVideos.count) 个文件", icon: "folder.fill", tint: Color(hex: "5ac8c0")) {
                showLocalVideos = true
            }
            summaryCard(title: "片源管理", subtitle: "\(store.state.videoSources.count) 个片源", icon: "film.fill", tint: Color(hex: "b58cff")) {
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
            .fullScreenCover(item: $pick) { p in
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