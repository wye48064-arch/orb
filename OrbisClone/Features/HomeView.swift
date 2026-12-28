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

struct HomeView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @State private var tab: OrbisTab = .home
    @State private var searchQuery = ""
    @State private var homeQuery = ""
    @State private var showNow = false
    @State private var showSettings = false
    @State private var didRestoreTab = false
    /// 播放页 zoom 转场命名空间（iOS 18+）：迷你播放条 → 全屏播放页
    @Namespace private var nowPlayingSpace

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
            if newValue != .home && !homeQuery.isEmpty {
                homeQuery = ""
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
        // 正在播放：照 Coda 播放页的呈现方式，整屏 fullScreenCover 覆盖（含状态栏区域），
        // 背景色透明让播放页自己的流动背景一路铺到顶；iOS 18+ 走系统 zoom 转场（迷你播放条 → 全屏）。
        .fullScreenCover(isPresented: $showNow) {
            NowPlayingView()
                .environmentObject(store)
                .environmentObject(player)
                .environment(\.orbis, pal)
                .modifier(NowPlayingCoverChrome(namespace: nowPlayingSpace))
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
                    .modifier(NowPlayingZoomSource(namespace: nowPlayingSpace))
            }
        } else {
            tabs.tabViewBottomAccessory {
                if showsMiniPlayer {
                    MiniPlayerAccessory(showNow: $showNow)
                        .modifier(NowPlayingZoomSource(namespace: nowPlayingSpace))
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

    // MARK: 首页内容（纯内容分区 + 系统搜索）

    private var homeContent: some View {
        NavigationStack {
            HomeDashboardView()
                .navigationTitle("私人藏馆")
                .navigationBarTitleDisplayMode(.large)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(action: { showSettings = true }) {
                            Image(systemName: "gearshape")
                                .foregroundStyle(.primary)
                        }
                        .accessibilityLabel("设置")
                    }
                }
                .searchable(
                    text: $homeQuery,
                    placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "搜索书、歌、影视"
                )
                .onSubmit(of: .search) {
                    let q = homeQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !q.isEmpty else { return }
                    searchQuery = q
                    homeQuery = ""
                    tab = .search
                }
        }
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

// MARK: - 主页（纯内容分区 · 无内容时分段隐藏）

struct HomeDashboardView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.orbis) private var pal
    @State private var readerRef: BookRef?
    @State private var playCtx: PlayContext?
    @State private var openingHistoryId: String?

    private var pageBackground: Color {
        pal.isDark ? Color.black : Color(.systemGroupedBackground)
    }

    private var readingList: [Book] {
        let read = store.state.books
            .filter { $0.lastReadAt != nil }
            .sorted { ($0.lastReadAt ?? Date.distantPast) > ($1.lastReadAt ?? Date.distantPast) }
        return Array(read.prefix(12))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if !readingList.isEmpty {
                    readingSection
                }
                if !store.state.videoHistory.isEmpty {
                    watchingSection
                }
                if !store.state.recentSongs.isEmpty {
                    listeningSection
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 32)
        }
        .background(pageBackground.ignoresSafeArea())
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

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 20, weight: .bold))
            .foregroundStyle(.primary)
    }

    // MARK: 继续阅读（书封面横滑）

    private var readingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("继续阅读")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(readingList) { b in
                        Button(action: { readerRef = BookRef(id: b.id) }) {
                            VStack(alignment: .leading, spacing: 6) {
                                CoverView(book: b, corner: 6)
                                    .frame(width: 100, height: 150)
                                    .shadow(color: Color.black.opacity(pal.isDark ? 0.5 : 0.16), radius: 4, x: 0, y: 2)
                                Text(b.title)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .frame(width: 100, alignment: .leading)
                                Text(b.author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未知作者" : b.author)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .frame(width: 100, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: 继续观看（16:9 横滑）

    private var watchingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("继续观看")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(Array(store.state.videoHistory.prefix(12))) { h in
                        Button(action: { openHistory(h) }) {
                            VStack(alignment: .leading, spacing: 6) {
                                Poster(url: h.poster, corner: 8)
                                    .frame(width: 200, height: 112.5)
                                    .overlay(alignment: .bottom) {
                                        GeometryReader { geo in
                                            ZStack(alignment: .leading) {
                                                Capsule().fill(Color.white.opacity(0.28))
                                                Capsule()
                                                    .fill(pal.accent)
                                                    .frame(width: geo.size.width * CGFloat(min(1, max(0, h.duration > 0 ? h.progress / h.duration : 0))))
                                            }
                                        }
                                        .frame(height: 3)
                                        .padding(.horizontal, 6)
                                        .padding(.bottom, 6)
                                    }
                                    .overlay {
                                        if openingHistoryId == h.id {
                                            ZStack {
                                                Color.black.opacity(0.35)
                                                ProgressView().tint(.white)
                                            }
                                        }
                                    }
                                Text(h.title)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .frame(width: 200, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: 最近聆听（专辑封面横滑）

    private var listeningSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("最近聆听")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(Array(store.state.recentSongs.prefix(12))) { s in
                        Button(action: {
                            Task { await player.play(s, store: store) }
                        }) {
                            VStack(alignment: .leading, spacing: 6) {
                                Poster(url: s.cover, corner: 6)
                                    .frame(width: 132, height: 132)
                                    .shadow(color: Color.black.opacity(pal.isDark ? 0.5 : 0.16), radius: 4, x: 0, y: 2)
                                Text(s.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .frame(width: 132, alignment: .leading)
                                Text(s.artist.isEmpty ? "未知艺人" : s.artist)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .frame(width: 132, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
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
                MiniPlayerCover(url: song.cover)
                    .equatable()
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

/// 迷你播放器封面：只依赖 URL，歌曲未切换时 Equatable 直接跳过重绘；
/// AudioCover 同步读全局 NSCache 并保留上一张封面直到新图就绪，换歌 / 重绘都不闪。
private struct MiniPlayerCover: View, Equatable {
    let url: String

    var body: some View {
        AudioCover(url: url, corner: 8)
            .frame(width: 36, height: 36)
    }
}

// MARK: - 播放页全屏呈现（照 Coda：透明背景 + iOS 18 zoom 转场，整屏覆盖含状态栏）

private enum OrbisNowPlayingTransition {
    static let surfaceID = "orbis.nowplaying.surface"
}

/// 加在 fullScreenCover 的内容上：透明展示背景（让播放页自己的流动背景铺满整屏，不留系统底色）
/// + iOS 18+ 系统 zoom 转场（从迷你播放条放大到全屏，自带交互式下拉关闭）
private struct NowPlayingCoverChrome: ViewModifier {
    let namespace: Namespace.ID

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .presentationBackground(Color.clear)
                .navigationTransition(.zoom(sourceID: OrbisNowPlayingTransition.surfaceID, in: namespace))
        } else if #available(iOS 16.4, *) {
            content.presentationBackground(Color.clear)
        } else {
            content
        }
    }
}

/// 加在迷你播放条上：iOS 18+ 作为 zoom 转场的源视图（Coda `nowPlayingTransitionSource` 同款；
/// iOS 26 上不裁剪，避免把底栏配件的玻璃边缘/投影切掉）
private struct NowPlayingZoomSource: ViewModifier {
    let namespace: Namespace.ID

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.matchedTransitionSource(id: OrbisNowPlayingTransition.surfaceID, in: namespace)
        } else {
            content
        }
    }
}