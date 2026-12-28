import SwiftUI

struct BookRef: Identifiable {
    let id: String
}

// MARK: - 根视图（系统原生 TabView · 主页 / 书库 / 音库 / 影库 + 独立搜索 Tab）

/// 一级导航：主页 / 书库 / 音库 / 影库 + 独立搜索 Tab；设置入口位于主页右上角。
/// rawValue 与 AppState.lastTab 兼容；搜索不写入持久化记录。
enum OrbisTab: Int, Hashable, CaseIterable {
    case home = 0
    case books = 1
    case audio = 2
    case video = 3
    case search = 5
}

enum ResourceSection: String, Identifiable {
    case books
    case audio
    case video

    var id: String { rawValue }
}

struct HomeView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @State private var tab: OrbisTab = .home
    @State private var searchQuery = ""
    @State private var showNow = false
    @State private var showSettings = false
    @State private var didRestoreTab = false

    private var pal: OrbisPalette {
        OrbisTheme.palette(theme: store.state.theme, accentHex: store.state.accentHex, monet: store.state.monet)
    }

    private var showsMiniPlayer: Bool {
        player.current != nil && !store.state.hideMiniPlayer
    }

    var body: some View {
        Group {
            if #available(iOS 26.0, *) {
                nativeTabs
            } else {
                legacyTabs
            }
        }
        .onAppear {
            guard !didRestoreTab else { return }
            didRestoreTab = true
            guard store.state.rememberLastTab else { return }
            if let saved = OrbisTab(rawValue: store.state.lastTab), saved != .search {
                tab = saved
            } else {
                tab = .home
            }
        }
        .onChange(of: tab) { newValue in
            if store.state.rememberLastTab && newValue != .search {
                store.state.lastTab = newValue.rawValue
            }
        }
        .overlay(alignment: .top) {
            if let t = store.toast {
                ToastView(text: t)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: store.toast)
        .fullScreenCover(isPresented: $showNow) {
            NowPlayingView()
                .environmentObject(store)
                .environmentObject(player)
                .environment(\.orbis, pal)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(store)
                .environmentObject(player)
                .environment(\.orbis, pal)
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: iOS 26 原生 Liquid Glass TabView

    @available(iOS 26.0, *)
    @ViewBuilder
    private var nativeTabs: some View {
        let tabs = TabView(selection: $tab) {
            // 使用 outline 版 SF Symbols：系统在标签栏中选中时会自动切换为填充样式
            Tab("主页", systemImage: "house", value: OrbisTab.home) {
                homeContent
            }
            Tab("书库", systemImage: "books.vertical", value: OrbisTab.books) {
                BookShelfView()
            }
            Tab("音库", systemImage: "music.note", value: OrbisTab.audio) {
                AudioLibraryView()
            }
            Tab("影库", systemImage: "play.rectangle", value: OrbisTab.video) {
                VideoLibraryView()
            }
            // role: .search 由系统自动固定在右侧并分离为独立圆形玻璃按钮；标题与放大镜图标由系统提供
            Tab(value: OrbisTab.search, role: .search) {
                NavigationStack {
                    UnifiedSearchView(
                        query: $searchQuery,
                        showsCloseButton: false,
                        usesSystemSearchField: true
                    )
                }
            }
        }
        .searchable(text: $searchQuery, prompt: "搜索书、歌、影视…")
        .tabBarMinimizeBehavior(store.state.tabBarAutoCollapse ? .onScrollDown : .never)
        .tabViewSearchActivation(.searchTabSelection)
        .tint(OrbisTheme.glassBlue)

        if #available(iOS 26.1, *) {
            // 底部迷你播放条作为系统 TabView 的 bottom accessory，跟随原生底栏一起收起 / 展开
            tabs.tabViewBottomAccessory(isEnabled: showsMiniPlayer) {
                MiniPlayerAccessory(showNow: $showNow)
            }
        } else {
            tabs.tabViewBottomAccessory {
                if showsMiniPlayer {
                    MiniPlayerAccessory(showNow: $showNow)
                }
            }
        }
    }

    // MARK: iOS 16–25 兼容分支：普通系统 TabView 样式

    private var legacyTabs: some View {
        TabView(selection: $tab) {
            homeContent
                .tabItem { Label("主页", systemImage: "house.fill") }
                .tag(OrbisTab.home)
            BookShelfView()
                .tabItem { Label("书库", systemImage: "books.vertical.fill") }
                .tag(OrbisTab.books)
            AudioLibraryView()
                .tabItem { Label("音库", systemImage: "music.note") }
                .tag(OrbisTab.audio)
            VideoLibraryView()
                .tabItem { Label("影库", systemImage: "play.rectangle.fill") }
                .tag(OrbisTab.video)
            LegacySearchTab(searchQuery: $searchQuery)
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                .tag(OrbisTab.search)
        }
        .tint(OrbisTheme.glassBlue)
    }

    // MARK: 首页内容（书库 / 音库 / 影库卡片直接切换到对应底栏 Tab）

    private var homeContent: some View {
        HomeDashboardView(
            onOpenResource: { section in
                switch section {
                case .books: tab = .books
                case .audio: tab = .audio
                case .video: tab = .video
                }
            },
            onOpenSearch: { tab = .search },
            onOpenSettings: { showSettings = true }
        )
    }
}

