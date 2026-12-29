//
//  NowPlayingView.swift
//  OrbisClone
//
//  第三方实现引用与许可证声明（仅个人使用，不再分发）：
//  - 布局几何 / 顶部把手 / 下拉阈值（60×5 胶囊、顶距 8pt、110/190 关闭阈值、
//    封面滑动切歌的 110 / w×0.3 阈值）：参照 Coda（SPDX: GPL-3.0-only；仓库根 LICENSE 为 AGPL-3.0）
//    的 `NowPlayingPresentation.swift` / `NowPlayingArtworkSwipe.swift`
//  - 流光背景（Fluid Overlay / Light Wave / Color Dithering）：
//    BetterLyrics（https://github.com/jayfunc/BetterLyrics，GPL-3.0）`FluidBackgroundEffect.cs`，
//    其本身源自 Storyteller-Studios/Isolation 的 effect.hlsl
//
import SwiftUI
import UIKit
import AVFoundation
import AVKit
import MediaPlayer
import CoreImage
import MetalKit
import QuartzCore

// MARK: - 正在播放（Coda / Apple Music 风格：全屏流动背景 + 封面模式 / 歌词模式）

struct NowPlayingView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismissPlayerView
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var artwork: UIImage?
    @State private var lyricMode = false
    @State private var showQueue = false
    @State private var showMore = false
    /// 普通切歌时封面淡入用（0 → 1）；封面左右滑动切歌走自己的弹簧，不叠加
    @State private var artFade: Double = 1

    // 顶栏把手（iOS 16–17 下拉关闭用；iOS 18+ 交给系统 zoom 转场的交互式下拉）
    @State private var dragOffset: CGFloat = 0
    // 切歌失败提示：全屏播放页盖住了主页的 toast，这里自己显示一条玻璃横幅
    @State private var errorBanner: String?
    @State private var bannerTask: Task<Void, Never>?
    // 封面滑动切歌的「飞出 → 换歌 → 滑回」期间，跳过普通切歌的横滑淡入
    @State private var artworkSwipeSettle = false
    // 收藏星点击回弹缩放
    @State private var starPulse: CGFloat = 1

    // 进度
    @State private var barTime: Double = 0
    @State private var isScrubbing = false
    @State private var scrubTime: Double = 0
    @State private var wasPlayingBeforeScrub = false

    // 交互
    @State private var slideX: CGFloat = 0
    @State private var volume: Double = 0.5
    @State private var outputName: String = "本机扬声器"
    @State private var userScrollPauseUntil: Date = .distantPast
    @State private var resumeTask: Task<Void, Never>?

    // 歌词模式：播放中 3 秒无操作，底部控制区原地淡出（只改透明度、不动位置）；任何交互都叫回来并重新计时
    @State private var controlsCollapsed = false
    @State private var controlActivityTick = 0
    // 进度时钟最近一次写入时的系统时间：逐字高亮在两次 0.25s 时钟之间按帧插值
    @State private var clockAnchor: Date = Date()

    private var song: Song? { player.current }

    private var totalDuration: Double {
        if player.duration.isFinite && player.duration > 0 { return player.duration }
        if let d = song?.duration, d.isFinite, d > 0 { return d }
        return 0
    }

    private var shownTime: Double {
        let raw = isScrubbing ? scrubTime : barTime
        guard totalDuration > 0 else { return max(0, raw) }
        return min(max(raw, 0), totalDuration)
    }

    private var fraction: Double {
        guard totalDuration > 0 else { return 0 }
        return min(max(shownTime / totalDuration, 0), 1)
    }

    private var remainingText: String {
        guard totalDuration > 0 else { return "-0:00" }
        return "-" + Fmt.duration(max(0, totalDuration - shownTime))
    }

    /// 音质徽章：只按实际拿到的音频信息显示（母带 / 无损 / Hi-Res / 320K），拿不到就不显示
    private var qualityBadge: String? {
        let url = player.streamURL.lowercased()
        if url.contains("master") || url.contains("mwav") || url.contains("mflac") { return "母带" }
        if url.contains("hires") || url.contains("hi-res") || url.contains("24bit") { return "Hi-Res" }
        if url.contains("flac") || url.contains("lossless") || url.contains("alac") { return "无损" }
        if url.contains("br=320") || url.contains("320k") { return "320K" }
        if song?.kind == "gd" { return "320K" }
        return nil
    }

    private var isFavorite: Bool {
        guard let s = song else { return false }
        return store.isFavorite(s)
    }

    /// 歌词字号：当前行与非当前行同一字号（Apple Music 34pt Bold），非当前行只降透明度
    private static let lyricTextSize: CGFloat = 34
    /// 非当前歌词行透明度
    private static let lyricDimOpacity: Double = 0.36

    /// 当前高亮行在完整歌词数组里的下标。
    /// 制作名单行保留在时间轴里（不删数据）：这里会跳过 isCredit 行，让高亮落在最近一条可见歌词上；
    /// 下标仍是在 `player.lyrics` 完整数组中的原始下标，与显示行的 `.id` 一一对应，点行 seek 不受影响。
    private var currentLyricIndex: Int {
        let lines = player.lyrics
        guard !lines.isEmpty else { return -1 }
        let t = shownTime + 0.15
        var idx = -1
        for (i, l) in lines.enumerated() {
            if l.time <= t {
                if !l.isCredit { idx = i }
            } else { break }
        }
        // 还没唱到第一条可见歌词（开头只有制作名单 / 前奏）：让第一行正文先高亮，和 Apple Music 一样有主行
        if idx == -1 { idx = lines.firstIndex(where: { !$0.isCredit }) ?? -1 }
        return idx
    }

    /// 歌词展示行：index 是它在完整歌词数组 `player.lyrics` 里的原始下标（制作名单被隐藏后下标依然对齐），
    /// 既作为列表 id，也让高亮行（currentLyricIndex）能直接和它比较，点行 seek 用的是同一份原始行数据。
    private struct VisibleLyricItem: Identifiable {
        let index: Int
        let line: LyricLine
        var id: Int { index }
    }

    /// 歌词展示列表：只把制作名单从显示里剔除，原数组下标与时间轴数据保持不变
    private var visibleLyricItems: [VisibleLyricItem] {
        var items: [VisibleLyricItem] = []
        items.reserveCapacity(player.lyrics.count)
        for (index, line) in player.lyrics.enumerated() where !line.isCredit {
            items.append(VisibleLyricItem(index: index, line: line))
        }
        return items
    }

    // MARK: Body

    var body: some View {
        // 播放页呈现：HomeView 处 fullScreenCover + 透明背景（iOS 18+ 系统 zoom 转场自带交互式下拉关闭），
        // 等价于 Apple Music 的全屏 sheet；内容遵守安全区，背景（模糊封面 + 流光）ignoresSafeArea 铺到状态栏与底部。
        ZStack {
            PlayerBackdrop(
                artwork: artwork,
                playing: player.isPlaying,
                reduceMotion: reduceMotion
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            GeometryReader { geo in
                let plan = PhonePlayerPlan(size: geo.size)
                ZStack(alignment: .top) {
                    // 纵向结构：上方封面 / 歌词区域弹性占满，底部控制区由两种模式共享同一份实例、
                    // 固定贴底，因此切换模式时进度条 / 控制排 / 音量 / 底排位置纹丝不动。
                    VStack(spacing: 0) {
                        Group {
                            if lyricMode {
                                lyricTopArea(plan: plan)
                                    .transition(.opacity)
                            } else {
                                coverTopArea(plan: plan)
                                    .transition(.opacity)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                        bottomControls(plan: plan)
                    }
                    .padding(.horizontal, plan.horizontalInset)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                    .animation(.spring(response: 0.45, dampingFraction: 0.9), value: lyricMode)

                    if showMore {
                        moreMenuLayer(plan: plan)
                    }

                    if let errorBanner {
                        errorBannerView(errorBanner)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            }

            // 顶部把手：系统 grabber 样式 60×5 胶囊（距安全区顶 8pt，Coda `NowPlayingPresentationMetrics` 同款）
            playerHandle
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        // iOS 16–17 的顶部下拉关闭：整页跟手下移，让出主页（iOS 18+ dragOffset 恒为 0）
        .offset(y: dragOffset)
        .preferredColorScheme(.dark) // 状态栏文字保持白色
        .onReceive(player.clock.$time) { value in
            guard !isScrubbing else { return }
            if abs(value - barTime) > 0.001 {
                barTime = value
                clockAnchor = Date()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
            refreshOutput()
        }
        .onChange(of: player.current?.id) { _ in
            isScrubbing = false
            scrubTime = 0
            barTime = 0
            clockAnchor = Date()
            showMore = false
            noteActivity()
            // 封面滑动切歌自己会做「飞出 → 换歌 → 从另一侧滑回」，这里不再叠加横滑淡入
            guard !artworkSwipeSettle else { return }
            // 普通切歌（按钮 / 自动下一首）：封面横滑 + 淡入，标题同步滑入
            slideX = 30
            artFade = 0
            withAnimation(.spring(response: 0.52, dampingFraction: 0.9)) {
                slideX = 0
                artFade = 1
            }
        }
        .onChange(of: player.errorText) { value in
            guard let text = value, !text.isEmpty else { return }
            bannerTask?.cancel()
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                errorBanner = text
            }
            bannerTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_800_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) { errorBanner = nil }
            }
        }
        .onChange(of: player.isPlaying) { _ in
            // 暂停时常显控制区；恢复播放重新开始 3 秒倒计时
            noteActivity()
        }
        .onChange(of: lyricMode) { on in
            if on {
                noteActivity()
            } else {
                setControlsCollapsed(false)
            }
        }
        .onChange(of: showMore) { _ in noteActivity() }
        .onChange(of: showQueue) { _ in noteActivity() }
        .onChange(of: isScrubbing) { _ in noteActivity() }
        .onChange(of: volume) { _ in noteActivity() }
        .task(id: controlActivityTick) {
            // 歌词模式 + 正在播放 + 控制区可见 + 没有弹层：3 秒没人碰就原地淡出
            guard lyricMode, player.isPlaying, !controlsCollapsed, !showMore, !showQueue else { return }
            _ = try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            guard lyricMode, player.isPlaying, !controlsCollapsed, !showMore, !showQueue else { return }
            withAnimation(.easeInOut(duration: 0.45)) { controlsCollapsed = true }
        }
        .task(id: player.current?.cover ?? "") {
            await loadArtwork(coverString: player.current?.cover ?? "")
        }
        .onAppear {
            barTime = player.currentPlaybackTime
            clockAnchor = Date()
            volume = Double(AVAudioSession.sharedInstance().outputVolume)
            refreshOutput()
            noteActivity()
        }
        .onDisappear {
            resumeTask?.cancel()
            bannerTask?.cancel()
        }
        .sheet(isPresented: $showQueue) {
            NowPlayingQueueSheet()
                .environmentObject(player)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(.dark)
        }
    }

    // MARK: 顶部把手与下拉关闭

    /// iOS 18+ 的 zoom 转场自带交互式下拉关闭（Coda：`handleTapDismisses == false`），把手只做视觉；
    /// iOS 16–17 的 fullScreenCover 没有系统关闭手势，由把手承担下拉 / 轻点关闭（Coda 同款阈值 110 / 190）。
    @ViewBuilder
    private var playerHandle: some View {
        if #available(iOS 18.0, *) {
            handleCapsule
                .allowsHitTesting(false)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            handleCapsule
                .frame(width: 200, height: 46, alignment: .top)
                .contentShape(Rectangle())
                .gesture(handleDragGesture)
                .onTapGesture { dismissPlayerView() }
                .accessibilityElement()
                .accessibilityLabel("下拉关闭播放页")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { dismissPlayerView() }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var handleCapsule: some View {
        Capsule(style: .continuous)
            .fill(Color.white.opacity(0.52))
            .frame(width: 60, height: 5)
            .padding(.top, 8)
    }

    private var handleDragGesture: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { value in
                let dy = value.translation.height
                guard dy > 0 || dragOffset > 0 else { return }
                dragOffset = min(max(0, dy), 520)
            }
            .onEnded { value in
                let predicted = value.predictedEndTranslation.height
                if value.translation.height > 110 || predicted > 190 {
                    dismissPlayerView()
                } else {
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { dragOffset = 0 }
                }
            }
    }

    /// 切歌失败横幅（加载失败自动跳下一首时，在播放页内也能看到提示）
    private func errorBannerView(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .foregroundColor(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .liquidGlassCapsule(tint: Color.black.opacity(0.55), fillOpacity: 0.7)
        .padding(.horizontal, 28)
        .padding(.top, 30)
        .frame(maxWidth: .infinity, alignment: .center)
        .allowsHitTesting(false)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    // MARK: 安全区内的两种布局

    /// 封面模式上半区（弹性区域）：顶部弹性留白（把封面+名字整体往下推）→ 封面 → 歌名歌手；
    /// 歌手到进度条用固定间距，剩余空间全部由顶部 Spacer 吸收，因此标题↔进度不会被撑宽。
    private func coverTopArea(plan: PhonePlayerPlan) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: plan.topPadding + plan.coverTopExtra)
            bigCover(side: plan.coverSide)
            Color.clear.frame(height: PhonePlayerPlan.coverToHeader)
            bigTitleRow
            Color.clear.frame(height: plan.titleProgressGap)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// 歌词模式上半区（弹性区域）：头部（小封面+歌名+收藏+更多）+ 歌词滚动区；
    /// 底部控制区同样交给共享的 `bottomControls`，因此切模式时下方纹丝不动。
    private func lyricTopArea(plan: PhonePlayerPlan) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: plan.lyricsTopPadding)
            lyricHeaderRow
            lyricsPane(plan: plan)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// 底部固定控制区：进度条+时间 / 控制排 / 音量 / 底排 + 底部安全留白。
    /// 封面与歌词两种模式共用这同一份视图（同一实例、同一固定间距），切换模式时不发生任何位移。
    private func bottomControls(plan: PhonePlayerPlan) -> some View {
        VStack(spacing: 0) {
            progressSection
            Color.clear.frame(height: PhonePlayerPlan.progressToTransport)
            controlsRow
            Color.clear.frame(height: PhonePlayerPlan.transportToVolume)
            volumeRow
            Color.clear.frame(height: PhonePlayerPlan.volumeToFooter)
            bottomRow
            Color.clear.frame(height: plan.bottomGap)
        }
        // 歌词模式自动淡出：只改透明度，布局与位置完全不动（进度条 / 控制排 / 音量 / 底排不会跑位）
        .opacity(controlsCollapsed ? 0 : 1)
        .allowsHitTesting(!controlsCollapsed)
        .accessibilityHidden(controlsCollapsed)
        .animation(.easeInOut(duration: 0.35), value: controlsCollapsed)
    }

    // MARK: 封面加载（失败保留上一张 / 占位渐变，不崩）

    @MainActor
    private func loadArtwork(coverString: String) async {
        guard !coverString.isEmpty, let url = URL(string: coverString) else {
            withAnimation(.easeInOut(duration: 0.5)) { artwork = nil }
            return
        }
        // 同一张封面直接命中内存缓存，切歌不再闪一下占位图
        if let cached = ImageMemoryCache.shared.image(for: coverString) {
            withAnimation(.easeInOut(duration: 0.28)) { artwork = cached }
            return
        }
        let previous = artwork
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard !Task.isCancelled else { return }
            guard let img = UIImage(data: data) else {
                withAnimation(.easeInOut(duration: 0.4)) { artwork = previous }
                return
            }
            ImageMemoryCache.shared.store(img, for: coverString)
            withAnimation(.easeInOut(duration: 0.45)) { artwork = img }
        } catch {
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.4)) { artwork = previous }
        }
    }

    // MARK: 封面

    /// 大封面：Coda `NowPlayingArtworkSwipe` 同款，左右滑动切歌（左=下一首，右=上一首），轻点进歌词模式
    private func bigCover(side: CGFloat) -> some View {
        ArtworkSwipeCard(
            cardWidth: side,
            canGoPrevious: player.queue.count > 1,
            onTap: {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) { lyricMode = true }
            },
            onPrevious: { triggerArtworkSwipe { player.prev() } },
            onNext: { triggerArtworkSwipe { player.next() } }
        ) {
            coverContent(corner: 12)
                .frame(width: side, height: side)
                .shadow(
                    color: Color.black.opacity(player.isPlaying ? 0.55 : 0.3),
                    radius: player.isPlaying ? 26 : 14,
                    x: 0,
                    y: player.isPlaying ? 18 : 8
                )
                .scaleEffect(player.isPlaying ? 1.0 : 0.92)
                .animation(.spring(response: 0.45, dampingFraction: 0.75), value: player.isPlaying)
        }
        .offset(x: slideX)
        .opacity(artFade)
    }

    /// 滑动切歌已经自己做了进出场动画，通知 onChange 跳过普通切歌的横滑淡入
    private func triggerArtworkSwipe(_ action: () -> Void) {
        artworkSwipeSettle = true
        action()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            artworkSwipeSettle = false
        }
    }

    private var smallCover: some View {
        coverContent(corner: 6)
            .frame(width: 58, height: 58)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) { lyricMode = false }
            }
    }

    @ViewBuilder
    private func coverContent(corner: CGFloat) -> some View {
        ZStack {
            if let art = artwork {
                Image(uiImage: art)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(
                    colors: [Color(hex: "3a3a3e"), Color(hex: "17171a")],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: "music.note")
                    .font(.system(size: 46, weight: .ultraLight))
                    .foregroundColor(.white.opacity(0.5))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.6)
        )
        .animation(.easeInOut(duration: 0.32), value: artwork.map { ObjectIdentifier($0) })
    }

    // MARK: 标题（左对齐 + 星标 + 更多）

    private var titleColumn: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(song?.name ?? "未在播放")
                .font(.system(size: lyricMode ? 19 : 22, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            Text(song?.artist ?? "")
                .font(.system(size: lyricMode ? 15 : 17))
                .foregroundColor(.white.opacity(0.60))
                .lineLimit(1)
                .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .offset(x: slideX)
        .opacity(slideX == 0 ? 1 : 0.02)
    }

    private var bigTitleRow: some View {
        HStack(alignment: .center, spacing: 8) {
            titleColumn
            starButton
            moreMenu
        }
        .frame(minHeight: PhonePlayerPlan.headerHeight)
    }

    private var lyricHeaderRow: some View {
        HStack(alignment: .center, spacing: 12) {
            smallCover
            titleColumn
            starButton
            moreMenu
        }
        .padding(.bottom, 10)
    }

    private var starButton: some View {
        Button(action: {
            noteActivity()
            guard let s = song else { return }
            store.toggleFavorite(s)
            // 点击回弹：先放大到 1.28 再 spring 回到 1
            starPulse = 1.28
            withAnimation(.spring(response: 0.34, dampingFraction: 0.42)) {
                starPulse = 1
            }
        }) {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .font(.system(size: 21, weight: .regular))
                .foregroundColor(.white)
                .scaleEffect(starPulse)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")
    }

    private var moreMenu: some View {
        Button(action: {
            noteActivity()
            withAnimation(.spring(response: 0.36, dampingFraction: 0.72)) {
                showMore.toggle()
            }
        }) {
            Image(systemName: "ellipsis")
                .font(.system(size: 21, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("更多")
    }

    // MARK: 更多菜单（玻璃质感弹出，弹性曲线）

    private func moreMenuLayer(plan: PhonePlayerPlan) -> some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.002)
                .frame(width: plan.size.width, height: plan.size.height)
                .contentShape(Rectangle())
                .onTapGesture { closeMoreMenu() }

            glassMenu
                .padding(.trailing, plan.horizontalInset)
                .padding(.top, moreMenuTop(plan))
                .transition(.scale(scale: 0.86, anchor: .topTrailing).combined(with: .opacity))
        }
    }

    private func moreMenuTop(_ plan: PhonePlayerPlan) -> CGFloat {
        if lyricMode {
            // 歌词模式头部 = 58pt 小封面 + 10pt 底距
            return plan.lyricsTopPadding + 68 + 10
        }
        return plan.topPadding + plan.coverSide + PhonePlayerPlan.coverToHeader + 44
    }

    private var glassMenu: some View {
        VStack(spacing: 2) {
            glassMenuRow(
                title: isFavorite ? "取消收藏" : "收藏",
                symbol: isFavorite ? "star.slash" : "star"
            ) {
                if let s = song { store.toggleFavorite(s) }
            }
            glassMenuRow(title: "下一首播放", symbol: "text.line.first.and.arrowtriangle.forward") {
                if let s = song { player.playNext(s) }
            }
            glassMenuRow(title: "播放列表", symbol: "list.bullet") {
                showQueue = true
            }
        }
        .padding(6)
        .frame(width: 214, alignment: .leading)
        // iOS 26 走系统原生 Liquid Glass（glassEffect），旧系统走项目统一的超薄材质降级
        .liquidGlassCard(
            corner: 22,
            tint: Color.black.opacity(0.30),
            fillOpacity: 0.62,
            depth: 1.0
        )
        .environment(\.colorScheme, .dark)
    }

    private func glassMenuRow(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: {
            closeMoreMenu()
            DispatchQueue.main.async(execute: action)
        }) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                Spacer(minLength: 0)
            }
            .foregroundColor(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
    }

    private func closeMoreMenu() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
            showMore = false
        }
    }

    // MARK: 歌词

    private func lyricRow(index: Int, line: LyricLine) -> some View {
        let active = index == currentLyricIndex
        return VStack(alignment: .leading, spacing: active ? 6 : 4) {
            lyricLineText(line: line, active: active)

            if !line.translation.isEmpty {
                Text(line.translation)
                    .font(.system(size: active ? 18 : 16, weight: .semibold))
                    .foregroundColor(Color.white.opacity(active ? 0.62 : 0.30))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { seekToLyric(line) }
        .animation(.easeInOut(duration: 0.25), value: active)
    }

    /// 歌词正文：普通行整行显示；当前行带逐字时间轴（网易云 YRC / AMLL TTML）走卡拉 OK 逐字高亮。
    /// 当前行与非当前行同字号 34pt Bold（照 Apple Music），非当前行只降透明度到 0.36。
    @ViewBuilder
    private func lyricLineText(line: LyricLine, active: Bool) -> some View {
        if active && !line.words.isEmpty {
            KaraokeLyricText(
                words: line.words,
                size: Self.lyricTextSize,
                weight: .bold,
                playing: player.isPlaying && !isScrubbing,
                baseTime: shownTime,
                anchor: clockAnchor
            )
        } else {
            Text(line.text)
                .font(.system(size: Self.lyricTextSize, weight: .bold))
                .foregroundColor(Color.white.opacity(active ? 1.0 : Self.lyricDimOpacity))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 点歌词：seek 到该行时间并继续播放，同时暂停自动滚动 3 秒
    private func seekToLyric(_ line: LyricLine) {
        // 控制区藏起来时第一次点歌词只把控制区叫回来（Apple Music 同款），不跳进度
        if controlsCollapsed {
            noteActivity()
            return
        }
        noteActivity()
        let target = max(0, line.time)
        guard target.isFinite else { return }
        isScrubbing = false
        if player.isPlaying {
            player.seek(target)
        } else {
            player.seek(target, resume: true)
            player.toggle()
        }
        barTime = target
        clockAnchor = Date()
        userScrollPauseUntil = Date().addingTimeInterval(3)
    }

    /// 任意交互：底部控制区立刻恢复显示（如果在淡出状态），并重新开始 3 秒自动淡出倒计时
    private func noteActivity() {
        controlActivityTick &+= 1
        if controlsCollapsed {
            withAnimation(.easeInOut(duration: 0.3)) { controlsCollapsed = false }
        }
    }

    private func setControlsCollapsed(_ collapsed: Bool) {
        guard controlsCollapsed != collapsed else { return }
        withAnimation(.easeInOut(duration: 0.3)) { controlsCollapsed = collapsed }
    }

    /// 歌词行距（Apple Music 实测行中心距约 67.7pt：34pt 字行高约 40.8 + 27 = 67.8）
    private static let lyricRowSpacing: CGFloat = 27
    /// 估算行高：用于换算滚动锚点，让当前行中心落在安全区垂直中线
    private static let lyricRowEstimate: CGFloat = 41

    /// 把当前行居中到安全区垂直中线所需的滚动锚点与上下留白。
    /// 设 pane 顶距安全区顶为 paneTop、高为 paneH，目标行中心在 pane 内 y = safeH/2 - paneTop。
    /// scrollTo(anchor: y) 会把行内 y 比例点放到滚动视口同一比例处：行中心落点 = y*paneH + (0.5 - y)*rowH，
    /// 令其等于目标即得 y = (C - rowH/2)/(paneH - rowH)；再取 topPad = y*(paneH-rowH)、bottomPad = (1-y)*(paneH-rowH)，
    /// 保证第一行和最后一行都能滚到中线。safeH 即播放页安全区高度，控件区高度取 PhonePlayerPlan 的固定块。
    private func lyricScrollAnchor(paneH: CGFloat, paneTop: CGFloat, safeH: CGFloat) -> (anchor: CGFloat, topPad: CGFloat, bottomPad: CGFloat) {
        let rowH = Self.lyricRowEstimate
        let travel = max(paneH - rowH, 1)
        let targetCenter = safeH / 2 - paneTop
        let topPad = min(max(targetCenter - rowH / 2, 0), travel)
        let anchor = min(max(topPad / travel, 0), 1)
        let bottomPad = max(travel - topPad, 0)
        return (anchor, topPad, bottomPad)
    }

    private func lyricsPane(plan: PhonePlayerPlan) -> some View {
        let safeH = max(plan.size.height, 1)
        let controlsH = PhonePlayerPlan.progressHeight + PhonePlayerPlan.progressToTransport
            + PhonePlayerPlan.transportHeight + PhonePlayerPlan.transportToVolume
            + PhonePlayerPlan.volumeHeight + PhonePlayerPlan.volumeToFooter
            + PhonePlayerPlan.footerHeight + plan.bottomGap
        return GeometryReader { geo in
            let paneH = max(geo.size.height, 1)
            // 安全区总高 = 顶部留白 + 头部 + 歌词区 + 底部控制区，由此反推歌词区顶部在安全区里的 y
            let paneTop = max(safeH - paneH - controlsH, 0)
            let metrics = lyricScrollAnchor(paneH: paneH, paneTop: paneTop, safeH: safeH)
            let rowAnchor = UnitPoint(x: 0.5, y: metrics.anchor)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    if visibleLyricItems.isEmpty {
                        Text("暂无歌词")
                            .font(.system(size: 16))
                            .foregroundColor(.white.opacity(0.4))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 40)
                    } else {
                        // 只展示非制作名单行；.id 沿用完整歌词数组里的原始下标，高亮 / 滚动 / 点击 seek 全部对得上
                        LazyVStack(alignment: .leading, spacing: Self.lyricRowSpacing) {
                            ForEach(visibleLyricItems) { item in
                                lyricRow(index: item.index, line: item.line)
                                    .id(item.index)
                            }
                        }
                        .padding(.top, metrics.topPad)
                        .padding(.bottom, metrics.bottomPad)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.14),
                            .init(color: .black, location: 0.86),
                            .init(color: .clear, location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { _ in
                            userScrollPauseUntil = Date().addingTimeInterval(3)
                            noteActivity()
                            scheduleResume(proxy, anchor: rowAnchor)
                        }
                )
                // 轻点歌词区（没点在某一行上）：只负责把自动淡出的控制区叫回来 / 重新计时
                .simultaneousGesture(
                    TapGesture().onEnded { noteActivity() }
                )
                .onAppear {
                    // 首次进入歌词模式：当前行直接落在安全区中线，不做动画
                    let idx = currentLyricIndex
                    guard idx >= 0 else { return }
                    DispatchQueue.main.async {
                        proxy.scrollTo(idx, anchor: rowAnchor)
                    }
                }
                .onChange(of: currentLyricIndex) { idx in
                    guard idx >= 0, Date() >= userScrollPauseUntil else { return }
                    withAnimation(.easeInOut(duration: 0.45)) {
                        proxy.scrollTo(idx, anchor: rowAnchor)
                    }
                }
                .onChange(of: player.lyrics.count) { _ in
                    let idx = currentLyricIndex
                    guard idx >= 0 else { return }
                    DispatchQueue.main.async {
                        withAnimation(.easeInOut(duration: 0.45)) {
                            proxy.scrollTo(idx, anchor: rowAnchor)
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
        // 转场统一交给外层 topArea 的 .opacity，避免歌词区自带 offset 与外层叠加产生重影
    }

    private func scheduleResume(_ proxy: ScrollViewProxy, anchor: UnitPoint) {
        resumeTask?.cancel()
        resumeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            let idx = currentLyricIndex
            guard idx >= 0 else { return }
            withAnimation(.easeInOut(duration: 0.45)) {
                proxy.scrollTo(idx, anchor: anchor)
            }
        }
    }

    // MARK: 进度条

    private var progressSection: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .top) {
                NowPlayingBar(
                    fraction: fraction,
                    isScrubbing: isScrubbing,
                    smooth: player.isPlaying && !isScrubbing,
                    onChanged: { ratio in
                        noteActivity()
                        if !isScrubbing {
                            wasPlayingBeforeScrub = player.isPlaying
                            isScrubbing = true
                        }
                        scrubTime = ratio * max(totalDuration, 0.01)
                    },
                    onEnded: { ratio in
                        noteActivity()
                        let target = ratio * max(totalDuration, 0.01)
                        scrubTime = target
                        barTime = target
                        clockAnchor = Date()
                        isScrubbing = false
                        player.seek(target, resume: wasPlayingBeforeScrub)
                    }
                )

                if isScrubbing {
                    Text(Fmt.duration(scrubTime))
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundColor(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous).fill(Color.white.opacity(0.18))
                        )
                        .offset(y: -24)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 22)

            ZStack {
                HStack(spacing: 0) {
                    Text(Fmt.duration(shownTime))
                    Spacer(minLength: 8)
                    Text(remainingText)
                }
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundColor(.white.opacity(0.62))

                if let badge = qualityBadge {
                    HStack(spacing: 4) {
                        Image(systemName: "waveform")
                            .font(.system(size: 10, weight: .semibold))
                        Text(badge)
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundColor(.white.opacity(0.80))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .overlay(
                        Capsule(style: .continuous)
                            .stroke(Color.white.opacity(0.30), lineWidth: 0.9)
                    )
                }
            }
        }
        .frame(minHeight: PhonePlayerPlan.progressHeight)
    }

    // MARK: 控制排（随机 / 上一首 / 播放暂停 / 下一首 / 循环）

    private var controlsRow: some View {
        HStack(spacing: 0) {
            iconButton(symbol: "shuffle", size: 20, active: player.playMode == 2, enabled: song != nil) {
                player.toggleShuffle()
            }
            iconButton(symbol: "backward.fill", size: 28, active: true, enabled: song != nil) {
                player.prev()
            }
            playPauseButton
            iconButton(symbol: "forward.fill", size: 28, active: true, enabled: song != nil) {
                player.next()
            }
            iconButton(
                symbol: player.playMode == 1 ? "repeat.1" : "repeat",
                size: 20,
                active: player.playMode == 1,
                enabled: song != nil
            ) {
                player.toggleRepeatOne()
            }
        }
        .frame(height: 72)
    }

    private func iconButton(
        symbol: String,
        size: CGFloat,
        active: Bool,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: {
            noteActivity()
            action()
        }) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundColor(active ? Color.white : Color.white.opacity(0.38))
                .frame(maxWidth: .infinity)
                .frame(height: 72)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(!enabled)
        .frame(maxWidth: .infinity)
    }

    private var playPauseButton: some View {
        Button(action: {
            noteActivity()
            player.toggle()
        }) {
            Group {
                if player.loading {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                        .scaleEffect(1.15)
                } else {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 46, weight: .semibold))
                        .foregroundColor(.white)
                        .offset(x: player.isPlaying ? 0 : 2)
                        .modifier(SymbolReplaceModifier())
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 72)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(song == nil)
        .frame(maxWidth: .infinity)
    }

    // MARK: 音量

    private var volumeRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white.opacity(0.55))

            VolumeSlider(value: $volume)
                .frame(height: 20)

            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white.opacity(0.72))
        }
        .background(
            SystemVolumeWriter(volume: volume)
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .allowsHitTesting(false)
        )
    }

    // MARK: 底排（输出设备 / 歌词 / 播放列表）

    private var bottomRow: some View {
        HStack(spacing: 0) {
            HStack(spacing: 7) {
                RoutePicker()
                    .frame(width: 28, height: 26)
                Text(outputName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white.opacity(0.7))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: {
                noteActivity()
                withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) {
                    lyricMode.toggle()
                }
            }) {
                Image(systemName: lyricMode ? "quote.bubble.fill" : "quote.bubble")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(lyricMode ? Color.white : Color.white.opacity(0.7))
                    .frame(width: 46, height: 40)
                    // 只给当前模式按钮（歌词）加激活底：Apple Music 同款浅色圆角方块；播放列表按钮保持无底
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(Color.white.opacity(lyricMode ? 0.17 : 0))
                    )
                    .animation(.easeInOut(duration: 0.2), value: lyricMode)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("歌词")

            Button(action: { showQueue = true }) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(.white.opacity(0.7))
                    .frame(width: 46, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("播放列表")
        }
        .frame(height: 46)
    }

    // MARK: 工具

    private func refreshOutput() {
        let outs = AVAudioSession.sharedInstance().currentRoute.outputs
        if let first = outs.first {
            outputName = first.portName
        } else {
            outputName = "本机扬声器"
        }
    }
}

