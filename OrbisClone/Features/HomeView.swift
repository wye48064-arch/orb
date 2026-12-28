import SwiftUI

struct BookRef: Identifiable {
    let id: String
}

// MARK: - 根视图（底部导航 + 迷你播放条 + 全局提示）

enum OrbisTabs {
    /// 参考 iOS 26 系统 Tab Bar / WeBox 底栏：标签数 ≤ 5，图标使用 SF Symbols，设置作为独立一级入口
    static let items: [(title: String, icon: String)] = [
        ("主页", "house.fill"),
        ("书库", "books.vertical.fill"),
        ("音库", "music.note"),
        ("影库", "play.rectangle.fill"),
        ("设置", "gearshape.fill")
    ]
}

struct HomeView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @State private var tab: Int = 0
    @State private var showNow = false
    @State private var showGlobalSearch = false
    @State private var tabBarCollapsed = false
    @State private var didRestoreTab = false

    private var pal: OrbisPalette {
        OrbisTheme.palette(theme: store.state.theme, accentHex: store.state.accentHex, monet: store.state.monet)
    }

    var body: some View {
        ZStack(alignment: .top) {
            OrbisBackdrop(pal: pal).ignoresSafeArea()

            Group {
                switch tab {
                case 1: BookShelfView()
                case 2: AudioLibraryView()
                case 3: VideoLibraryView()
                case 4: SettingsView()
                default: HomeDashboardView(tab: $tab)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .simultaneousGesture(
                // 监听主内容区的上下滑动，用于底栏“伸缩”：下滑收起为小胶囊，上滑展开
                DragGesture(minimumDistance: 14)
                    .onChanged { value in handleContentDrag(value.translation) }
            )
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // 只占位，不随键盘移动；真正的底栏独立悬浮在最下方
                Color.clear.frame(height: bottomBarHeight)
            }

            // 底部栏（迷你播放条 + Tab 栏）：忽略键盘安全区，输入法弹出时固定在屏幕底部不被顶起
            VStack(spacing: 0) {
                if player.current != nil && !store.state.hideMiniPlayer && !tabBarCollapsed {
                    MiniPlayerBar(showNow: $showNow)
                }
                OrbisTabBar(
                    tab: $tab,
                    collapsed: tabBarCollapsed,
                    showLabels: store.state.tabBarShowLabels,
                    useGlass: store.state.tabBarGlass,
                    onSearch: {
                        if tabBarCollapsed {
                            withAnimation(Self.barSpring) { tabBarCollapsed = false }
                        }
                        showGlobalSearch = true
                    },
                    onExpand: {
                        withAnimation(Self.barSpring) { tabBarCollapsed = false }
                    }
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .zIndex(4)

            if let t = store.toast {
                ToastView(text: t)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(10)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: store.toast)
        .onAppear {
            if !didRestoreTab {
                didRestoreTab = true
                if store.state.rememberLastTab {
                    tab = min(max(store.state.lastTab, 0), OrbisTabs.items.count - 1)
                }
            }
        }
        .onChange(of: tab) { newValue in
            if store.state.rememberLastTab {
                store.state.lastTab = newValue
            }
            if tabBarCollapsed {
                withAnimation(Self.barSpring) {
                    tabBarCollapsed = false
                }
            }
        }
        .onChange(of: store.state.tabBarAutoCollapse) { enabled in
            if !enabled && tabBarCollapsed {
                withAnimation(Self.barSpring) {
                    tabBarCollapsed = false
                }
            }
        }
        .fullScreenCover(isPresented: $showNow) {
            NowPlayingView()
                .environmentObject(store)
                .environmentObject(player)
                .environment(\.orbis, pal)
        }
        .fullScreenCover(isPresented: $showGlobalSearch) {
            UnifiedSearchView()
                .environmentObject(store)
                .environmentObject(player)
                .environment(\.orbis, pal)
        }
    }

    private static let barSpring = Animation.spring(response: 0.44, dampingFraction: 0.80)

    /// 底部栏占位高度（iOS 26 悬浮玻璃 Tab 栏约 60pt + 迷你播放条约 64pt，另留安全余量）
    private var bottomBarHeight: CGFloat {
        if tabBarCollapsed { return 64 }
        let mini: CGFloat = (player.current != nil && !store.state.hideMiniPlayer) ? 68 : 0
        return 74 + mini
    }

    private func handleContentDrag(_ translation: CGSize) {
        guard store.state.tabBarAutoCollapse else { return }
        // 只响应明确的纵向滚动，避免横向滑卡片 / 轮播时误触发
        guard abs(translation.height) > abs(translation.width) * 1.25 else { return }
        if translation.height < -24 {
            if !tabBarCollapsed {
                withAnimation(Self.barSpring) {
                    tabBarCollapsed = true
                }
            }
        } else if translation.height > 18 {
            if tabBarCollapsed {
                withAnimation(Self.barSpring) {
                    tabBarCollapsed = false
                }
            }
        }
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

/// 底部悬浮标签栏（参考 iOS 26 原生 Tab Bar / WeBox 设计）：
/// 左侧是胶囊形玻璃标签组（图标在上、文字在下），选中项为冰川蓝液态玻璃胶囊；
/// 右侧是独立的玻璃搜索圆钮。整体悬浮于内容之上，遵循底部安全区，高度 ≥ 44pt 触控区。
///
/// 收起行为对齐 iOS 26 原生 Tab Bar 的 minimize：按 `collapsed` 从右往左缩成只保留
/// 第一个标签「首页」，右侧搜索圆钮仍在原位；点按「首页」或搜索即可恢复。
/// 长按标签栏后左右滑动，蓝色液态玻璃镜片会跟手流动，并放大经过的标签图标。
struct OrbisTabBar: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    @Binding var tab: Int
    var collapsed: Bool = false
    var showLabels: Bool = true
    var useGlass: Bool = true
    var onSearch: () -> Void = {}
    var onExpand: () -> Void = {}

    @State private var lensActive = false
    @State private var lensX: CGFloat = 0
    @State private var lensIndex = 0
    @State private var touchStart: CGPoint?
    @State private var touchMoved = false
    @State private var lensHoldTask: Task<Void, Never>?

    private var items: [(title: String, icon: String)] { OrbisTabs.items }
    private let barHeight: CGFloat = 56
    private let searchSize: CGFloat = 56
    private let barGap: CGFloat = 10

    var body: some View {
        GeometryReader { geo in
            let fullW = max(geo.size.width, 0)
            let expandedW = max(120, fullW - searchSize - barGap)
            let tabW = expandedW / CGFloat(max(items.count, 1))
            let pillW = collapsed ? tabW : expandedW
            HStack(spacing: 0) {
                pill(tabW: tabW, expandedW: expandedW, width: pillW)
                Spacer(minLength: 0)
                searchButton
            }
            .frame(width: fullW, height: barHeight, alignment: .leading)
            .animation(.spring(response: 0.44, dampingFraction: 0.80), value: collapsed)
        }
        .frame(height: barHeight)
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
        .onChange(of: collapsed) { newValue in
            if newValue {
                lensHoldTask?.cancel()
                lensHoldTask = nil
                lensActive = false
                touchStart = nil
                touchMoved = false
            }
        }
        .onDisappear {
            lensHoldTask?.cancel()
        }
    }

    // MARK: 标签胶囊

    private func pill(tabW: CGFloat, expandedW: CGFloat, width: CGFloat) -> some View {
        let shape = Capsule(style: .continuous)
        // 内部固定按完整宽度排版，外层裁切到实时宽度：
        // 收起时胶囊右边缘向左收，其余标签从右侧被裁掉并淡出，只留下「首页」。
        // 选中胶囊与每个标签格严格共用同一套 tabW 坐标，收起后与「首页」格子同心对齐。
        let selectedIdx = min(max(collapsed ? 0 : (lensActive ? lensIndex : tab), 0), items.count - 1)
        let core = ZStack(alignment: .leading) {
            if lensActive && !collapsed {
                lensView(tabW: tabW, expandedW: expandedW)
            } else {
                selectionCapsule(tabW: tabW)
                    .offset(x: CGFloat(selectedIdx) * tabW + 2)
                    .animation(.spring(response: 0.34, dampingFraction: 0.78), value: selectedIdx)
            }
            HStack(spacing: 0) {
                ForEach(0..<items.count, id: \.self) { i in
                    tabItem(i, tabW: tabW)
                }
            }
        }
        .frame(width: expandedW, height: barHeight, alignment: .leading)
        .frame(width: width, height: barHeight, alignment: .leading)
        .contentShape(shape)
        .clipShape(shape)

        return pillSurface(core)
            .frame(width: width, height: barHeight, alignment: .leading)
            .contentShape(shape)
            .gesture(tabGesture(tabW: tabW, expandedW: expandedW))
    }

    @ViewBuilder
    private func pillSurface<C: View>(_ content: C) -> some View {
        if useGlass {
            content.liquidGlassCapsule(
                tint: pal.isDark ? Color.black.opacity(0.18) : nil,
                fillOpacity: 0.44,
                depth: 0.8,
                interactive: false
            )
        } else {
            content.background {
                Capsule(style: .continuous)
                    .fill(pal.card.opacity(pal.isDark ? 0.94 : 0.96))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(pal.line, lineWidth: 0.8)
                    )
            }
        }
    }

    private func tabItem(_ i: Int, tabW: CGFloat) -> some View {
        let highlighted = collapsed ? (i == 0) : (lensActive ? lensIndex == i : tab == i)
        let lensHere = lensActive && lensIndex == i
        let dimmed = collapsed && i > 0
        let color: Color = highlighted
            ? Color.white
            : pal.ink.opacity(lensActive ? 0.72 : 0.86)
        let center = (CGFloat(i) + 0.5) * tabW
        let proximity = lensActive ? max(0, 1 - abs(center - lensX) / max(tabW, 1)) : 0
        let iconScale = 1 + proximity * 0.20

        return VStack(spacing: 3) {
            Image(systemName: items[i].icon)
                .font(.system(size: 18, weight: .semibold))
                .frame(height: 22)
                .scaleEffect(iconScale)
            if showLabels {
                Text(items[i].title)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .opacity(lensHere ? 1.0 : (lensActive ? 0.86 : 1.0))
            }
        }
        .foregroundColor(color)
        .frame(width: tabW, height: barHeight)
        .animation(.interactiveSpring(response: 0.20, dampingFraction: 0.74), value: lensX)
        .animation(.easeOut(duration: 0.14), value: lensIndex)
        .opacity(dimmed ? 0 : 1)
        .animation(.easeOut(duration: 0.14), value: collapsed)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(items[i].title)
        .accessibilityAddTraits(highlighted ? [.isButton, .isSelected] : [.isButton])
        .accessibilityAction { select(i) }
    }

    /// 选中态：与标签格同宽的蓝色液态玻璃胶囊，左右各留 2pt、上下各留 3pt
    private func selectionCapsule(tabW: CGFloat) -> some View {
        Color.clear
            .frame(width: max(40, tabW - 4), height: barHeight - 6)
            .liquidGlassCapsule(
                tint: OrbisTheme.glassBlue.opacity(0.88),
                fillOpacity: 0.90,
                depth: 0.8,
                interactive: true
            )
    }

    /// 长按滑动时的蓝色液态玻璃镜片：位于图标下层，跟手流动并带轻微弹性拖尾
    private func lensView(tabW: CGFloat, expandedW: CGFloat) -> some View {
        let w = max(40, tabW - 2)
        let x = min(max(lensX, w / 2 + 2), max(w / 2 + 2, expandedW - w / 2 - 2))
        return Color.clear
            .frame(width: w, height: 50)
            .liquidGlassCapsule(
                tint: OrbisTheme.glassBlue.opacity(0.95),
                fillOpacity: 0.92,
                depth: 1.0,
                interactive: true
            )
            .scaleEffect(lensActive ? 1.06 : 0.94)
            .opacity(lensActive ? 1 : 0)
            .position(x: x, y: barHeight / 2)
            .animation(.interactiveSpring(response: 0.20, dampingFraction: 0.74), value: lensX)
            .allowsHitTesting(false)
    }

    private var searchButton: some View {
        Button(action: {
            if store.state.hapticsEnabled { Haptics.tap() }
            onSearch()
        }) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(pal.ink)
                .frame(width: searchSize, height: searchSize)
                .contentShape(Circle())
                .liquidGlassCircle(
                    tint: useGlass && pal.isDark ? Color.black.opacity(0.18) : nil,
                    fillOpacity: 0.46,
                    depth: 0.8,
                    interactive: true
                )
                .frame(width: searchSize, height: searchSize)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("全局搜索")
    }

    // MARK: 交互（单一手势统一处理点按 / 长按流动，避免和 Button 抢触摸）

    private func tabGesture(tabW: CGFloat, expandedW: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if touchStart == nil {
                    touchStart = value.startLocation
                    touchMoved = false
                    scheduleLensHold(tabW: tabW, expandedW: expandedW)
                }
                guard let start = touchStart else { return }
                let dx = value.location.x - start.x
                let dy = value.location.y - start.y
                if lensActive {
                    moveLens(to: value.location.x, tabW: tabW, expandedW: expandedW)
                } else if abs(dx) > 8 || abs(dy) > 8 {
                    touchMoved = true
                    lensHoldTask?.cancel()
                    lensHoldTask = nil
                }
            }
            .onEnded { value in
                lensHoldTask?.cancel()
                lensHoldTask = nil
                defer {
                    touchStart = nil
                    touchMoved = false
                }
                if lensActive {
                    moveLens(to: value.location.x, tabW: tabW, expandedW: expandedW)
                    finishLens()
                    return
                }
                guard let start = touchStart else { return }
                let dx = value.location.x - start.x
                let dy = value.location.y - start.y
                guard !touchMoved, abs(dx) <= 12, abs(dy) <= 12 else { return }
                if collapsed {
                    select(0)
                } else {
                    select(index(at: start.x, tabW: tabW))
                }
            }
    }

    private func scheduleLensHold(tabW: CGFloat, expandedW: CGFloat) {
        lensHoldTask?.cancel()
        let startX = touchStart?.x ?? 0
        lensHoldTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled, !touchMoved, touchStart != nil, !collapsed else { return }
            startLens(at: startX, tabW: tabW, expandedW: expandedW)
        }
    }

    /// 收起态点击胶囊只恢复到首页；展开态按落点所在格子切换
    private func select(_ i: Int) {
        guard !lensActive else { return }
        if collapsed {
            if store.state.hapticsEnabled { Haptics.tap() }
            withAnimation(.spring(response: 0.44, dampingFraction: 0.80)) {
                if i == 0 { tab = 0 }
            }
            onExpand()
            return
        }
        let target = min(max(i, 0), items.count - 1)
        guard tab != target else { return }
        if store.state.hapticsEnabled { Haptics.tap() }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
            tab = target
        }
    }

    private func index(at x: CGFloat, tabW: CGFloat) -> Int {
        min(max(Int(x / max(tabW, 1)), 0), items.count - 1)
    }

    // MARK: 长按滑动液态镜片

    private func startLens(at startX: CGFloat, tabW: CGFloat, expandedW: CGFloat) {
        guard !collapsed else { return }
        let idx = index(at: startX, tabW: tabW)
        if store.state.hapticsEnabled { Haptics.tap() }
        withAnimation(.spring(response: 0.26, dampingFraction: 0.72)) {
            lensActive = true
            lensIndex = idx
            lensX = (CGFloat(idx) + 0.5) * tabW
        }
    }

    private func moveLens(to rawX: CGFloat, tabW: CGFloat, expandedW: CGFloat) {
        let x = min(max(rawX, tabW * 0.5), max(tabW * 0.5, expandedW - tabW * 0.5))
        let idx = index(at: x, tabW: tabW)
        if idx != lensIndex {
            lensIndex = idx
            if store.state.hapticsEnabled { Haptics.tap() }
        }
        lensX = x
    }

    private func finishLens() {
        let target = lensIndex
        let changed = tab != target
        withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
            lensActive = false
            if changed { tab = target }
        }
        if store.state.hapticsEnabled { Haptics.tap() }
    }
}

