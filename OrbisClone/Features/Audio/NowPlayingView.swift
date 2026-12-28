import SwiftUI
import UIKit
import AVFoundation
import AVKit
import MediaPlayer

// MARK: - 正在播放（Apple Music 风格：封面模式 / 歌词模式）

struct NowPlayingView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.orbis) private var pal

    @Namespace private var coverSpace

    @State private var artwork: UIImage?
    @State private var lyricMode = false
    @State private var showQueue = false
    @State private var showMore = false
    /// 切歌时封面淡入用（0 → 1）
    @State private var artFade: Double = 1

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
        // 背景铺满整屏（含状态栏区域），内容仍严格留在 sheet 安全区内
        ZStack {
            ambientBackground
                .ignoresSafeArea()

            GeometryReader { geo in
                let plan = PhonePlayerPlan(size: geo.size)
                ZStack(alignment: .topTrailing) {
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
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            }
        }
        .preferredColorScheme(.dark)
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
            // 切歌：封面横滑 + 淡入，标题同步滑入
            slideX = 30
            artFade = 0
            withAnimation(.spring(response: 0.52, dampingFraction: 0.9)) {
                slideX = 0
                artFade = 1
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
        }
        .sheet(isPresented: $showQueue) {
            NowPlayingQueueSheet()
                .environmentObject(player)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(.dark)
        }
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

    // MARK: 氛围背景（模糊 + 压暗 + 降饱和）

    private var ambientBackground: some View {
        GeometryReader { geo in
            ZStack {
                Color(hex: "0a0a0c")

                if let art = artwork {
                    Image(uiImage: art)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 70, opaque: true)
                        .saturation(0.45)
                        .scaleEffect(1.35)
                        .transition(.opacity)
                } else {
                    LinearGradient(
                        colors: [Color(hex: "22201e"), Color(hex: "0d0d0f")],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .transition(.opacity)
                }

                LinearGradient(
                    colors: [
                        Color.black.opacity(0.42),
                        Color.black.opacity(0.55),
                        Color.black.opacity(0.78)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.6), value: artwork.map { ObjectIdentifier($0) })
    }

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

    private func bigCover(side: CGFloat) -> some View {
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
            .offset(x: slideX)
            .opacity(artFade)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { lyricMode = true }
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
            withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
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
            return plan.lyricsTopPadding + PhonePlayerPlan.headerHeight + 10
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
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
        )
        .shadow(color: Color.black.opacity(0.38), radius: 26, x: 0, y: 14)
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
        topPadding = min(44, max(24, h * 0.048))
        bottomGap = max(24, min(34, h * 0.038))
        lyricsTopPadding = min(26, max(8, h * 0.022))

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