/// 低版本系统搜索 Tab 的内容宿主（高版本使用系统 role: .search + .searchable）
private struct LegacySearchTab: View {
    @Binding var searchQuery: String

    var body: some View {
        UnifiedSearchView(
            query: $searchQuery,
            showsCloseButton: false,
            usesSystemSearchField: false
        )
    }
}

struct ToastView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .liquidGlassCapsule(
                tint: Color.black.opacity(0.65),
                fillOpacity: 0.66,
                depth: 1.0
            )
    }
}

// MARK: - 主页（三空间入口 · 继续阅读 / 聆听 / 观看 · 来源速览）

struct HomeDashboardView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.orbis) private var pal
    var onOpenResource: (ResourceSection) -> Void = { _ in }
    var onOpenSearch: () -> Void = {}
    var onOpenSettings: () -> Void = {}

    @State private var page = 0
    @State private var showBookSources = false
    @State private var showAudioSources = false
    @State private var showVideoSources = false
    @State private var readerRef: BookRef?
    @State private var playCtx: PlayContext?
    @State private var openingHistoryId: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if store.state.homeShowOrbitCards {
                    orbitCards
                }
                searchBar
                continueReading
                recentListening
                continueWatching
                sourceOverview
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(OrbisBackdrop(pal: pal).ignoresSafeArea())
        .sheet(isPresented: $showBookSources) {
            BookSourceView()
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
        .sheet(isPresented: $showAudioSources) {
            AudioSourceView()
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
        .sheet(isPresented: $showVideoSources) {
            VideoSourceView()
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
        .fullScreenCover(item: $readerRef) { ref in
            BookReaderView(bookId: ref.id)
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
                Text("ORBIS")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(3)
                    .foregroundColor(pal.accent)
                Text("私人藏馆")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundColor(pal.ink)
                Text("书 · 影 · 音，一馆尽藏")
                    .font(.system(size: 12))
                    .foregroundColor(pal.sub)
            }
            Spacer()
            Button(action: { onOpenSettings() }) {
                Image(systemName: "gearshape")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(pal.ink)
                    .frame(width: 42, height: 42)
                    .liquidGlassCapsule(fillOpacity: 0.58, depth: 0.7, interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("设置")
        }
    }

    // MARK: 轨道卡片

    private var orbitCards: some View {
        TabView(selection: $page) {
            OrbitCard(
                title: "书库",
                en: "Library",
                stat: "\(store.state.books.count) 本藏书 · \(store.state.bookSources.filter { $0.enabled }.count) 个书源",
                symbol: "books.vertical.fill",
                colors: [Color(hex: "6b5136"), Color(hex: "a67c4e")],
                action: { onOpenResource(.books) }
            )
            .tag(0)

            OrbitCard(
                title: "音库",
                en: "Sound",
                stat: "\(store.state.audioSources.filter { $0.enabled }.count) 个音源 · 收藏 \(store.state.favorites.count) 首",
                symbol: "music.note",
                colors: [Color(hex: "28514f"), Color(hex: "4f8f88")],
                action: { onOpenResource(.audio) }
            )
            .tag(1)

            OrbitCard(
                title: "影库",
                en: "Cinema",
                stat: "\(store.state.videoSources.filter { $0.enabled }.count) 个片源 · \(store.state.videoHistory.count) 条观影记录",
                symbol: "play.rectangle.fill",
                colors: [Color(hex: "33395e"), Color(hex: "7a5c9e")],
                action: { onOpenResource(.video) }
            )
            .tag(2)
        }
        .tabViewStyle(PageTabViewStyle(indexDisplayMode: .always))
        .indexViewStyle(PageIndexViewStyle(backgroundDisplayMode: .always))
        .frame(height: 230)
    }

    // MARK: 统一搜索入口

    private var searchBar: some View {
        Button(action: { onOpenSearch() }) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(pal.sub)
                Text("搜索书库、音源、影视…")
                    .foregroundColor(pal.sub)
                    .font(.system(size: 14))
                Spacer()
                TagChip(text: "聚合搜索", tint: pal.accent)
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            .liquidGlassCapsule(
                fillOpacity: 0.58,
                depth: 0.7,
                interactive: true
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: 继续阅读

    private var readingList: [Book] {
        let read = store.state.books
            .filter { $0.lastReadAt != nil }
            .sorted { ($0.lastReadAt ?? Date.distantPast) > ($1.lastReadAt ?? Date.distantPast) }
        if !read.isEmpty { return Array(read.prefix(8)) }
        return Array(store.state.books.prefix(8))
    }

    private var continueReading: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                title: store.state.books.contains(where: { $0.lastReadAt != nil }) ? "继续阅读" : "我的书架",
                trailing: "\(store.state.books.count) 本"
            )
            if store.state.books.isEmpty {
                EmptyHint(icon: "books.vertical", title: "书架还空着", detail: "去书库导入本地 TXT / EPUB，或添加书源在线找书")
                    .cardStyle()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(readingList) { b in
                            Button(action: { readerRef = BookRef(id: b.id) }) {
                                VStack(alignment: .leading, spacing: 6) {
                                    CoverView(book: b)
                                        .frame(width: 92, height: 126)
                                    Text(b.title)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundColor(pal.ink)
                                        .lineLimit(1)
                                        .frame(width: 92, alignment: .leading)
                                    Text(b.lastReadAt == nil ? "未读" : "读到 \(min(b.chapterIndex + 1, max(b.totalChapters, 1)))/\(max(b.totalChapters, 1)) 章")
                                        .font(.system(size: 10))
                                        .foregroundColor(pal.sub)
                                        .lineLimit(1)
                                        .frame(width: 92, alignment: .leading)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    // MARK: 最近聆听

    private var recentListening: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "最近聆听", trailing: store.state.recentSongs.isEmpty ? "" : "\(store.state.recentSongs.count) 首")
            if store.state.recentSongs.isEmpty {
                EmptyHint(icon: "music.note", title: "还没有播放记录", detail: "去音库搜索歌曲，或导入自己的音源")
                    .cardStyle()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Array(store.state.recentSongs.prefix(8))) { s in
                            Button(action: {
                                Task { await player.play(s, store: store) }
                            }) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Poster(url: s.cover, corner: 12)
                                        .frame(width: 92, height: 92)
                                    Text(s.name)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundColor(pal.ink)
                                        .lineLimit(1)
                                        .frame(width: 92, alignment: .leading)
                                    Text(s.artist)
                                        .font(.system(size: 10))
                                        .foregroundColor(pal.sub)
                                        .lineLimit(1)
                                        .frame(width: 92, alignment: .leading)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    // MARK: 继续观看

    private var continueWatching: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "继续观看", trailing: store.state.videoHistory.isEmpty ? "" : "\(store.state.videoHistory.count) 条")
            if store.state.videoHistory.isEmpty {
                EmptyHint(icon: "play.rectangle", title: "还没有观影记录", detail: "去影库挑一部片，播放后会自动记住进度")
                    .cardStyle()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Array(store.state.videoHistory.prefix(8))) { h in
                            Button(action: { openHistory(h) }) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Poster(url: h.poster, corner: 10)
                                        .frame(width: 124, height: 74)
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
                                        .frame(width: 124, alignment: .leading)
                                    Text(openingHistoryId == h.id ? "载入中…" : h.episodeName)
                                        .font(.system(size: 10))
                                        .foregroundColor(pal.sub)
                                        .lineLimit(1)
                                        .frame(width: 124, alignment: .leading)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func openHistory(_ h: VideoHistory) {
        guard openingHistoryId == nil else { return }
        openingHistoryId = h.id
        Task {
            let ctx = await orbisHistoryContext(h, store: store)
            openingHistoryId = nil
            if let ctx = ctx {
                playCtx = ctx
            } else {
                store.showToast("无法恢复播放：片源详情获取失败或片源已删除")
            }
        }
    }

    // MARK: 来源速览

    private var sourceOverview: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "来源速览", trailing: "点按管理")
            HStack(spacing: 10) {
                SourceStatCard(
                    title: "书源",
                    count: store.state.bookSources.count,
                    enabled: store.state.bookSources.filter { $0.enabled }.count,
                    symbol: "text.book.closed",
                    tint: pal.accent
                ) { showBookSources = true }

                SourceStatCard(
                    title: "音源",
                    count: store.state.audioSources.count,
                    enabled: store.state.audioSources.filter { $0.enabled }.count,
                    symbol: "waveform",
                    tint: Color(hex: "4f8f88")
                ) { showAudioSources = true }

                SourceStatCard(
                    title: "影视源",
                    count: store.state.videoSources.count,
                    enabled: store.state.videoSources.filter { $0.enabled }.count,
                    symbol: "film",
                    tint: Color(hex: "7a5c9e")
                ) { showVideoSources = true }
            }
        }
    }
}

// MARK: - 轨道卡片

struct OrbitCard: View {
    let title: String
    let en: String
    let stat: String
    let symbol: String
    let colors: [Color]
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)

                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.25), lineWidth: 1)
                        .frame(width: 210, height: 210)
                    Circle()
                        .stroke(Color.white.opacity(0.15), lineWidth: 1)
                        .frame(width: 150, height: 150)
                    HalftoneDots(color: .white)
                        .frame(width: 130, height: 100)
                        .offset(x: 34, y: 52)
                    Image(systemName: symbol)
                        .font(.system(size: 28, weight: .light))
                        .foregroundColor(.white.opacity(0.92))
                        .offset(x: -44, y: 34)
                }
                .offset(x: 70, y: -40)

                VStack(alignment: .leading, spacing: 6) {
                    Text(en.uppercased())
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(2)
                        .foregroundColor(.white.opacity(0.7))
                    Text(title)
                        .font(.system(size: 28, weight: .semibold, design: .serif))
                        .foregroundColor(.white)
                    Spacer(minLength: 0)
                    Text(stat)
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.85))
                    HStack(spacing: 4) {
                        Text("进入")
                            .font(.system(size: 12, weight: .medium))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundColor(.white)
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(height: 200)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                // 极淡的一圈轮廓高光，避免厚重“贴纸边”
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(0.34), location: 0.0),
                                .init(color: Color.white.opacity(0.05), location: 0.35),
                                .init(color: Color.white.opacity(0.03), location: 0.65),
                                .init(color: Color.white.opacity(0.14), location: 1.0)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.8
                    )
            }
            .shadow(color: Color.black.opacity(0.08), radius: 8, y: 3)
            .padding(.horizontal, 2)
            .padding(.bottom, 22)
        }
        .buttonStyle(.plain)
    }
}