// MARK: - 逐字高亮歌词行（Apple Music 卡拉 OK 样式）

/// 当前行的逐字高亮：已唱的字 100% 白，正在唱的字随进度从 36% 渐亮到 100%，未唱的字保持 36%（与非当前行同透明度）。
/// 播放进度时钟 0.25s 才跳一次，这里用 TimelineView 在两次时钟之间按帧线性插值（最多向前补 0.35s），
/// 逐字点亮是连续渐变而不是一格一格跳；暂停 / 拖动进度条时停表，直接按 baseTime 静态渲染。
private struct KaraokeLyricText: View {
    let words: [LyricWord]
    let size: CGFloat
    let weight: Font.Weight
    let playing: Bool
    /// 最近一次进度时钟（秒）
    let baseTime: Double
    /// baseTime 写入时的系统时间
    let anchor: Date

    private static let unsung: Double = 0.36
    private static let sung: Double = 1.0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !playing)) { context in
            line(at: time(at: context.date))
                .font(.system(size: size, weight: weight))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func time(at date: Date) -> Double {
        guard playing else { return baseTime }
        let dt = date.timeIntervalSince(anchor)
        return baseTime + min(max(dt, 0), 0.35)
    }

    private func line(at t: Double) -> Text {
        var out = Text(verbatim: "")
        for w in words {
            out = out + Text(w.text).foregroundColor(Color.white.opacity(alpha(w, at: t)))
        }
        return out
    }

    private func alpha(_ w: LyricWord, at t: Double) -> Double {
        let span = w.end - w.start
        if t <= w.start { return Self.unsung }
        if t >= w.end || span <= 0.001 { return Self.sung }
        let p = min(max((t - w.start) / span, 0), 1)
        return Self.unsung + (Self.sung - Self.unsung) * p
    }
}

