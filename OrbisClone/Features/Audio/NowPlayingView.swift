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

    @Namespace private var coverSpace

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

    private var qualityBadge: String? {
        let url = player.streamURL.lowercased()
        if url.contains("flac") || url.contains("lossless") || url.contains("alac") { return "无损" }
        if url.contains("br=320") || url.contains("320k") { return "320K" }
        if song?.kind == "gd" { return "320K" }
        return nil
    }

    private var isFavorite: Bool {
        guard let s = song else { return false }
        return store.isFavorite(s)
    }

    private var currentLyricIndex: Int {
        let lines = player.lyrics
        guard !lines.isEmpty else { return -1 }
        let t = shownTime + 0.15
        var idx = -1
        for (i, l) in lines.enumerated() {
            if l.time <= t { idx = i } else { break }
        }
        return idx
    }

    // MARK: Body

    var body: some View {
        // 播放页呈现：HomeView 处 fullScreenCover + 透明背景（iOS 18+ 系统 zoom 转场自带交互式下拉关闭），
        // 等价于 Apple Music 的全屏 sheet；内容遵守安全区，背景（模糊封面 + 流光）ignoresSafeArea 铺到状态栏与底部。
        ZStack {
            OrbisFluidBackground(
                artwork: artwork,
                playing: player.isPlaying,
                reduceMotion: reduceMotion
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            GeometryReader { geo in
                let plan = PhonePlayerPlan(size: geo.size)
                ZStack(alignment: .top) {
                    Group {
                        if lyricMode {
                            lyricLayout(plan: plan)
                        } else {
                            coverLayout(plan: plan)
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .top)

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
            if abs(value - barTime) > 0.001 { barTime = value }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
            refreshOutput()
        }
        .onChange(of: player.current?.id) { _ in
            isScrubbing = false
            scrubTime = 0
            barTime = 0
            showMore = false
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
        .task(id: player.current?.cover ?? "") {
            await loadArtwork(coverString: player.current?.cover ?? "")
        }
        .onAppear {
            barTime = player.currentPlaybackTime
            volume = Double(AVAudioSession.sharedInstance().outputVolume)
            refreshOutput()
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

    /// 封面模式：顶部留白 → 封面(屏宽 82%) → 36 → 歌名歌手 → 进度条+时间 → 控制排 → 音量 → 底排 → 底部留白
    private func coverLayout(plan: PhonePlayerPlan) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: plan.topPadding)
            bigCover(side: plan.coverSide)
            Color.clear.frame(height: PhonePlayerPlan.coverToHeader)
            bigTitleRow
            Spacer(minLength: PhonePlayerPlan.titleToProgress)
            progressSection
            Spacer(minLength: PhonePlayerPlan.progressToTransport)
            controlsRow
            Spacer(minLength: PhonePlayerPlan.transportToVolume)
            volumeRow
            Spacer(minLength: PhonePlayerPlan.volumeToFooter)
            bottomRow
            Color.clear.frame(height: plan.bottomGap)
        }
        .padding(.horizontal, plan.horizontalInset)
        .frame(width: plan.size.width, height: plan.size.height, alignment: .top)
    }

    /// 歌词模式：头部（小封面+歌名+收藏+更多）先下移到安全区内，再是歌词区与下方控件
    private func lyricLayout(plan: PhonePlayerPlan) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: plan.lyricsTopPadding)
            lyricHeaderRow
            lyricsPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            progressSection
            Spacer(minLength: PhonePlayerPlan.progressToTransport)
            controlsRow
            Spacer(minLength: PhonePlayerPlan.transportToVolume)
            volumeRow
            Spacer(minLength: PhonePlayerPlan.volumeToFooter)
            bottomRow
            Color.clear.frame(height: plan.bottomGap)
        }
        .padding(.horizontal, plan.horizontalInset)
        .frame(width: plan.size.width, height: plan.size.height, alignment: .top)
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
                withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { lyricMode = true }
            },
            onPrevious: { triggerArtworkSwipe { player.prev() } },
            onNext: { triggerArtworkSwipe { player.next() } }
        ) {
            coverContent(corner: 8)
                .frame(width: side, height: side)
                .matchedGeometryEffect(id: "cover", in: coverSpace)
                .shadow(
                    color: Color.black.opacity(player.isPlaying ? 0.55 : 0.3),
                    radius: player.isPlaying ? 26 : 14,
                    x: 0,
                    y: player.isPlaying ? 18 : 8
                )
                .scaleEffect(player.isPlaying ? 1.0 : 0.9)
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
            .matchedGeometryEffect(id: "cover", in: coverSpace)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { lyricMode = false }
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
                .font(.system(size: lyricMode ? 14 : 15))
                .foregroundColor(.white.opacity(0.55))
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
            guard let s = song else { return }
            store.toggleFavorite(s)
        }) {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .font(.system(size: 21, weight: .regular))
                .foregroundColor(.white)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")
    }

    private var moreMenu: some View {
        Button(action: {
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
            Text(line.text)
                .font(.system(size: active ? 28 : 24, weight: active ? .bold : .semibold))
                .foregroundColor(active ? Color.white : Color.white.opacity(0.42))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            if !line.translation.isEmpty {
                Text(line.translation)
                    .font(.system(size: active ? 15 : 13))
                    .foregroundColor(Color.white.opacity(active ? 0.62 : 0.28))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { seekToLyric(line) }
        .animation(.easeInOut(duration: 0.25), value: active)
    }

    /// 点歌词：seek 到该行时间并继续播放，同时暂停自动滚动 3 秒
    private func seekToLyric(_ line: LyricLine) {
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
        userScrollPauseUntil = Date().addingTimeInterval(3)
    }

    private var lyricsPane: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                if player.lyrics.isEmpty {
                    Text("暂无歌词")
                        .font(.system(size: 16))
                        .foregroundColor(.white.opacity(0.4))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 40)
                } else {
                    LazyVStack(alignment: .leading, spacing: 22) {
                        ForEach(Array(player.lyrics.enumerated()), id: \.element.id) { item in
                            lyricRow(index: item.offset, line: item.element)
                                .id(item.offset)
                        }
                    }
                    .padding(.vertical, 110)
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
                        scheduleResume(proxy)
                    }
            )
            .onChange(of: currentLyricIndex) { idx in
                guard idx >= 0, Date() >= userScrollPauseUntil else { return }
                withAnimation(.easeInOut(duration: 0.45)) {
                    proxy.scrollTo(idx, anchor: .center)
                }
            }
            .onChange(of: player.lyrics.count) { _ in
                let idx = currentLyricIndex
                guard idx >= 0 else { return }
                DispatchQueue.main.async {
                    withAnimation(.easeInOut(duration: 0.45)) {
                        proxy.scrollTo(idx, anchor: .center)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
        .transition(.opacity.combined(with: .offset(y: 18)))
    }

    private func scheduleResume(_ proxy: ScrollViewProxy) {
        resumeTask?.cancel()
        resumeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            let idx = currentLyricIndex
            guard idx >= 0 else { return }
            withAnimation(.easeInOut(duration: 0.45)) {
                proxy.scrollTo(idx, anchor: .center)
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
                        if !isScrubbing {
                            wasPlayingBeforeScrub = player.isPlaying
                            isScrubbing = true
                        }
                        scrubTime = ratio * max(totalDuration, 0.01)
                    },
                    onEnded: { ratio in
                        let target = ratio * max(totalDuration, 0.01)
                        scrubTime = target
                        barTime = target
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
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundColor(.white.opacity(0.55))

                if let badge = qualityBadge {
                    Text(badge)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white.opacity(0.72))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .overlay(
                            Capsule(style: .continuous)
                                .stroke(Color.white.opacity(0.28), lineWidth: 0.8)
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
        Button(action: action) {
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
        Button(action: { player.toggle() }) {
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
                withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) {
                    lyricMode.toggle()
                }
            }) {
                Image(systemName: lyricMode ? "quote.bubble.fill" : "quote.bubble")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(lyricMode ? Color.white : Color.white.opacity(0.7))
                    .frame(width: 46, height: 40)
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
            let trackHeight: CGFloat = isScrubbing ? 8 : 4

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.26))
                    .frame(width: width, height: trackHeight)
                Capsule(style: .continuous)
                    .fill(Color.white)
                    .frame(width: max(width * ratio, 0), height: trackHeight)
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

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.22))
                    .frame(width: width, height: 4)
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.92))
                    .frame(width: max(width * ratio, 0), height: 4)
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