struct SourceStatCard: View {
    let title: String
    let count: Int
    let enabled: Int
    let symbol: String
    let tint: Color
    let action: () -> Void
    @Environment(\.orbis) private var pal

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 15))
                    .foregroundColor(tint)
                Text("\(count)")
                    .font(.system(size: 22, weight: .semibold, design: .serif))
                    .foregroundColor(pal.ink)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(pal.sub)
                Text("启用 \(enabled)")
                    .font(.system(size: 10))
                    .foregroundColor(pal.sub.opacity(0.8))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .cardStyle(corner: 14)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - iOS 26 TabView 底部配件（迷你播放器）

struct MiniPlayerAccessory: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.orbis) private var pal
    @Binding var showNow: Bool

    var body: some View {
        if let song = player.current {
            HStack(spacing: 10) {
                Poster(url: song.cover, corner: 8)
                    .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(song.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(pal.ink)
                        .lineLimit(1)
                    Text(player.loading ? "加载中…" : (player.errorText ?? song.artist))
                        .font(.system(size: 11))
                        .foregroundColor(player.errorText != nil ? Color.red : pal.sub)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button(action: { player.toggle() }) {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(pal.ink)
                        .frame(width: 36, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button(action: { player.next() }) {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(pal.ink)
                        .frame(width: 34, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 8)
            .frame(height: 44)
            .contentShape(Rectangle())
            .onTapGesture { showNow = true }
        }
    }
}