// MARK: - 播放页氛围背景（模糊封面铺满 + 流光 + 30% 黑遮罩）

/// 参照 Apple Music 正在播放页的底层做法，分三层：
/// ① 底层：从封面采样提取主色（32×32 小位图统计，纯 CPU 取色、不渲染背景），生成「上亮下深」的纵向渐变，决定整屏色相；
/// ② 叠加：同一张封面放大铺满、重模糊（80）+ 略提亮（+0.10）+ 提饱和（×1.5），以 40% 透明度叠在渐变上，
///    保留封面的明暗纹理和暖色氛围（单靠旧版「降饱和模糊封面」会发灰，所以主色由渐变来定）；
/// ③ 再叠缓慢漂移的柔光（softLight 混合，不动色相）与 5% 黑遮罩保证文字可读。
/// 切歌时模糊封面交叉淡入，主色渐变同步 0.62s 过渡到新封面的色相（旧图始终垫在底下，不露黑底）。
private struct PlayerBackdrop: View {
    let artwork: UIImage?
    let playing: Bool
    let reduceMotion: Bool

    /// 上一张封面：交叉淡入期间垫在下面，保证过渡不闪黑
    @State private var previousArtwork: UIImage?
    /// 当前已经呈现过的封面（用来在切歌时把上一张挪到垫底层）
    @State private var shownArtwork: UIImage?
    /// 新图淡入进度 0 → 1
    @State private var fadeIn: Double = 1
    /// 柔光漂移相位（0 → 1 循环）
    @State private var phase: CGFloat = 0
    /// 封面主色纵向渐变的两端：上部亮部色、下部深色（无封面时退回中性深灰）
    @State private var gradientTop: Color = Color(hex: "2b2b2f")
    @State private var gradientBottom: Color = Color(hex: "131315")