// MARK: - 全屏「模糊封面 + 流光」背景（BetterLyrics 分层思路 + Metal 管线）
//
// 分层（参照 BetterLyrics「Lyrics Background」引擎）：
//   ① Cover Overlay：当前封面高斯模糊后按 aspect-fill 等比铺满整屏（「模糊封面」底色，
//      保留封面原有的明暗与色彩走向，只做很轻的压暗）；
//   ② Fluid Overlay：由封面主色（k-means 4 色）生成的动态流体渐变（FBM 域扭曲 + 正弦流带），
//      以滤色（screen）方式叠加在封面上「加光」，不替换封面像素，避免把底色糊成一片黑；
//   ③ Light Wave：在流体上叠加流动光影，并做屏幕空间抖动消除色带（Color Dithering）；
//   ④ 轻度高光限幅 + 底部 / 顶部 / 边缘渐隐，保证白色控件与状态栏可读。
// 着色器数学移植自 BetterLyrics `FluidBackgroundEffect.cs`
//   （https://github.com/jayfunc/BetterLyrics，GPL-3.0；其上注明源自
//    Storyteller-Studios/Isolation 的 effect.hlsl）。仅个人使用，不再分发。
// 整块视图在播放页里 `.ignoresSafeArea()` 铺满，含状态栏与底部安全区。

private struct OrbisFluidUniforms {
    var size: SIMD2<Float> = .zero
    var time: Float = 0
    var blend: Float = 1
    var fluidMix: Float = 0.45
    var coverDim: Float = 1.0
    var aspect: Float = 1
    var previousAspect: Float = 1
    var c1: SIMD4<Float> = SIMD4<Float>(0.20, 0.19, 0.24, 1)
    var c2: SIMD4<Float> = SIMD4<Float>(0.28, 0.26, 0.33, 1)
    var c3: SIMD4<Float> = SIMD4<Float>(0.38, 0.35, 0.44, 1)
    var c4: SIMD4<Float> = SIMD4<Float>(0.50, 0.47, 0.56, 1)
    var p1: SIMD4<Float> = SIMD4<Float>(0.20, 0.19, 0.24, 1)
    var p2: SIMD4<Float> = SIMD4<Float>(0.28, 0.26, 0.33, 1)
    var p3: SIMD4<Float> = SIMD4<Float>(0.38, 0.35, 0.44, 1)
    var p4: SIMD4<Float> = SIMD4<Float>(0.50, 0.47, 0.56, 1)
    var rnd: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 0)
}

private struct OrbisFluidBackground: UIViewRepresentable {
    let artwork: UIImage?
    let playing: Bool
    let reduceMotion: Bool

    func makeUIView(context: Context) -> OrbisFluidBackgroundView {
        let view = OrbisFluidBackgroundView()
        view.update(artwork: artwork, playing: playing, reduceMotion: reduceMotion)
        return view
    }

    func updateUIView(_ view: OrbisFluidBackgroundView, context: Context) {
        view.update(artwork: artwork, playing: playing, reduceMotion: reduceMotion)
    }

