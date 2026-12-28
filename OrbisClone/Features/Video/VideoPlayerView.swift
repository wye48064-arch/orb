import SwiftUI
import AVKit
import UIKit

extension Array {
    subscript(safe index: Int) -> Element? {
        return index >= 0 && index < count ? self[index] : nil
    }
}

/// 自定义 AVPlayerLayer 容器：可切换 适应 / 填充 显示比例（VideoPlayer 默认无法控制 videoGravity）
struct OrbisPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    let aspectFill: Bool

    func makeUIView(context: Context) -> PlayerContainerView {
        let v = PlayerContainerView()
        v.backgroundColor = .black
        v.playerLayer.player = player
        v.playerLayer.videoGravity = aspectFill ? .resizeAspectFill : .resizeAspect
        return v
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        uiView.playerLayer.videoGravity = aspectFill ? .resizeAspectFill : .resizeAspect
    }

    final class PlayerContainerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

struct VideoPlayerView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var ctx: PlayContext
    @State private var player: AVPlayer?
    @State private var isPlaying = false
    @State private var duration: Double = 0
    @State private var currentTime: Double = 0
    @State private var showControls = true
    @State private var loading = true
    @State private var errorText: String = ""
    @State private var lastSavedTime: Double = 0
    @State private var seekHint: String?

    @State private var timeObserver: Any?
    @State private var endObserver: NSObjectProtocol?
    @State private var statusObserver: NSKeyValueObservation?

    private let speedOptions: [Double] = [0.75, 1.0, 1.25, 1.5, 2.0]

    init(ctx: PlayContext) {
        _ctx = State(initialValue: ctx)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let p = player {
                OrbisPlayerLayerView(player: p, aspectFill: store.state.videoAspectFill)
                    .ignoresSafeArea()
            } else if loading {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(1.3)
            }

            if let hint = seekHint {
                Text(hint)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.58))
                    .clipShape(Capsule())
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }

            if !errorText.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 30))
                        .foregroundColor(.white.opacity(0.85))
                    Text(errorText)
                        .font(.footnote)
                        .foregroundColor(.white.opacity(0.88))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 30)
                    HStack(spacing: 12) {
                        Button("重试") { loadCurrent() }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 20)
                            .frame(height: 36)
                            .background(Color.white)
                            .clipShape(Capsule())
                            .buttonStyle(.plain)
                        Button("返回") { dismissPlayer() }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 20)
                            .frame(height: 36)
                            .overlay(Capsule().stroke(Color.white.opacity(0.5), lineWidth: 1))
                            .buttonStyle(.plain)
                    }
                }
            }

            if showControls {
                controlsOverlay
                    .transition(.opacity)
            } else {
                GeometryReader { geo in
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.easeInOut(duration: 0.18)) { showControls = true }
                        }
                        .highPriorityGesture(
                            SpatialTapGesture(count: 2)
                                .onEnded { value in
                                    let dir: Int = value.location.x < geo.size.width / 2 ? -1 : 1
                                    doubleTapSeek(dir)
                                }
                        )
                }
                .ignoresSafeArea()
            }
        }
        .statusBarHidden(true)
        .onAppear {
            if store.state.videoKeepAwake {
                UIApplication.shared.isIdleTimerDisabled = true
            }
            loadCurrent()
        }
        .onDisappear {
            saveHistory()
            cleanup()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    // MARK: 控制层

    private var controlsOverlay: some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.18)) { showControls = false }
                }

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Button(action: { dismissPlayer() }) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 36, height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(ctx.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text("\(ctx.sourceName) · \(currentLine?.name ?? "") · \(currentEpisode?.title ?? "")")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                    .layoutPriority(1)

                    Spacer(minLength: 2)

                    // 倍速（KSPlayer 风格：播放页直接切换）
                    Button(action: cycleSpeed) {
                        Text(Fmt.speed(store.state.videoSpeed))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 46, height: 30)
                            .background(Color.white.opacity(0.16))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    // 画面比例：适应 / 填充
                    Button(action: toggleAspect) {
                        Image(systemName: store.state.videoAspectFill ? "rectangle.inset.filled" : "rectangle")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 32, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button(action: toggleFavorite) {
                        Image(systemName: isFavorite ? "heart.fill" : "heart")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(isFavorite ? Color(hex: "ff5a6e") : .white)
                            .frame(width: 32, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.top, 4)

                Spacer()

                Button(action: { togglePlay() }) {
                    ZStack {
                        Circle()
                            .fill(Color.black.opacity(0.45))
                            .frame(width: 72, height: 72)
                        if loading {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 28))
                                .foregroundColor(.white)
                        }
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                VStack(spacing: 4) {
                    Slider(
                        value: Binding(get: { currentTime }, set: { seek($0) }),
                        in: 0...max(duration, 0.1)
                    )
                    .tint(.white)
                    HStack {
                        Text(Fmt.duration(currentTime))
                        Spacer()
                        Text(Fmt.duration(duration))
                    }
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.8))

                    HStack(spacing: 20) {
                        Button(action: { playPrev() }) {
                            HStack(spacing: 5) {
                                Image(systemName: "backward.end.fill")
                                Text("上一集")
                            }
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white)
                            .frame(height: 36)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!hasPrev)
                        .opacity(hasPrev ? 1 : 0.35)

                        Spacer()

                        Text(currentLine?.name ?? "")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.65))
                            .lineLimit(1)

                        Spacer()

                        Button(action: { playNext() }) {
                            HStack(spacing: 5) {
                                Text("下一集")
                                Image(systemName: "forward.end.fill")
                            }
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white)
                            .frame(height: 36)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!hasNext)
                        .opacity(hasNext ? 1 : 0.35)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 18)
            }
        }
    }

    // MARK: 剧集信息

    private var currentLine: VideoLine? {
        return ctx.lines[safe: ctx.lineIndex]
    }

    private var currentEpisode: VideoEpisode? {
        guard let line = currentLine else { return nil }
        return line.episodes[safe: ctx.episodeIndex]
    }

    private var hasPrev: Bool {
        return ctx.episodeIndex > 0
    }

    private var hasNext: Bool {
        guard let line = currentLine else { return false }
        return ctx.episodeIndex + 1 < line.episodes.count
    }

    private var isFavorite: Bool {
        store.isVideoFavorite(sourceId: ctx.sourceId, vodId: ctx.vodId)
    }

    // MARK: 播放控制

    private func loadCurrent() {
        cleanup()
        errorText = ""
        loading = true
        isPlaying = false
        duration = 0
        currentTime = 0
        lastSavedTime = 0
        player = nil

        guard let ep = currentEpisode, let url = URL(string: ep.url) else {
            loading = false
            errorText = "没有可播放的剧集"
            return
        }

        let item = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: item)
        p.automaticallyWaitsToMinimizeStalling = true
        player = p

        statusObserver = item.observe(\.status, options: [.new]) { it, _ in
            let status = it.status
            let errMsg = it.error?.localizedDescription
            let d = CMTimeGetSeconds(it.duration)
            DispatchQueue.main.async {
                guard self.player === p else { return }
                if status == .readyToPlay {
                    self.loading = false
                    if d.isFinite && d > 0 { self.duration = d }
                    self.applyResume(p: p)
                    p.playImmediately(atRate: Float(self.store.state.videoSpeed))
                    self.isPlaying = true
                } else if status == .failed {
                    self.loading = false
                    self.isPlaying = false
                    self.errorText = "播放失败：\(errMsg ?? "线路可能已失效，请返回换一条线路或换片源")"
                }
            }
        }

        timeObserver = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { t in
            guard self.player === p else { return }
            let sec = CMTimeGetSeconds(t)
            if sec.isFinite && sec >= 0 {
                self.currentTime = sec
                if sec - self.lastSavedTime >= 5 {
                    self.lastSavedTime = sec
                    self.saveHistory()
                }
            }
            if self.duration <= 0, let dur = p.currentItem?.duration {
                let d = CMTimeGetSeconds(dur)
                if d.isFinite && d > 0 { self.duration = d }
            }
        }

        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { _ in
            self.isPlaying = false
            if self.duration > 0 { self.currentTime = self.duration }
            self.saveHistory()
            if self.hasNext && self.store.state.videoAutoNext {
                self.playNext()
            }
        }
    }

    private func applyResume(p: AVPlayer) {
        guard store.state.videoResume else { return }
        guard let ep = currentEpisode else { return }
        guard let h = store.videoHistory(sourceId: ctx.sourceId, vodId: ctx.vodId) else { return }
        if h.url == ep.url && h.progress > 3 {
            let t = CMTime(seconds: h.progress, preferredTimescale: 600)
            p.seek(to: t)
            currentTime = h.progress
            lastSavedTime = h.progress
        }
    }

    private func togglePlay() {
        guard let p = player else { return }
        if isPlaying {
            p.pause()
            isPlaying = false
            saveHistory()
        } else {
            p.playImmediately(atRate: Float(store.state.videoSpeed))
            isPlaying = true
        }
    }

    private func seek(_ t: Double) {
        let time = CMTime(seconds: max(0, t), preferredTimescale: 600)
        player?.seek(to: time)
        currentTime = max(0, t)
    }

    private func doubleTapSeek(_ direction: Int) {
        let step = store.state.videoSeekSeconds
        let target = min(max(0, currentTime + Double(direction) * step), max(duration, 0))
        seek(target)
        if store.state.hapticsEnabled { Haptics.tap() }
        let hint = "\(direction > 0 ? "快进" : "快退") \(Int(step)) 秒"
        withAnimation(.easeInOut(duration: 0.15)) { seekHint = hint }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            if self.seekHint == hint {
                withAnimation(.easeInOut(duration: 0.2)) { self.seekHint = nil }
            }
        }
    }

    private func cycleSpeed() {
        let cur = store.state.videoSpeed
        let idx = speedOptions.firstIndex(where: { abs($0 - cur) < 0.01 }) ?? 1
        let next = speedOptions[(idx + 1) % speedOptions.count]
        store.state.videoSpeed = next
        if isPlaying, let p = player {
            p.rate = Float(next)
        }
        if store.state.hapticsEnabled { Haptics.tap() }
    }

    private func toggleAspect() {
        store.state.videoAspectFill.toggle()
        if store.state.hapticsEnabled { Haptics.tap() }
    }

    private func toggleFavorite() {
        if store.state.hapticsEnabled { Haptics.tap() }
        let fav = VideoFavorite(
            id: "\(ctx.sourceId)|\(ctx.vodId)",
            sourceId: ctx.sourceId,
            sourceName: ctx.sourceName,
            vodId: ctx.vodId,
            title: ctx.title,
            poster: ctx.poster,
            addedAt: Date()
        )
        store.toggleVideoFavorite(fav)
    }

    private func playNext() {
        guard hasNext else { return }
        ctx.episodeIndex += 1
        loadCurrent()
    }

    private func playPrev() {
        guard hasPrev else { return }
        ctx.episodeIndex -= 1
        loadCurrent()
    }

    private func saveHistory() {
        guard let ep = currentEpisode else { return }
        let h = VideoHistory(
            id: "\(ctx.sourceId)|\(ctx.vodId)",
            sourceId: ctx.sourceId,
            sourceName: ctx.sourceName,
            vodId: ctx.vodId,
            title: ctx.title,
            poster: ctx.poster,
            episodeIndex: ctx.episodeIndex,
            episodeName: ep.title,
            lineIndex: ctx.lineIndex,
            url: ep.url,
            progress: currentTime,
            duration: duration,
            updatedAt: Date()
        )
        store.saveVideoHistory(h)
    }

    private func dismissPlayer() {
        saveHistory()
        cleanup()
        dismiss()
    }

    private func cleanup() {
        if let o = timeObserver {
            player?.removeTimeObserver(o)
            timeObserver = nil
        }
        if let e = endObserver {
            NotificationCenter.default.removeObserver(e)
            endObserver = nil
        }
        statusObserver?.invalidate()
        statusObserver = nil
        player?.pause()
    }
}