    private var currentID: ObjectIdentifier? { artwork.map { ObjectIdentifier($0) } }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                // ① 封面主色纵向渐变：整屏底色不再是发灰的模糊图，而是当前封面的暖色主调（上亮下深）
                LinearGradient(
                    colors: [gradientTop, gradientBottom],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // ② 模糊封面 40% 透明度叠在渐变上（切歌交叉淡入）
                ZStack {
                    if let prev = previousArtwork {
                        coverLayer(prev, size: size)
                    }
                    coverLayer(artwork, size: size)
                        .opacity(previousArtwork == nil ? 1 : fadeIn)
                }
                .opacity(0.40)

                fluidLight(size: size)

                // 5% 黑色遮罩：几乎全透，只在封面高亮区（白衣 / 浅黄门）给白色状态栏与控件留一点对比兜底
                Color.black.opacity(0.05)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .onAppear {
            shownArtwork = artwork
            applyPalette(for: artwork, animated: false)
            startFluidLoop()
        }
        .onChange(of: currentID) { _ in
            // 旧图挪到底层，新图从 0 淡入；结束后释放旧图
            previousArtwork = shownArtwork
            shownArtwork = artwork
            fadeIn = 0
            withAnimation(.easeInOut(duration: 0.62)) {
                fadeIn = 1
            }
            applyPalette(for: artwork, animated: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.68) {
                previousArtwork = nil
            }
            startFluidLoop()
        }
        .onChange(of: playing) { _ in startFluidLoop() }
        .onChange(of: reduceMotion) { _ in startFluidLoop() }
    }