    static func dismantleUIView(_ view: OrbisFluidBackgroundView, coordinator: ()) {
        view.teardown()
    }
}

@MainActor
private final class OrbisFluidBackgroundView: UIView {
    private let fallback = CAGradientLayer()
    private var surface: CAMetalLayer?
    private var renderer: OrbisFluidRenderer?
    private var initialization: Task<Void, Never>?
    private var preparation: Task<Void, Never>?
    private var pendingArtwork: (image: CGImage, id: ObjectIdentifier)?
    private var artworkID: ObjectIdentifier?
    private var currentAssets: OrbisFluidAssets?
    private var previousAssets: OrbisFluidAssets?
    private var transitionStart: CFTimeInterval?
    private var isRunning = false
    private var reduceMotion = false
    private var flowTime: Double = 0
    private var lastTime: CFTimeInterval?
    private var link: CADisplayLink?
    private let linkTarget = OrbisFluidLinkTarget()
    private let producer = OrbisFluidFrameProducer()
    private var needsFrame = false
    private var isTornDown = false
    /// BetterLyrics 的 time 单位就是秒，这里 1 倍速流动
    private static let flowRate: Double = 1.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isUserInteractionEnabled = false
        fallback.colors = [
            UIColor(red: 0.12, green: 0.11, blue: 0.13, alpha: 1).cgColor,
            UIColor(red: 0.04, green: 0.04, blue: 0.05, alpha: 1).cgColor
        ]
        fallback.startPoint = .zero
        fallback.endPoint = CGPoint(x: 1, y: 1)
        layer.addSublayer(fallback)
        linkTarget.view = self
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        // 首次编译 Metal 管线耗时较长，放后台准备，完成后再挂上渲染层
        initialization = Task { [weak self] in
            let renderer = await OrbisFluidRenderer.prepared()
            guard !Task.isCancelled, let self, !self.isTornDown, renderer.isAvailable else { return }
            self.renderer = renderer
            let surface = CAMetalLayer()
            surface.device = renderer.device
            surface.pixelFormat = .bgra8Unorm
            surface.framebufferOnly = true
            surface.isOpaque = true
            surface.isHidden = true
            surface.presentsWithTransaction = false
            self.layer.addSublayer(surface)
            self.surface = surface
            self.layoutSurface()
            if let pending = self.pendingArtwork {
                self.pendingArtwork = nil
                self.prepare(pending.image, id: pending.id)
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        link?.invalidate()
        initialization?.cancel()
        preparation?.cancel()
    }

    /// 播放页关闭时（dismantleUIView）停掉显示链接、取消异步任务并摘掉渲染层，
    /// 避免收回主页后残留的 CADisplayLink / Metal 提交拖慢主线程。
    func teardown() {
        guard !isTornDown else { return }
        isTornDown = true
        stopLink()
        initialization?.cancel()
        preparation?.cancel()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface?.isHidden = true
        surface?.removeFromSuperlayer()
        CATransaction.commit()
        surface = nil
    }

    func update(artwork: UIImage?, playing: Bool, reduceMotion: Bool) {
        guard !isTornDown else { return }
        self.reduceMotion = reduceMotion
        isRunning = playing && !reduceMotion
        if let artwork, let cgImage = artwork.cgImage {
            let id = ObjectIdentifier(artwork)
            if id != artworkID {
                artworkID = id
                if renderer != nil {
                    prepare(cgImage, id: id)
                } else {
                    pendingArtwork = (cgImage, id)
                }
            }
        } else if artwork == nil, artworkID != nil {
            // 换到没有封面的歌：回到深色渐变，不残留上一首的封面
            artworkID = nil
            preparation?.cancel()
            currentAssets = nil
            previousAssets = nil
            transitionStart = nil
            hideSurface()
        }
        updateLink()
    }

    private func hideSurface() {
        guard let surface, !surface.isHidden else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.isHidden = true
        CATransaction.commit()
    }

    private func prepare(_ image: CGImage, id: ObjectIdentifier) {
        preparation?.cancel()
        guard let renderer else { return }
        preparation = Task { [weak self] in
            let assets = await Task.detached(priority: .userInitiated) {
                OrbisFluidAssets.make(image: image, renderer: renderer)
            }.value
            guard !Task.isCancelled, let self, self.artworkID == id, let assets else { return }
            self.previousAssets = self.reduceMotion ? nil : self.currentAssets
            self.currentAssets = assets
            self.transitionStart = self.previousAssets == nil ? nil : CACurrentMediaTime()
            self.needsFrame = true
            self.updateLink()
            self.drawFrame()
        }
    }

    // MARK: 显示链路

    private func updateLink() {
        guard window != nil, surface != nil, currentAssets != nil, !reduceMotion else {
            stopLink()
            return
        }
        let active = isRunning || transitionStart != nil || needsFrame
        if active {
            if link == nil {
                let display = CADisplayLink(target: linkTarget, selector: #selector(OrbisFluidLinkTarget.step(_:)))
                display.preferredFramesPerSecond = 30
                display.add(to: .main, forMode: .common)
                link = display
            }
        } else {
            stopLink()
        }
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
        lastTime = nil
    }

    fileprivate func step(_ displayLink: CADisplayLink) {
        let now = CACurrentMediaTime()
        guard let lastTime else {
            self.lastTime = now
            return
        }
        guard now - lastTime >= 1.0 / 32 else { return }
        let delta = min(now - lastTime, 0.1)
        self.lastTime = now
        if isRunning {
            flowTime += delta * Self.flowRate
        }
        drawFrame()
        if !isRunning && transitionStart == nil && !needsFrame {
            stopLink()
        }
    }

    private func drawFrame() {
        guard !isTornDown else { return }
        guard UIApplication.shared.applicationState != .background else { return }
        guard window != nil, let renderer, let surface, let assets = currentAssets,
              bounds.width > 0, bounds.height > 0 else { return }
        var blend: Float = 1
        if let start = transitionStart {
            let raw = min(1, max(0, (CACurrentMediaTime() - start) / 0.6))
            blend = Float(raw * raw * (3 - 2 * raw))
            if raw >= 1 {
                transitionStart = nil
                previousAssets = nil
            }
        }
        let previous = previousAssets ?? assets
        var uniforms = OrbisFluidUniforms()
        uniforms.size = SIMD2<Float>(Float(bounds.width), Float(bounds.height))
        uniforms.time = Float(flowTime)
        uniforms.blend = blend
        uniforms.aspect = assets.aspect
        uniforms.previousAspect = previous.aspect
        uniforms.c1 = assets.palette.0
        uniforms.c2 = assets.palette.1
        uniforms.c3 = assets.palette.2
        uniforms.c4 = assets.palette.3
        uniforms.p1 = previous.palette.0
        uniforms.p2 = previous.palette.1
        uniforms.p3 = previous.palette.2
        uniforms.p4 = previous.palette.3
        if surface.isHidden {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            surface.isHidden = false
            CATransaction.commit()
        }
        let frame = OrbisFluidFrameProducer.Frame(
            surface: surface,
            renderer: renderer,
            current: assets.cover,
            previous: previous.cover,
            uniforms: uniforms
        )
        needsFrame = !producer.submit { frame.draw() }
    }

    private func layoutSurface() {
        guard let surface, bounds.width > 0, bounds.height > 0 else { return }
        let limit: CGFloat = ProcessInfo.processInfo.isLowPowerModeEnabled ? 640 : 960
        let fit = min(1, limit / max(bounds.width, bounds.height))
        let size = CGSize(width: max(1, (bounds.width * fit).rounded()),
                          height: max(1, (bounds.height * fit).rounded()))
        guard surface.drawableSize != size else { return }
        surface.drawableSize = size
        drawFrame()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if fallback.frame != bounds { fallback.frame = bounds }
        if surface?.frame != bounds { surface?.frame = bounds }
        CATransaction.commit()
        layoutSurface()
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { false }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else {
            stopLink()
            return
        }
        layoutSurface()
        updateLink()
        drawFrame()
    }

    @objc private func appDidEnterBackground() {
        stopLink()
    }

    @objc private func appDidBecomeActive() {
        lastTime = nil
        updateLink()
        drawFrame()
    }
}

// MARK: - 背景素材（模糊封面纹理 + 4 色主色调色板）

/// 一首歌的背景素材：模糊封面纹理（长边 ≤ 360px）+ 按亮度排序的 4 色主色
private final class OrbisFluidAssets {
    let cover: MTLTexture
    let aspect: Float
    let palette: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)

    init(cover: MTLTexture, aspect: Float, palette: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)) {
        self.cover = cover
        self.aspect = aspect
        self.palette = palette
    }

