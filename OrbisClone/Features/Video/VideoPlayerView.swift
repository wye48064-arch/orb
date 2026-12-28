import SwiftUI
import AVKit

extension Array {
    subscript(safe index: Int) -> Element? {
        return index >= 0 && index < count ? self[index] : nil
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

    @State private var timeObserver: Any?
    @State private var endObserver: NSObjectProtocol?
    @State private var statusObserver: NSKeyValueObservation?

    init(ctx: PlayContext) {
        _ctx = State(initialValue: ctx)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let p = player {
                VideoPlayer(player: p)
                    .ignoresSafeArea()
            } else if loading {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(1.3)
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
            } else {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.18)) { showControls = true }
                    }
            }
        }
        .statusBarHidden(true)
        .onAppear {
            loadCurrent()
        }
        .onDisappear {
            saveHistory()
            cleanup()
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
                HStack(spacing: 10) {
                    Button(action: { dismissPlayer() }) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 40, height: 40)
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
                    Spacer()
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

        statusObserver = item.observe(\.status, options: [.new]) { [weak self] it, _ in
            let status = it.status
            let errMsg = it.error?.localizedDescription
            let d = CMTimeGetSeconds(it.duration)
            DispatchQueue.main.async {
                guard let self = self, self.player === p else { return }
                if status == .readyToPlay {
                    self.loading = false
                    if d.isFinite && d > 0 { self.duration = d }
                    self.applyResume(p: p)
                    p.play()
                    self.isPlaying = true
                } else if status == .failed {
                    self.loading = false
                    self.isPlaying = false
                    self.errorText = "播放失败：\(errMsg ?? "线路可能已失效，请返回换一条线路或换片源")"
                }
            }
        }

        timeObserver = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            guard let self = self, self.player === p else { return }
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

        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.isPlaying = false
            if self.duration > 0 { self.currentTime = self.duration }
            self.saveHistory()
            if self.hasNext {
                self.playNext()
            }
        }
    }

    private func applyResume(p: AVPlayer) {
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
            p.play()
            isPlaying = true
        }
    }

    private func seek(_ t: Double) {
        let time = CMTime(seconds: max(0, t), preferredTimescale: 600)
        player?.seek(to: time)
        currentTime = max(0, t)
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