    /// 单层：封面铺满 → 重模糊 → 略提亮 + 提饱和保住封面色相与明暗纹理（叠在渐变上的 40% 层）
    @ViewBuilder
    private func coverLayer(_ image: UIImage?, size: CGSize) -> some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .blur(radius: 80, opaque: true)
                    .brightness(0.10)   // 模糊后整体略提亮，延续封面的亮部
                    .saturation(1.5)    // 保住封面暖色，叠在暖金棕渐变上不发灰
                    .scaleEffect(1.18) // 模糊后四周留出余量，避免边缘发灰
            } else {
                LinearGradient(
                    colors: [Color(hex: "2b2b2f"), Color(hex: "131315")],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    // MARK: 封面主色 → 纵向渐变

    /// 更新主色渐变：切歌时与模糊封面同一时长（0.62s）淡入新色相
    private func applyPalette(for image: UIImage?, animated: Bool) {
        let top: Color
        let bottom: Color
        if let image, let base = Self.dominantHSB(from: image) {
            // 以封面主色为基准做 HSV 拉伸：上部提饱和提亮成「亮部色」，下部压暗成「深色」，色相保持不变
            top = Color(
                hue: Double(base.hue),
                saturation: Double(min(base.saturation * 1.50, 1)),
                brightness: Double(min(base.brightness * 1.55, 1))
            )
            bottom = Color(
                hue: Double(base.hue),
                saturation: Double(min(base.saturation * 1.43, 1)),
                brightness: Double(max(base.brightness * 0.70, 0))
            )
        } else {
            top = Color(hex: "2b2b2f")
            bottom = Color(hex: "131315")
        }
        if animated {
            withAnimation(.easeInOut(duration: 0.62)) {
                gradientTop = top
                gradientBottom = bottom
            }
        } else {
            gradientTop = top
            gradientBottom = bottom
        }
    }

    /// 提取封面主色：把封面缩到 32×32 小位图逐像素统计（纯内存位图，不渲染到屏幕）。
    /// 只统计「有颜色且亮度适中」的像素（v ∈ (0.18, 0.98)、s > 0.18），权重 = 饱和度 × 亮度靠近 0.6 的程度，
    /// 因此大面积灰墙 / 白衣 / 黑车不会抢走主色，暖黄卷帘门这类高饱和中间调成为主色；没有合格像素时退回全图平均色。
    private static func dominantHSB(from image: UIImage) -> (hue: CGFloat, saturation: CGFloat, brightness: CGFloat)? {
        guard let cg = image.cgImage else { return nil }
        let sample = 32
        var pixels = [UInt8](repeating: 0, count: sample * sample * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(
                data: buffer.baseAddress,
                width: sample,
                height: sample,
                bitsPerComponent: 8,
                bytesPerRow: sample * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: sample, height: sample))
            return true
        }
        guard drawn else { return nil }

        var sumR = 0.0, sumG = 0.0, sumB = 0.0, totalW = 0.0
        var allR = 0.0, allG = 0.0, allB = 0.0, allCount = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255.0
            let g = Double(pixels[i + 1]) / 255.0
            let b = Double(pixels[i + 2]) / 255.0
            allR += r; allG += g; allB += b; allCount += 1
            let maxC = max(r, g, b)
            let minC = min(r, g, b)
            guard maxC > 0 else { continue }
            let sat = (maxC - minC) / maxC
            let val = maxC
            guard val > 0.18, val < 0.98, sat > 0.18 else { continue }
            let w = sat * (1 - abs(val - 0.6) * 0.6)
            sumR += r * w; sumG += g * w; sumB += b * w; totalW += w
        }

        var r = 0.0, g = 0.0, b = 0.0
        if totalW > 0.0001 {
            r = sumR / totalW; g = sumG / totalW; b = sumB / totalW
        } else if allCount > 0 {
            r = allR / allCount; g = allG / allCount; b = allB / allCount
        } else {
            return nil
        }
        let maxC = max(r, g, b)
        let minC = min(r, g, b)
        guard maxC > 0.001 else { return nil }
        let sat = (maxC - minC) / maxC
        let delta = maxC - minC
        var hue = 0.0
        if delta > 0.0001 {
            if maxC == r {
                hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6) / 6
            } else if maxC == g {
                hue = ((b - r) / delta + 2) / 6
            } else {
                hue = ((r - g) / delta + 4) / 6
            }
            if hue < 0 { hue += 1 }
        }
        return (CGFloat(hue), CGFloat(sat), CGFloat(maxC))
    }

    /// 流光：两团超低透明度柔光缓慢对向漂移，softLight 混合只提亮不改色相
    @ViewBuilder
    private func fluidLight(size: CGSize) -> some View {
        let span = max(size.width, size.height)
        let drift = reduceMotion ? 0 : phase
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color.white.opacity(0.20), Color.white.opacity(0.02), .clear],
                        center: .center,
                        startRadius: 0,
                        endRadius: span * 0.42
                    )
                )
                .frame(width: span * 0.9, height: span * 0.9)
                .blur(radius: 50)
                .offset(
                    x: -size.width * 0.18 + CGFloat(sin(drift * .pi * 2)) * 34,
                    y: -size.height * 0.22 + CGFloat(cos(drift * .pi * 2)) * 42
                )

            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color.white.opacity(0.16), Color.white.opacity(0.015), .clear],
                        center: .center,
                        startRadius: 0,
                        endRadius: span * 0.36
                    )
                )
                .frame(width: span * 0.8, height: span * 0.8)
                .blur(radius: 46)
                .offset(
                    x: size.width * 0.22 - CGFloat(sin(drift * .pi * 2 + 0.9)) * 30,
                    y: size.height * 0.26 - CGFloat(cos(drift * .pi * 2 + 0.9)) * 38
                )
        }
        .blendMode(.softLight)
        .allowsHitTesting(false)
    }

    private func startFluidLoop() {
        guard playing, !reduceMotion else {
            phase = 0
            return
        }
        phase = 0
        withAnimation(.linear(duration: 22).repeatForever(autoreverses: false)) {
            phase = 1
        }
    }
}