    static func make(image: CGImage, renderer: OrbisFluidRenderer) -> OrbisFluidAssets? {
        guard let device = renderer.device else { return nil }
        let palette = OrbisFluidPalette.extract(from: image)
        guard let texture = makeCoverTexture(image: image, device: device) else { return nil }
        let aspect = Float(image.width) / Float(max(image.height, 1))
        return OrbisFluidAssets(cover: texture, aspect: aspect, palette: palette)
    }

    /// Cover Overlay：长边 512px 的「模糊封面」纹理（每首歌只算一次）。
    /// 全部用 CoreGraphics 位图完成（不经 CoreImage 的线性工作空间，否则整层会被压暗成黑雾）：
    /// ① 面积平均缩到 40px 色块层 ② 盒式模糊 3 次抹平 ③ 高质量插值放大回 512px。
    private static func makeCoverTexture(image: CGImage, device: MTLDevice) -> MTLTexture? {
        let fit = min(1, 512 / CGFloat(max(image.width, image.height)))
        let width = max(1, Int((CGFloat(image.width) * fit).rounded()))
        let height = max(1, Int((CGFloat(image.height) * fit).rounded()))
        let longSide = CGFloat(max(width, height))
        let tinyW = max(1, Int((40 * CGFloat(width) / longSide).rounded()))
        let tinyH = max(1, Int((40 * CGFloat(height) / longSide).rounded()))

        var pixels: [UInt8]
        if var tiny = drawPixels(image, width: tinyW, height: tinyH, quality: .low) {
            boxBlur(&tiny, width: tinyW, height: tinyH, radius: 3, passes: 3)
            if let small = makeImage(tiny, width: tinyW, height: tinyH),
               let full = drawPixels(small, width: width, height: height, quality: .high) {
                pixels = full
            } else {
                pixels = tiny
            }
        } else {
            // 兜底：模糊链路失败时至少给出等比缩小后的封面，不留纯黑
            guard let plain = drawPixels(image, width: width, height: height, quality: .high) else { return nil }
            pixels = plain
        }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }

        // CGContext 位图首行在底部，Metal 纹理首行在顶部：翻转行序，保证背景与封面上下方向一致
        flipVertically(&pixels, width: width, height: height)