struct MiniPlayerBar: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.orbis) private var pal
    @Binding var showNow: Bool

    var body: some View {
        if let song = player.current {
            HStack(spacing: 10) {
                Poster(url: song.cover, corner: 8)
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.name)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .foregroundColor(pal.ink)
                    Text(player.loading ? "加载中…" : (player.errorText ?? song.artist))
                        .font(.system(size: 11))
                        .lineLimit(1)
                        .foregroundColor(player.errorText != nil ? Color.red : pal.sub)
                }
                Spacer(minLength: 4)
                Button(action: { player.toggle() }) {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(pal.ink)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button(action: { player.next() }) {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 12))
                        .foregroundColor(pal.ink)
                        .frame(width: 30, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .liquidGlassCard(
                corner: 26,
                fillOpacity: 0.54,
                depth: 0.8
            )
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .contentShape(Rectangle())
            .onTapGesture { showNow = true }
        }
    }
}

// MARK: - 主页（三空间入口 · 统一搜索 · 续读续听续看 · 来源速览）

struct HomeDashboardView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.orbis) private var pal
    @Binding var tab: Int

    @State private var page = 0
    @State private var showSearch = false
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
        .fullScreenCover(isPresented: $showSearch) {
            UnifiedSearchView()
                .environmentObject(store)
                .environmentObject(player)
                .environment(\.orbis, pal)
        }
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
                action: { tab = 1 }
            )
            .tag(0)

            OrbitCard(
                title: "音库",
                en: "Sound",
                stat: "\(store.state.audioSources.filter { $0.enabled }.count) 个音源 · 收藏 \(store.state.favorites.count) 首",
                symbol: "music.note",
                colors: [Color(hex: "28514f"), Color(hex: "4f8f88")],
                action: { tab = 2 }
            )
            .tag(1)

            OrbitCard(
                title: "影库",
                en: "Cinema",
                stat: "\(store.state.videoSources.filter { $0.enabled }.count) 个片源 · \(store.state.videoHistory.count) 条观影记录",
                symbol: "play.rectangle.fill",
                colors: [Color(hex: "33395e"), Color(hex: "7a5c9e")],
                action: { tab = 3 }
            )
            .tag(2)
        }
        .tabViewStyle(PageTabViewStyle(indexDisplayMode: .always))
        .indexViewStyle(PageIndexViewStyle(backgroundDisplayMode: .always))
        .frame(height: 230)
    }

    // MARK: 统一搜索入口

    private var searchBar: some View {
        Button(action: { showSearch = true }) {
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