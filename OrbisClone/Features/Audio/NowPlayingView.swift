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
        // 参照 Coda 播放页：整页是 fullScreenCover 全屏覆盖（HomeView 处 / iOS 18+ 带 zoom 转场），
        // 封面驱动的 Metal 流动背景 ignoresSafeArea 铺到状态栏与底部，顶部不再有卡片缝隙或黑条。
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

            // 顶部把手：Coda 同款 60×5 胶囊（距安全区顶 8pt）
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

/// 参照 Apple Music 正在播放页与 Coda `NowPlayingSplitColumnPlan` 的求解方式：
/// 先按基准行高算出固定块总高，再把「屏宽 82%」的封面与剩余高度取小，保证内容永不溢出安全区；
/// 剩余空间交给 Spacer 弹性分配，因此换机型不会出现大段空白或把控件挤出屏幕。
private struct PhonePlayerPlan {
    let size: CGSize
    let horizontalInset: CGFloat
    let topPadding: CGFloat
    let coverSide: CGFloat
    let bottomGap: CGFloat
    let lyricsTopPadding: CGFloat

    // 基准行高（iPhone 竖屏，来自 Apple Music 附图比例）
    static let headerHeight: CGFloat = 52
    static let progressHeight: CGFloat = 56
    static let transportHeight: CGFloat = 70
    static let volumeHeight: CGFloat = 28
    static let footerHeight: CGFloat = 44

    // 基准间距
    static let coverToHeader: CGFloat = 36
    static let titleToProgress: CGFloat = 14
    static let progressToTransport: CGFloat = 22
    static let transportToVolume: CGFloat = 26
    static let volumeToFooter: CGFloat = 24

    init(size: CGSize) {
        let w = max(size.width, 1)
        let h = max(size.height, 1)
        self.size = size

        horizontalInset = min(28, max(18, w * 0.056))
        // 全屏覆盖后安全区顶部多了一枚 5pt 把手（距顶 8pt），顶部留白随之略增、仍保持 Apple Music 的紧凑比例
        topPadding = min(48, max(34, h * 0.052))
        bottomGap = max(24, min(34, h * 0.038))
        // 歌词模式头部要避开顶部把手，留 30pt 起步
        lyricsTopPadding = max(30, min(42, h * 0.04))

        let fixed = Self.coverToHeader + Self.headerHeight + Self.titleToProgress
            + Self.progressHeight + Self.progressToTransport + Self.transportHeight
            + Self.transportToVolume + Self.volumeHeight + Self.volumeToFooter + Self.footerHeight
        let widthLimit = w * 0.82
        let heightLimit = h - topPadding - bottomGap - fixed - 16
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

// MARK: - 全屏「封面流动」背景（参照 Coda `NowPlayingFluidBackground` 的 Metal 管线）

/// 把当前封面高斯模糊后上传成一张 320px 纹理，交给片元着色器做缓慢自转、
/// 折叠扭曲与漂移的多层采样。播放时以 30fps 流动、暂停时停在原地；
/// 没有封面 / 无 Metal（模拟器）时退回深色渐变。整块视图 `.ignoresSafeArea()`
/// 铺满到状态栏与底部，不会再出现顶部黑条或卡片缝隙。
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
    private var renderer: OrbisArtworkFlowRenderer?
    private var initialization: Task<Void, Never>?
    private var preparation: Task<Void, Never>?
    private var pendingArtwork: (image: CGImage, id: ObjectIdentifier)?
    private var artworkID: ObjectIdentifier?
    private var currentTexture: MTLTexture?
    private var previousTexture: MTLTexture?
    private var transitionStart: CFTimeInterval?
    private var isRunning = false
    private var reduceMotion = false
    private var flowTime: Double = 0
    private var lastTime: CFTimeInterval?
    private var link: CADisplayLink?
    private let linkTarget = OrbisFluidLinkTarget()
    private let producer = OrbisArtworkFlowFrameProducer()
    private var needsFrame = false
    /// 基础流速（Coda `FluidBackgroundMotion.flowRate`）
    private static let flowRate: Double = 1.47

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
            let renderer = await OrbisArtworkFlowRenderer.prepared()
            guard !Task.isCancelled, let self, renderer.isAvailable else { return }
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

    func teardown() {
        stopLink()
        initialization?.cancel()
        preparation?.cancel()
    }

    func update(artwork: UIImage?, playing: Bool, reduceMotion: Bool) {
        isRunning = playing && !reduceMotion
        self.reduceMotion = reduceMotion
        if reduceMotion {
            stopLink()
            hideSurface()
            return
        }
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
            currentTexture = nil
            previousTexture = nil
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
            let texture = await Task.detached(priority: .userInitiated) {
                OrbisArtworkFlowPreparation.texture(image, renderer: renderer)
            }.value
            guard !Task.isCancelled, let self, self.artworkID == id, let texture else { return }
            self.previousTexture = self.reduceMotion ? nil : self.currentTexture
            self.currentTexture = texture
            self.transitionStart = self.previousTexture == nil ? nil : CACurrentMediaTime()
            self.needsFrame = true
            self.updateLink()
            self.drawFrame()
        }
    }