        let rowBytes = width * 4
        if pixels.count == rowBytes * height {
            pixels.withUnsafeBytes { raw in
                guard let address = raw.baseAddress else { return }
                texture.replace(
                    region: MTLRegionMake2D(0, 0, width, height),
                    mipmapLevel: 0,
                    withBytes: address,
                    bytesPerRow: rowBytes
                )
            }
        } else {
            // 尺寸不一致时按行补齐，避免越界读
            var padded = [UInt8](repeating: 0, count: rowBytes * height)
            let copyRows = min(height, pixels.count / max(rowBytes, 1))
            if copyRows > 0 {
                padded.withUnsafeMutableBytes { dst in
                    pixels.withUnsafeBytes { src in
                        guard let d = dst.baseAddress, let s = src.baseAddress else { return }
                        memcpy(d, s, copyRows * rowBytes)
                    }
                }
            }
            padded.withUnsafeBytes { raw in
                guard let address = raw.baseAddress else { return }
                texture.replace(
                    region: MTLRegionMake2D(0, 0, width, height),
                    mipmapLevel: 0,
                    withBytes: address,
                    bytesPerRow: rowBytes
                )
            }
        }
        return texture
    }

    /// 把 CGImage 画进 RGBA8 位图（DeviceRGB 直通，不做色彩管理），返回 premultiplied RGBA 像素
    private static func drawPixels(_ image: CGImage, width: Int, height: Int,
                                   quality: CGInterpolationQuality) -> [UInt8]? {
        let rowBytes = width * 4
        var pixels = [UInt8](repeating: 0, count: rowBytes * height)
        let drawn: Bool = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let address = raw.baseAddress,
                  let ctx = CGContext(
                      data: address,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: rowBytes,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            ctx.interpolationQuality = quality
            ctx.setBlendMode(.copy)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }

    private static func makeImage(_ source: [UInt8], width: Int, height: Int) -> CGImage? {
        let rowBytes = width * 4
        guard source.count >= rowBytes * height else { return nil }
        var pixels = source
        return pixels.withUnsafeMutableBytes { raw -> CGImage? in
            guard let address = raw.baseAddress,
                  let ctx = CGContext(
                      data: address,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: rowBytes,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return nil }
            // 位图是不透明的模糊封面，alpha 统一拉满，避免预乘系数把颜色带暗
            for i in 0..<(width * height) {
                address.storeBytes(of: UInt8(255), toByteOffset: i * 4 + 3, as: UInt8.self)
            }
            return ctx.makeImage()
        }
    }

    /// 行序翻转（CGContext 位图自底向上，Metal 纹理自顶向下）
    private static func flipVertically(_ pixels: inout [UInt8], width: Int, height: Int) {
        let rowBytes = width * 4
        guard height > 1, pixels.count >= rowBytes * height else { return }
        var flipped = [UInt8](repeating: 0, count: rowBytes * height)
        flipped.withUnsafeMutableBytes { dst in
            pixels.withUnsafeBytes { src in
                guard let d = dst.baseAddress, let s = src.baseAddress else { return }
                for y in 0..<height {
                    memcpy(
                        d.advanced(by: y * rowBytes),
                        s.advanced(by: (height - 1 - y) * rowBytes),
                        rowBytes
                    )
                }
            }
        }
        pixels = flipped
    }

    /// 可分离盒式模糊（3 次 ≈ 高斯），只动 RGB，alpha 保持 255
    private static func boxBlur(_ pixels: inout [UInt8], width: Int, height: Int, radius: Int, passes: Int) {
        guard radius > 0, passes > 0, width > 2, height > 2 else { return }
        let rowBytes = width * 4
        var buffer = pixels
        var temp = pixels
        let window = Float(radius * 2 + 1)

        for _ in 0..<passes {
            // 横向：buffer -> temp
            for y in 0..<height {
                let row = y * rowBytes
                var sum = SIMD3<Float>.zero
                for i in -radius...radius {
                    let x = min(max(i, 0), width - 1)
                    let o = row + x * 4
                    sum += SIMD3<Float>(Float(buffer[o]), Float(buffer[o + 1]), Float(buffer[o + 2]))
                }
                for x in 0..<width {
                    let o = row + x * 4
                    let avg = sum / window
                    temp[o] = UInt8(min(255, max(0, avg.x.rounded())))
                    temp[o + 1] = UInt8(min(255, max(0, avg.y.rounded())))
                    temp[o + 2] = UInt8(min(255, max(0, avg.z.rounded())))
                    temp[o + 3] = 255
                    let outIndex = min(max(x - radius, 0), width - 1)
                    let inIndex = min(max(x + radius + 1, 0), width - 1)
                    let oo = row + outIndex * 4
                    let oi = row + inIndex * 4
                    sum -= SIMD3<Float>(Float(buffer[oo]), Float(buffer[oo + 1]), Float(buffer[oo + 2]))
                    sum += SIMD3<Float>(Float(buffer[oi]), Float(buffer[oi + 1]), Float(buffer[oi + 2]))
                }
            }
            // 纵向：temp -> buffer
            for x in 0..<width {
                let col = x * 4
                var sum = SIMD3<Float>.zero
                for i in -radius...radius {
                    let y = min(max(i, 0), height - 1)
                    let o = y * rowBytes + col
                    sum += SIMD3<Float>(Float(temp[o]), Float(temp[o + 1]), Float(temp[o + 2]))
                }
                for y in 0..<height {
                    let o = y * rowBytes + col
                    let avg = sum / window
                    buffer[o] = UInt8(min(255, max(0, avg.x.rounded())))
                    buffer[o + 1] = UInt8(min(255, max(0, avg.y.rounded())))
                    buffer[o + 2] = UInt8(min(255, max(0, avg.z.rounded())))
                    buffer[o + 3] = 255
                    let outIndex = min(max(y - radius, 0), height - 1)
                    let inIndex = min(max(y + radius + 1, 0), height - 1)
                    let oo = outIndex * rowBytes + col
                    let oi = inIndex * rowBytes + col
                    sum -= SIMD3<Float>(Float(temp[oo]), Float(temp[oo + 1]), Float(temp[oo + 2]))
                    sum += SIMD3<Float>(Float(temp[oi]), Float(temp[oi + 1]), Float(temp[oi + 2]))
                }
            }
        }
        pixels = buffer
    }
}