// MARK: - 播放页纵向版面（按屏宽 / 屏高等比求解，不写死像素）

/// 参照 Apple Music 正在播放页与 Coda `NowPlayingPresentationMetrics` / `NowPlayingSplitColumnPlan` 的求解方式：
/// 先按基准行高算出固定块总高，再让「屏宽 82%」的封面优先成立（只在极小屏才按剩余高度收缩），
/// 保证内容永不溢出安全区；剩余空间交给 Spacer 弹性分配，因此换机型不会出现大段空白或把控件挤出屏幕。
private struct PhonePlayerPlan {
    let size: CGSize
    let horizontalInset: CGFloat
    let topPadding: CGFloat
    let coverSide: CGFloat
    let bottomGap: CGFloat
    let lyricsTopPadding: CGFloat
    /// 封面模式：封面上方额外下移量（把封面+名字整体往下推一点）
    let coverTopExtra: CGFloat
    /// 封面模式：歌手名 → 进度条之间的固定舒适间距（不再被 Spacer 弹性撑宽）
    let titleProgressGap: CGFloat

    // 基准行高（iPhone 竖屏，来自 Apple Music 附图比例）
    static let headerHeight: CGFloat = 52
    static let progressHeight: CGFloat = 52
    static let transportHeight: CGFloat = 72
    static let volumeHeight: CGFloat = 26
    static let footerHeight: CGFloat = 46