    // MARK: 显示链路

    private func updateLink() {
        guard window != nil, surface != nil, currentTexture != nil, !reduceMotion else {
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
        guard UIApplication.shared.applicationState != .background else { return }
        guard window != nil, let renderer, let surface, let currentTexture,
              bounds.width > 0, bounds.height > 0 else { return }
        var blend: Float = 1
        if let start = transitionStart {
            let raw = min(1, max(0, (CACurrentMediaTime() - start) / 0.6))
            blend = Float(raw * raw * (3 - 2 * raw))
            if raw >= 1 {
                transitionStart = nil
                previousTexture = nil
            }
        }
        let uniforms = OrbisArtworkFlowRenderer.Uniforms(
            size: SIMD2<Float>(Float(bounds.width), Float(bounds.height)),
            time: Float(flowTime),
            darkness: 1,
            blend: blend,
            contrast: 0
        )
        if surface.isHidden {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            surface.isHidden = false
            CATransaction.commit()
        }
        let frame = OrbisArtworkFlowFrameProducer.Frame(
            surface: surface,
            renderer: renderer,
            current: currentTexture,
            previous: previousTexture,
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

/// Metal 管线（Coda `ArtworkFlowRenderer` 同款着色器与 Uniforms 布局）
private final class OrbisArtworkFlowRenderer: @unchecked Sendable {
    private static let preparation = Task.detached(priority: .userInitiated) { OrbisArtworkFlowRenderer() }
    static func prepared() async -> OrbisArtworkFlowRenderer { await preparation.value }

    let device: MTLDevice?
    let queue: MTLCommandQueue?
    private let pipeline: MTLRenderPipelineState?
    private let slots = DispatchSemaphore(value: 3)

    /// 与 MSL `Uniforms` 一一对应（SIMD4 字段 16 字节对齐）
    struct Uniforms {
        var size: SIMD2<Float>
        var time: Float
        var darkness: Float
        var blend: Float
        var contrast: Float
        var energy: Float = 0
        var pulse: Float = 0
        var bandsLow: SIMD4<Float> = .zero
        var bandsHigh: SIMD4<Float> = .zero
        var melodyPulse: Float = 0
        var melody: Float = 0
        var detail: Float = 0
    }

    private init() {
        let device = MTLCreateSystemDefaultDevice()
        self.device = device
        queue = device?.makeCommandQueue()
        do {
            let library = try device?.makeLibrary(source: Self.shader, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library?.makeFunction(name: "artworkFlowVertex")
            descriptor.fragmentFunction = library?.makeFunction(name: "artworkFlowFragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try device?.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            pipeline = nil
        }
    }

    var isAvailable: Bool { pipeline != nil && queue != nil }

    @discardableResult
    func render(target: MTLTexture, current: MTLTexture, previous: MTLTexture?,
                uniforms: Uniforms, drawable: CAMetalDrawable? = nil) -> MTLCommandBuffer? {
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
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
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
        float time, darkness, blend, contrast, energy, pulse;
        float4 bandsLow, bandsHigh;
        float melodyPulse, melody, detail;
    };
    vertex Vertex artworkFlowVertex(uint id [[vertex_id]]) {
        float2 p = float2((id << 1) & 2, id & 2);
        return { float4(p * 2.0 - 1.0, 0.0, 1.0), float2(p.x, 1.0 - p.y) };
    }
    float2 rotatePoint(float2 p, float angle) {
        float s = sin(angle), c = cos(angle);
        return float2(c * p.x + s * p.y, c * p.y - s * p.x);
    }
    // The kick and bass, already eased by the motion model, give the whole
    // picture a swell. It rises over a beat, never in a single frame.
    float lowSwell(constant Uniforms &u) {
        return u.bandsLow.x * 0.6 + u.bandsLow.y * 0.4;
    }
    /// The colours come only from here: the original design's free-rotating
    /// cover layers. Bands never tint or lighten them, they only bend them.
    float3 coverLayers(texture2d<float> image, float2 uv, constant Uniforms &u) {
        constexpr sampler sampling(coord::normalized, address::clamp_to_edge, filter::linear);
        float2 point = (uv - 0.5) * u.size;
        float side = max(u.size.x, u.size.y);
        float t = u.time;
        float zoom = 1.0 + u.energy * 0.02 + lowSwell(u) * 0.053 + u.pulse * 0.06 + u.melodyPulse * 0.03;
        // Independent, slow rotations reveal several regions of the same cover.
        // The diagonal-sized base never exposes a corner in either orientation.
        float2 base = rotatePoint(point, t * 0.065) / (length(u.size) * zoom) + 0.5;
        float3 color = image.sample(sampling, base).rgb;
        for (uint i = 1; i < 3; ++i) {
            float angle = i == 1 ? -t * 0.085 + 1.7 : t * 0.055 + 3.8;
            float2 offset = i == 1 ? float2(-0.36, -0.27) : float2(0.32, 0.30);
            offset += float2(sin(t * 0.09 + i), cos(t * 0.07 + i)) * (0.12 + u.melody * 0.045);
            float2 sampleUV = rotatePoint(point / (side * zoom) - offset, angle) + 0.5;
            float edge = min(min(sampleUV.x, sampleUV.y), min(1.0 - sampleUV.x, 1.0 - sampleUV.y));
            float alpha = smoothstep(0.0, 0.24, edge) * 0.78;
            color = mix(color, image.sample(sampling, sampleUV).rgb, alpha);
        }
        return color;
    }
    // One soft lens per background band. Low bands are large and near the
    // bottom, high bands small and near the top. A band moves its region purely
    // through shape: the artwork under it magnifies, twists and stretches along
    // an ellipse while the lens drifts outward. With every band at rest the
    // picture is exactly the original artwork flow.
    constant float2 spotHome[6] = {
        float2(0.24, 0.82), float2(0.78, 0.76), float2(0.30, 0.48),
        float2(0.72, 0.42), float2(0.46, 0.20), float2(0.82, 0.14)
    };
    constant float spotRadius[6] = { 0.60, 0.54, 0.46, 0.42, 0.37, 0.32 };
    /// How strongly each band magnifies the artwork under its lens.
    constant float spotLens[6] = { 0.413, 0.387, 0.333, 0.32, 0.307, 0.307 };
    /// How far each band twists it, in radians, alternating direction.
    constant float spotTwist[6] = { 0.336, -0.304, 0.288, -0.288, 0.304, -0.32 };
    float spotLevel(uint i, constant Uniforms &u) {
        return i < 4 ? u.bandsLow[i] : u.bandsHigh[i - 4];
    }
    float2 spotCenter(uint i, float level, constant Uniforms &u) {
        float phase = float(i) * 1.7;
        float2 outward = normalize(spotHome[i] - 0.5);
        return spotHome[i] + float2(sin(u.time * 0.07 + phase), cos(u.time * 0.06 + phase * 1.3)) * 0.07
            + outward * level * 0.12;
    }
    float2 spotLensUV(float2 screenUV, constant Uniforms &u) {
        float2 aspect = u.size / min(u.size.x, u.size.y);
        float2 shift = float2(0.0);
        float pull = 0.0;
        for (uint i = 0; i < 6; ++i) {
            float level = spotLevel(i, u);
            if (level < 0.001) continue;
            float2 delta = (screenUV - spotCenter(i, level, u)) * aspect;
            // Stretched along a slowly turning axis: a loud band bends an ellipse.
            float2 local = rotatePoint(delta, u.time * 0.05 + float(i) * 1.1);
            local *= float2(1.0 / (1.0 + level * 0.60), 1.0 + level * 0.20);
            float radius = spotRadius[i] * (0.9 + level * 0.15);
            float falloff = exp(-dot(local, local) / (radius * radius)) * level;
            float2 twisted = rotatePoint(delta, spotTwist[i] * falloff);
            float weight = falloff * spotLens[i];
            shift += (twisted * (1.0 - weight) - delta) / aspect;
            pull += weight;
        }
        // Where loud lenses overlap, cap the combined pull so the artwork never
        // folds over itself; it only magnifies harder.
        return screenUV + shift * min(1.0, 0.44 / max(pull, 0.001));
    }
    float3 artworkComposition(texture2d<float> image, float2 lensUV, float2 flowUV, constant Uniforms &u) {
        constexpr sampler sampling(coord::normalized, address::clamp_to_edge, filter::linear);
        float3 flow = coverLayers(image, flowUV, u);
        // Drift and tilt the softened cover without warping its large shapes.
        float2 imageSize = float2(image.get_width(), image.get_height());
        float shortSide = min(u.size.x, u.size.y);
        float2 motifSize = imageSize / max(imageSize.x, imageSize.y) * shortSide * 1.42;
        float wide = smoothstep(1.0, 1.6, u.size.x / u.size.y);
        float2 center = float2(mix(0.5, 0.65, wide), 0.48);
        float t = u.time;
        float2 drift = float2(sin(t * 0.27) * 0.085, sin(t * 0.21) * 0.055) * shortSide;
        float tilt = sin(t * 0.19) * 0.11;
        float breathing = 1.0 + u.energy * 0.013 + lowSwell(u) * 0.06 + u.pulse * 0.027;
        float2 point = (lensUV - center) * u.size - drift;
        float2 motifUV = rotatePoint(point, tilt) / (motifSize * breathing) + 0.5;
        // Feather the cover into the moving colors so its rectangular edge disappears.
        float2 margin = min(motifUV, 1.0 - motifUV);
        float2 feather = smoothstep(float2(0.0), float2(0.18), margin);
        return mix(flow, image.sample(sampling, motifUV).rgb, 0.54 * feather.x * feather.y);
    }
    fragment float4 artworkFlowFragment(Vertex v [[stage_in]],
        constant Uniforms &u [[buffer(0)]], texture2d<float> current [[texture(0)]],
        texture2d<float> previous [[texture(1)]]) {
        // The band lenses bend both the flowing layers and the motif. Shading
        // below keeps using the unbent screen position, so it never pumps.
        float2 lensUV = spotLensUV(v.uv, u);
        float2 uv = lensUV;
        float2 p = uv - 0.5;
        float t = u.time;
        // A continuous warp stretches the cover into broad folds at a steady
        // pace; the slow overall energy and the eased low end deepen it.
        // Kicks and melodic notes fold at about 60% of the original accents'
        // strength, eased by the motion model.
        float fold = 0.065 + u.energy * 0.02 + lowSwell(u) * 0.08
            + u.pulse * 0.06 + u.melody * 0.04 + u.melodyPulse * 0.028;
        // Treble adds a small local ripple, never whole-surface expansion.
        uv += float2(sin(p.y * 7.0 + t * 0.31), cos(p.x * 6.0 - t * 0.27)) * (u.detail * 0.008);
        uv += float2(sin(p.y * 4.8 + t * 0.13), cos(p.x * 4.1 - t * 0.11)) * fold;
        uv = rotatePoint(uv - 0.5, sin(t * 0.10) * 0.13 + u.pulse * 0.04) * 0.84 + 0.5;
        float3 color;
        if (u.blend >= 0.999) color = artworkComposition(current, lensUV, uv, u);
        else if (u.blend <= 0.001) color = artworkComposition(previous, lensUV, uv, u);
        else color = mix(artworkComposition(previous, lensUV, uv, u),
                         artworkComposition(current, lensUV, uv, u), u.blend);
        float luminance = dot(color, float3(0.299, 0.587, 0.114));
        color = clamp(luminance + (color - luminance) * 1.65, 0.0, 1.0);
        // The system appearance controls brightness, keeping the cover's hue.
        color *= mix(0.98, 0.73, u.darkness);
        // Compress near-white covers to leave room for the white player chrome.
        float peak = max(color.r, max(color.g, color.b));
        float brightness = dot(color, float3(0.299, 0.587, 0.114));
        // In light appearance a saturated channel can stay brighter than a near-white region.
        float colorAllowance = 0.65 * (1.0 - u.darkness) * (1.0 - u.contrast);
        float highlight = mix(peak, brightness, colorAllowance);
        float ceiling = mix(0.80, 0.68, u.darkness) - u.contrast * 0.10;
        color *= min(1.0, ceiling / max(highlight, 0.001));
        float lightBottomShade = smoothstep(0.55, 1.0, v.uv.y) * 0.05;
        float darkBottomShade = smoothstep(0.15, 1.0, v.uv.y) * 0.14;
        float bottomShade = mix(lightBottomShade, darkBottomShade, u.darkness);
        float edgeShade = smoothstep(0.28, 0.75, length(v.uv - 0.5)) * (0.10 * u.darkness);
        color *= 1.0 - bottomShade - edgeShade - u.contrast * 0.10;
        // Break up 8-bit output bands after all grading/shading. Screen-space
        // noise stays fixed when paused/reduced-motion and never flickers with time.
        float noise = fract(52.9829189 * fract(dot(v.position.xy,
            float2(0.06711056, 0.00583715)))) - 0.5;
        color = clamp(max(color, 0.015) + noise / 255.0, 0.0, 1.0);
        return float4(color, 1.0);
    }
    """
}

/// 把封面模糊成最长边 320px 的半浮点纹理（只做一次，不每帧模糊）
private enum OrbisArtworkFlowPreparation {
    private static let context = CIContext(options: [
        .cacheIntermediates: false,
        .workingFormat: CIFormat.RGBAh.rawValue
    ])

    private static func softenedImage(_ image: CGImage) -> CIImage {
        let fit = min(1, 320 / CGFloat(max(image.width, image.height)))
        let width = max(1, (CGFloat(image.width) * fit).rounded())
        let height = max(1, (CGFloat(image.height) * fit).rounded())
        let source = CIImage(cgImage: image).transformed(by: CGAffineTransform(
            scaleX: width / CGFloat(image.width),
            y: height / CGFloat(image.height)
        ))
        return source.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 14.0])
            .cropped(to: source.extent)
    }

    static func texture(_ image: CGImage, renderer: OrbisArtworkFlowRenderer) -> MTLTexture? {
        guard let device = renderer.device else { return nil }
        let softened = softenedImage(image)
        let width = max(1, Int(ceil(softened.extent.width)))
        let height = max(1, Int(ceil(softened.extent.height)))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        let rowBytes = width * 8
        var pixels = [UInt16](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { bytes in
            guard let address = bytes.baseAddress else { return }
            context.render(
                softened,
                toBitmap: address,
                rowBytes: rowBytes,
                bounds: CGRect(x: 0, y: 0, width: width, height: height),
                format: .RGBAh,
                colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
            )
            texture.replace(
                region: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0,
                withBytes: address,
                bytesPerRow: rowBytes
            )
        }
        return texture
    }
}

/// 渲染在独立串行队列上做，永远不排队过期帧、不在主线程等 nextDrawable
private final class OrbisArtworkFlowFrameProducer: @unchecked Sendable {
    struct Frame: @unchecked Sendable {
        let surface: CAMetalLayer
        let renderer: OrbisArtworkFlowRenderer
        let current: MTLTexture
        let previous: MTLTexture?
        let uniforms: OrbisArtworkFlowRenderer.Uniforms

        func draw() {
            guard let drawable = surface.nextDrawable() else { return }
            renderer.render(target: drawable.texture, current: current, previous: previous,
                            uniforms: uniforms, drawable: drawable)
        }
    }

    private let queue = DispatchQueue(label: "orbis.artwork-flow", qos: .userInitiated,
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