/// 封面主色提取：48×48 采样 + k-means(k=4) → 按亮度排序 → 提饱和 / 抬亮度
private enum OrbisFluidPalette {
    private static let sampleSide = 48

    static func extract(from image: CGImage) -> (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) {
        let fallback: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (
            SIMD4<Float>(0.16, 0.15, 0.20, 1),
            SIMD4<Float>(0.24, 0.22, 0.30, 1),
            SIMD4<Float>(0.36, 0.33, 0.42, 1),
            SIMD4<Float>(0.52, 0.48, 0.58, 1)
        )
        guard let sampled = downsample(image), sampled.1 > 16 else { return fallback }
        let samples = sampled.0
        let count = sampled.1
        // 初始质心：按亮度分位取 4 个像素
        let sorted = samples.sorted { luminance($0) < luminance($1) }
        var centers = [
            sorted[count / 8],
            sorted[count * 3 / 8],
            sorted[count * 5 / 8],
            sorted[count * 7 / 8]
        ]
        for _ in 0..<8 {
            var sums = [SIMD3<Float>](repeating: .zero, count: 4)
            var counts = [Float](repeating: 0, count: 4)
            for i in 0..<count {
                let p = samples[i]
                var best = 0
                var bestD = Float.greatestFiniteMagnitude
                for k in 0..<4 {
                    let d = centers[k] - p
                    let dist = d.x * d.x + d.y * d.y + d.z * d.z
                    if dist < bestD {
                        bestD = dist
                        best = k
                    }
                }
                sums[best] += p
                counts[best] += 1
            }
            for k in 0..<4 where counts[k] > 0 {
                centers[k] = sums[k] / counts[k]
            }
        }
        let polished = centers
            .sorted { luminance($0) < luminance($1) }
            .map { boost($0) }
        return (
            SIMD4<Float>(polished[0].x, polished[0].y, polished[0].z, 1),
            SIMD4<Float>(polished[1].x, polished[1].y, polished[1].z, 1),
            SIMD4<Float>(polished[2].x, polished[2].y, polished[2].z, 1),
            SIMD4<Float>(polished[3].x, polished[3].y, polished[3].z, 1)
        )
    }

    private static func luminance(_ c: SIMD3<Float>) -> Float {
        0.299 * c.x + 0.587 * c.y + 0.114 * c.z
    }

    /// 提饱和 + 抬亮度，避免灰暗封面出不来流光色
    private static func boost(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let maxC = max(c.x, max(c.y, c.z))
        let minC = min(c.x, min(c.y, c.z))
        var s: Float = maxC > 0.0001 ? (maxC - minC) / maxC : 0
        var h: Float = 0
        if maxC - minC > 0.0001 {
            if maxC == c.x {
                h = (c.y - c.z) / (maxC - minC)
            } else if maxC == c.y {
                h = 2 + (c.z - c.x) / (maxC - minC)
            } else {
                h = 4 + (c.x - c.y) / (maxC - minC)
            }
            h /= 6
            if h < 0 { h += 1 }
        }
        s = min(1, s * 1.25 + 0.10)
        let v = min(0.90, max(0.24, maxC * 1.10 + 0.05))
        let i = (h * 6).rounded(.down)
        let f = h * 6 - i
        let p = v * (1 - s)
        let q = v * (1 - f * s)
        let t = v * (1 - (1 - f) * s)
        switch Int(i) % 6 {
        case 0: return SIMD3<Float>(v, t, p)
        case 1: return SIMD3<Float>(q, v, p)
        case 2: return SIMD3<Float>(p, v, t)
        case 3: return SIMD3<Float>(p, q, v)
        case 4: return SIMD3<Float>(t, p, v)
        default: return SIMD3<Float>(v, p, q)
        }
    }

    private static func downsample(_ image: CGImage) -> ([SIMD3<Float>], Int)? {
        let side = sampleSide
        let rowBytes = side * 4
        var pixels = [UInt8](repeating: 0, count: rowBytes * side)
        let drawn: Bool = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let address = raw.baseAddress,
                  let ctx = CGContext(
                      data: address,
                      width: side,
                      height: side,
                      bitsPerComponent: 8,
                      bytesPerRow: rowBytes,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            ctx.interpolationQuality = .low
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        var samples: [SIMD3<Float>] = []
        samples.reserveCapacity(side * side)
        for i in 0..<(side * side) {
            let o = i * 4
            let a = Float(pixels[o + 3]) / 255
            if a < 0.05 { continue }
            samples.append(SIMD3<Float>(
                Float(pixels[o]) / 255,
                Float(pixels[o + 1]) / 255,
                Float(pixels[o + 2]) / 255
            ))
        }
        guard samples.count > 16 else { return nil }
        return (samples, samples.count)
    }
}

/// Metal 管线：BetterLyrics 流光着色器（MSL 移植）——Uniforms 布局与 MSL 结构体逐字段对齐
private final class OrbisFluidRenderer: @unchecked Sendable {
    private static let preparation = Task.detached(priority: .userInitiated) { OrbisFluidRenderer() }
    static func prepared() async -> OrbisFluidRenderer { await preparation.value }

    let device: MTLDevice?
    let queue: MTLCommandQueue?
    private let pipeline: MTLRenderPipelineState?
    private let slots = DispatchSemaphore(value: 3)