    // 基准间距（Spacer 的 minLength；有富余空间时由 Spacer 均分）
    static let coverToHeader: CGFloat = 28
    static let titleToProgress: CGFloat = 12
    static let progressToTransport: CGFloat = 14
    static let transportToVolume: CGFloat = 18
    static let volumeToFooter: CGFloat = 20

    /// 固定块总高（不含 Spacer 弹性增量）
    static let fixedBlocks: CGFloat = coverToHeader + headerHeight + titleToProgress
        + progressHeight + progressToTransport + transportHeight
        + transportToVolume + volumeHeight + volumeToFooter + footerHeight

    init(size: CGSize) {
        let w = max(size.width, 1)
        let h = max(size.height, 1)
        self.size = size

        // Apple Music 附图左右留白 32pt（393pt 宽）
        horizontalInset = min(32, max(20, w * 0.08))
        // 顶部留白：82% 封面后封面底仍落在 Apple Music 的 398pt 附近，顶部仍需避开 5pt 把手
        topPadding = min(34, max(18, h * 0.03))
        // 底排距底部安全区至少 24pt
        bottomGap = max(24, min(34, h * 0.038))
        // 歌词模式头部（小封面 58 + 标题）顶距 28~34pt，避开顶部把手
        lyricsTopPadding = max(28, min(42, h * 0.04))

        let widthLimit = w * 0.82
        let heightLimit = h - topPadding - bottomGap - Self.fixedBlocks - 12
        coverSide = max(120, min(widthLimit, heightLimit))

        // 底部固定控制区总高（进度行 + 控制排 + 音量 + 底排及它们之间的固定间距，不含 bottomGap）
        let bottomControlsHeight = Self.progressHeight + Self.progressToTransport
            + Self.transportHeight + Self.transportToVolume
            + Self.volumeHeight + Self.volumeToFooter + Self.footerHeight

        // 封面尺寸确定后，封面上方留白与「歌手→进度」间距共同分配剩余纵向空间 R（守恒：topExtra + gap = R）。
        // 大屏 R 较充裕：只给歌手→进度留 44pt 固定舒适间距，其余全部移到封面上方，
        // 于是封面+名字整体适度下移、名字到进度条不再被撑成大段空白，而底部控制区位置保持不变。
        let remaining = h - topPadding - bottomGap - coverSide
            - Self.coverToHeader - Self.headerHeight - bottomControlsHeight
        let gapIdeal: CGFloat = 44
        let gap = max(Self.titleToProgress, min(gapIdeal, remaining))
        titleProgressGap = gap
        coverTopExtra = max(0, remaining - gap)
    }
}

private struct NowPlayingBar: View {
    let fraction: Double
    let isScrubbing: Bool
    let smooth: Bool
    let onChanged: (Double) -> Void
    let onEnded: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let ratio = CGFloat(min(max(fraction, 0), 1))
            // Apple Music 同款粗条：常态 6pt，拖动时加粗到 10pt，无圆点滑块
            let trackHeight: CGFloat = isScrubbing ? 10 : 6
            // 已播放条最短也画成一小段圆角胶囊（2 倍条高），进度很小时不会缩成一个「小圆点」
            let fillWidth = ratio > 0.0005 ? min(width, max(width * ratio, trackHeight * 2)) : 0

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.30))
                    .frame(width: width, height: trackHeight)
                Capsule(style: .continuous)
                    .fill(Color.white)
                    .frame(width: fillWidth, height: trackHeight)
            }
            .frame(width: width, height: geo.size.height, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let x = min(max(value.location.x, 0), width)
                        onChanged(Double(x / width))
                    }
                    .onEnded { value in
                        let x = min(max(value.location.x, 0), width)
                        onEnded(Double(x / width))
                    }
            )
            .animation(.easeOut(duration: 0.16), value: isScrubbing)
            .animation(fillAnimation, value: fraction)
        }
        .frame(height: 22)
    }

    private var fillAnimation: Animation? {
        if isScrubbing { return nil }
        return smooth ? .linear(duration: 0.5) : nil
    }
}

// MARK: - 音量条