    private init() {
        let device = MTLCreateSystemDefaultDevice()
        self.device = device
        queue = device?.makeCommandQueue()
        do {
            let library = try device?.makeLibrary(source: Self.shader, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library?.makeFunction(name: "orbisFluidVertex")
            descriptor.fragmentFunction = library?.makeFunction(name: "orbisFluidFragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try device?.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            pipeline = nil
        }
    }

    var isAvailable: Bool { pipeline != nil && queue != nil }

    @discardableResult
    func render(target: MTLTexture, current: MTLTexture, previous: MTLTexture?,
                uniforms: OrbisFluidUniforms, drawable: CAMetalDrawable? = nil) -> MTLCommandBuffer? {
        guard let pipeline, let queue, slots.wait(timeout: .now()) == .success else { return nil }
        guard let command = queue.makeCommandBuffer() else { slots.signal(); return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            slots.signal()
            return nil
        }
        var uniforms = uniforms
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<OrbisFluidUniforms>.stride, index: 0)
        encoder.setFragmentTexture(current, index: 0)
        encoder.setFragmentTexture(previous ?? current, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        if let drawable { command.present(drawable) }
        let slots = slots
        command.addCompletedHandler { _ in slots.signal() }
        command.commit()
        return command
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct Vertex { float4 position [[position]]; float2 uv; };

    struct Uniforms {
        float2 size;
        float time, blend, fluidMix, coverDim, aspect, previousAspect;
        float4 c1, c2, c3, c4;
        float4 p1, p2, p3, p4;
        float4 rnd;
    };

    vertex Vertex orbisFluidVertex(uint id [[vertex_id]]) {
        float2 p = float2((id << 1) & 2, id & 2);
        return { float4(p * 2.0 - 1.0, 0.0, 1.0), float2(p.x, 1.0 - p.y) };
    }

    float2 orbisRotate(float2 p, float a) {
        float s = sin(a), c = cos(a);
        return float2(p.x * c - p.y * s, p.x * s + p.y * c);
    }

    float2 orbisHash(float2 p) {
        p = float2(dot(p, float2(2127.1, 81.17)), dot(p, float2(1269.5, 283.37)));
        return fract(sin(p) * 43758.5453);
    }

    float orbisNoise(float2 p) {
        float2 i = floor(p);
        float2 f = fract(p);
        float2 u = f * f * (3.0 - 2.0 * f);
        float a = dot(-1.0 + 2.0 * orbisHash(i + float2(0.0, 0.0)), f - float2(0.0, 0.0));
        float b = dot(-1.0 + 2.0 * orbisHash(i + float2(1.0, 0.0)), f - float2(1.0, 0.0));
        float c = dot(-1.0 + 2.0 * orbisHash(i + float2(0.0, 1.0)), f - float2(0.0, 1.0));
        float d = dot(-1.0 + 2.0 * orbisHash(i + float2(1.0, 1.0)), f - float2(1.0, 1.0));
        float n = mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
        return 0.5 + 0.5 * n;
    }

    float orbisDescendingSmooth(float edge0, float edge1, float x) {
        float t = saturate((x - edge0) / (edge1 - edge0));
        return t * t * (3.0 - 2.0 * t);
    }

    float3 orbisHsv2Rgb(float3 c) {
        float4 K = float4(1.0, 2.0 / 3.0, 1.0 / 3.0, 3.0);
        float3 p = abs(fract(c.xxx + K.xyz) * 6.0 - K.www);
        return c.z * mix(K.xxx, saturate(p - K.xxx), c.y);
    }

    float3 orbisRgb2Hsv(float3 c) {
        float4 K = float4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
        float4 p = mix(float4(c.b, c.g, K.w, K.z), float4(c.g, c.b, K.x, K.y), step(c.b, c.g));
        float4 q = mix(float4(p.x, p.y, p.w, c.r), float4(c.r, p.y, p.z, p.x), step(p.x, c.r));
        float d = q.x - min(q.w, q.y);
        float e = 1.0e-10;
        return float3(abs(q.z + (q.w - q.y) / (6.0 * d + e)), d / (q.x + e), q.x);
    }

    float orbisRemapTri(float v) {
        float o = v * 2.0 - 1.0;
        float r = o / sqrt(max(abs(o), 1.0e-6));
        r = max(-1.0, r);
        return r - sign(o) + 0.5;
    }

    float3 orbisDither(float2 pos, float t) {
        float dotValue = dot(float2(131.0, 312.0), pos + float2(t, t));
        float3 v = fract(float3(dotValue, dotValue, dotValue) / float3(103.0, 71.0, 97.0));
        return float3(orbisRemapTri(v.x), orbisRemapTri(v.y), orbisRemapTri(v.z)) / 32.0;
    }

    float3 orbisLightWave(float3 input, float2 uv, float t, float rnd1, float rnd2, float rnd3) {
        float3 hsv = orbisRgb2Hsv(input);
        float2 p = -1.0 + 1.5 * uv;
        float tt = t / 5.0;
        float x = p.x;
        float y = p.y;
        float mov0 = x + y + cos(sin(tt) * 2.0) * 100.0 + sin(x / 100.0) * 1000.0;
        float mov1 = y / 0.3 + tt;
        float mov2 = x / 0.2;
        float c1 = sin(mov1 + tt + rnd1) / 2.0 + mov2 / 2.0 - mov1 - mov2 + tt;
        float c2 = cos(c1 + sin(mov0 / 1000.0 + tt - rnd2) + sin(y / 40.0 + tt + rnd3) + sin((x + y) / 100.0) * 3.0);
        float c3 = abs(sin(c2 + cos(mov1 + mov2 + c2) + cos(mov2) + sin(x / 1000.0)));
        float h = mix(hsv.x * 0.95, hsv.x, abs(c2));
        float s = mix(hsv.y, hsv.y * 0.85, c3);
        float v = mix(hsv.z, hsv.z * 0.85, c3);
        return orbisHsv2Rgb(float3(h, s, v));
    }

    float3 orbisFluid(float2 uv, float t, float4 c1, float4 c2, float4 c3, float4 c4,
                      float rnd1, float rnd2, float rnd3) {
        float2 tuv = uv - 0.5;
        float degree = orbisNoise(float2(t * 0.1, tuv.x * tuv.y));
        tuv = orbisRotate(tuv, radians((degree - 0.5) * 720.0 + 180.0));
        float frequency = 5.0;
        float amplitude = 25.0;
        float speed = t * 0.75;
        tuv.x += sin(tuv.y * frequency + speed) / amplitude;
        tuv.y += sin(tuv.x * frequency * 1.5 + speed) / (amplitude * 0.5);
        float rotatedX = orbisRotate(tuv, radians(-5.0)).x;
        float s1 = smoothstep(-0.3, 0.2, rotatedX);
        float3 layer1 = mix(c1.rgb, c2.rgb, s1);
        float3 layer2 = mix(c3.rgb, c4.rgb, s1);
        float s2 = orbisDescendingSmooth(0.5, -0.3, tuv.y);
        float3 comp = mix(layer1, layer2, s2);
        return saturate(orbisLightWave(comp, uv, t, rnd1, rnd2, rnd3));
    }

    float2 orbisCoverUV(float2 uv, float artAspect, float screenAspect) {
        // aspect-fill：等比放大到铺满屏幕，多出的部分裁掉；不拉伸，也不留黑边
        float2 scale = float2(1.0);
        if (artAspect > screenAspect) {
            scale.x = screenAspect / max(artAspect, 0.0001);
        } else {
            scale.y = artAspect / max(screenAspect, 0.0001);
        }
        return (uv - 0.5) * scale + 0.5;
    }

    float3 orbisCompose(float2 uv, constant Uniforms &u, texture2d<float> cover, float artAspect,
                        float4 c1, float4 c2, float4 c3, float4 c4) {
        constexpr sampler coverSampler(coord::normalized, address::clamp_to_edge, filter::linear);
        // Cover Overlay：模糊封面铺底，保留封面自身的明暗结构与色彩走向（轻微提亮暗部）
        float screenAspect = u.size.x / max(u.size.y, 1.0);
        float3 raw = saturate(cover.sample(coverSampler, orbisCoverUV(uv, artAspect, screenAspect)).rgb);
        float3 base = pow(raw, float3(0.9)) * u.coverDim;
        // Fluid Overlay：流体以 screen 方式给封面「加光」，不替换封面像素
        float3 glow = orbisFluid(uv, u.time, c1, c2, c3, c4, u.rnd.x, u.rnd.y, u.rnd.z) * 0.30;
        float3 lit = 1.0 - (1.0 - base) * (1.0 - glow);
        return mix(base, lit, u.fluidMix);
    }

    fragment float4 orbisFluidFragment(Vertex v [[stage_in]],
        constant Uniforms &u [[buffer(0)]],
        texture2d<float> current [[texture(0)]],
        texture2d<float> previous [[texture(1)]]) {
        float2 uv = v.uv;
        float3 cur = orbisCompose(uv, u, current, u.aspect, u.c1, u.c2, u.c3, u.c4);
        float3 color = cur;
        if (u.blend < 0.999) {
            float3 prev = orbisCompose(uv, u, previous, u.previousAspect, u.p1, u.p2, u.p3, u.p4);
            color = mix(prev, cur, clamp(u.blend, 0.0, 1.0));
        }
        // BetterLyrics 屏幕空间抖动：消除渐变色带
        color = saturate(color + orbisDither(v.position.xy, u.time));
        // 白色控件可读性：只压最亮的高光，不整体压暗
        float peak = max(color.r, max(color.g, color.b));
        float brightness = dot(color, float3(0.299, 0.587, 0.114));
        float highlight = mix(peak, brightness, 0.18);
        float ceiling = 0.86;
        color *= min(1.0, ceiling / max(highlight, 0.001));
        // 底部 / 顶部（状态栏后）/ 边缘渐隐
        float bottomShade = smoothstep(0.30, 1.0, v.uv.y) * 0.16;
        float topShade = orbisDescendingSmooth(0.22, 0.0, v.uv.y) * 0.04;
        float edgeShade = smoothstep(0.30, 0.78, length(v.uv - 0.5)) * 0.03;
        color *= max(0.0, 1.0 - bottomShade - topShade - edgeShade);
        // 量化前的细噪点，防 8bit 色带（暂停 / 减弱动效时屏幕空间噪声保持静止）
        float noise = fract(52.9829189 * fract(dot(v.position.xy, float2(0.06711056, 0.00583715)))) - 0.5;
        color = clamp(max(color, 0.012) + noise / 255.0, 0.0, 1.0);
        return float4(color, 1.0);
    }
    """
}

/// 渲染在独立串行队列上做，永远不排队过期帧、不在主线程等 nextDrawable
private final class OrbisFluidFrameProducer: @unchecked Sendable {
    struct Frame: @unchecked Sendable {
        let surface: CAMetalLayer
        let renderer: OrbisFluidRenderer
        let current: MTLTexture
        let previous: MTLTexture?
        let uniforms: OrbisFluidUniforms

        func draw() {
            guard surface.superlayer != nil else { return }
            guard let drawable = surface.nextDrawable() else { return }
            renderer.render(target: drawable.texture, current: current, previous: previous,
                            uniforms: uniforms, drawable: drawable)
        }
    }

    private let queue = DispatchQueue(label: "orbis.fluid-background", qos: .userInitiated,
                                      autoreleaseFrequency: .workItem)
    private let available = DispatchSemaphore(value: 1)

    @discardableResult
    func submit(_ frame: @escaping @Sendable () -> Void) -> Bool {
        guard available.wait(timeout: .now()) == .success else { return false }
        queue.async { [self] in
            defer { available.signal() }
            frame()
        }
        return true
    }
}

@MainActor
private final class OrbisFluidLinkTarget: NSObject {
    weak var view: OrbisFluidBackgroundView?
    @objc func step(_ link: CADisplayLink) { view?.step(link) }
}