private struct VolumeSlider: View {
    @Binding var value: Double

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let ratio = CGFloat(min(max(value, 0), 1))
            // 与进度条同一套风格：6pt 圆角粗条、轨道白 30%、已填充纯白、同样最短一小段胶囊
            let trackHeight: CGFloat = 6
            let fillWidth = ratio > 0.0005 ? min(width, max(width * ratio, trackHeight * 2)) : 0

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.30))
                    .frame(width: width, height: trackHeight)
                Capsule(style: .continuous)
                    .fill(Color.white)
                    .frame(width: fillWidth, height: trackHeight)
            }
            .frame(width: width, height: geo.size.height, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        value = Double(min(max(v.location.x, 0), width) / width)
                    }
            )
        }
        .frame(height: 20)
    }
}

// MARK: - 系统音量写入（隐藏 MPVolumeView）

private struct SystemVolumeWriter: UIViewRepresentable {
    let volume: Double

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        view.showsRouteButton = false
        view.showsVolumeSlider = true
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        guard let slider = uiView.subviews.compactMap({ $0 as? UISlider }).first else { return }
        let target = Float(min(max(volume, 0), 1))
        if abs(slider.value - target) > 0.008 {
            slider.setValue(target, animated: false)
        }
    }
}

// MARK: - AirPlay / 输出设备按钮

private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = UIColor.white.withAlphaComponent(0.75)
        view.activeTintColor = UIColor.white
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = UIColor.white.withAlphaComponent(0.75)
        uiView.activeTintColor = UIColor.white
    }
}

// MARK: - 按下缩放

struct PressScaleStyle: ButtonStyle {
    var scale: CGFloat = 0.92

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(.spring(response: 0.26, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

// MARK: - 播放暂停图标替换动画

private struct SymbolReplaceModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.contentTransition(.symbolEffect(.replace))
        } else {
            content
        }
    }
}

// MARK: - 播放队列

private struct NowPlayingQueueSheet: View {
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color(hex: "141416").ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("播放列表")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(.white)
                        Text("\(player.queue.count) 首歌曲")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.5))
                    }
                    Spacer()
                    Button(action: { dismiss() }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white.opacity(0.85))
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                .padding(.top, 22)
                .padding(.bottom, 10)

                if player.queue.isEmpty {
                    Spacer()
                    Text("播放队列为空")
                        .font(.system(size: 14))
                        .foregroundColor(.white.opacity(0.45))
                    Spacer()
                } else {
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 4) {
                            ForEach(player.queue.indices, id: \.self) { idx in
                                queueRow(index: idx, song: player.queue[idx])
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 24)
                    }
                }
            }
        }
    }

    private func queueRow(index: Int, song: Song) -> some View {
        let isCurrent = player.queue.indices.contains(player.queueIndex) && player.queueIndex == index
        return Button(action: { player.playQueueItem(at: index) }) {
            HStack(spacing: 12) {
                Poster(url: song.cover, corner: 8)
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(song.name)
                        .font(.system(size: 14, weight: isCurrent ? .semibold : .regular))
                        .foregroundColor(isCurrent ? Color.white : Color.white.opacity(0.86))
                        .lineLimit(1)
                    Text(song.artist)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.48))
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if isCurrent {
                    Image(systemName: player.isPlaying ? "waveform" : "speaker.wave.2.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 22)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isCurrent ? Color.white.opacity(0.1) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 透明 sheet 背景（让播放页的流动背景一路透到状态栏）

extension View {
    @ViewBuilder
    func orbisClearSheetBackground() -> some View {
        if #available(iOS 16.4, *) {
            self.presentationBackground(Color.clear)
        } else {
            self
        }
    }
}

// MARK: - 封面滑动切歌卡片（Coda `NowPlayingArtworkSwipe` 同款）

/// 大封面左右滑动切歌：左滑下一首、右滑上一首；轻点进歌词模式。
/// 手势用 UIKit 识别器而不是 SwiftUI DragGesture：只有以横向为主的拖动才会开始，
/// 竖向滑动仍交给页面；拖动时卡片跟手缩小淡出，飞出后新封面从另一侧弹簧滑入。
private struct ArtworkSwipeCard<Content: View>: View {
    let cardWidth: CGFloat
    let canGoPrevious: Bool
    let onTap: () -> Void
    let onPrevious: () -> Void
    let onNext: () -> Void
    @ViewBuilder let content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGFloat = 0
    @State private var isSettling = false

    var body: some View {
        content()
            .overlay {
                ArtworkSwipeGestureSurface(
                    isEnabled: !isSettling,
                    onTap: onTap,
                    onChanged: dragChanged,
                    onEnded: dragEnded
                )
                .accessibilityHidden(true)
            }
            .scaleEffect(1 - min(0.06, abs(offset) / max(cardWidth, 1) * 0.08))
            .opacity(Double(max(0, 1 - abs(offset) / max(cardWidth * 1.15, 1))))
            .offset(x: offset)
    }

    private var travel: CGFloat { cardWidth + 80 }

    private func dragChanged(_ dx: CGFloat) {
        guard !isSettling else { return }
        // 没有上一首时向右拖像滚动到边缘一样加阻尼
        offset = dx > 0 && !canGoPrevious ? dx * 0.3 : dx
    }

    private func dragEnded(_ dx: CGFloat, _ vx: CGFloat) {
        guard !isSettling else { return }
        let projected = dx + vx * 0.2
        let threshold = min(110, cardWidth * 0.3)
        let commits = dx != 0
            && (abs(dx) > threshold || (abs(projected) > cardWidth * 0.55 && (vx < 0) == (dx < 0)))
        let direction: CGFloat = dx < 0 ? -1 : 1
        guard commits, direction < 0 || canGoPrevious else {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { offset = 0 }
            return
        }
        let action = direction < 0 ? onNext : onPrevious
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        isSettling = true
        if reduceMotion {
            action()
            withAnimation(.easeOut(duration: 0.2)) { offset = 0 }
            isSettling = false
            return
        }
        let outDuration = 0.18
        withAnimation(.easeIn(duration: outDuration)) { offset = direction * travel }
        DispatchQueue.main.asyncAfter(deadline: .now() + outDuration) {
            action()
            var jump = Transaction()
            jump.disablesAnimations = true
            withTransaction(jump) { offset = -direction * travel }
            DispatchQueue.main.async {
                withAnimation(.spring(response: 0.46, dampingFraction: 0.86)) { offset = 0 }
                isSettling = false
            }
        }
    }
}

/// 封面上的轻点 + 横向拖拽识别器（Coda 同款：水平速度 > 垂直 × 1.2 才算滑动）
private struct ArtworkSwipeGestureSurface: UIViewRepresentable {
    var isEnabled: Bool
    var onTap: () -> Void
    var onChanged: (CGFloat) -> Void
    var onEnded: (CGFloat, CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.delegate = context.coordinator
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.require(toFail: pan)
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: ArtworkSwipeGestureSurface

        init(parent: ArtworkSwipeGestureSurface) { self.parent = parent }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, parent.isEnabled else { return }
            parent.onTap()
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            // 用窗口坐标：卡片本身跟着手指在动
            let dx = gesture.translation(in: nil).x
            switch gesture.state {
            case .changed:
                parent.onChanged(dx)
            case .ended:
                parent.onEnded(dx, gesture.velocity(in: nil).x)
            case .cancelled, .failed:
                parent.onEnded(0, 0)
            default:
                break
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
            guard parent.isEnabled else { return false }
            let velocity = pan.velocity(in: nil)
            return abs(velocity.x) > abs(velocity.y) * 1.2
        }
    }
}
