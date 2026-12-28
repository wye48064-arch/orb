import SwiftUI
import UIKit

struct NowPlayingView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var showQueue = false
    @State private var artwork: UIImage?
    @State private var displayTime: Double = 0
    @State private var scrubTime: Double = 0
    @State private var isScrubbing = false
    @State private var wasPlayingBeforeScrub = false

    private let uiTimer = Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { geo in
            let coverSide = min(geo.size.width * 0.8, geo.size.height * 0.38)
            let lyricHeight = min(150, max(84, geo.size.height * 0.16))
            ZStack {
                ambientBackground
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 10)
                    coverArtwork(side: coverSide)
                    Spacer(minLength: 16)
                    songInfo
                    progressSection
                    if !player.lyrics.isEmpty {
                        lyricSection(height: lyricHeight)
                            .padding(.top, 12)
                    }
                    Spacer(minLength: 8)
                    controls
                }
                .padding(.horizontal, 24)
                .padding(.top, 6)
                .padding(.bottom, 8)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            }
        }
        .preferredColorScheme(.dark)
        .onReceive(uiTimer) { _ in
            guard !isScrubbing else { return }
            let t = player.currentPlaybackTime
            if abs(t - displayTime) > 0.01 {
                displayTime = t
            }
        }
        .onChange(of: player.current?.id) { _ in
            isScrubbing = false
            scrubTime = 0
            displayTime = 0
        }
        .task(id: player.current?.cover ?? "") {
            await loadArtwork(coverString: player.current?.cover ?? "")
        }
        .sheet(isPresented: $showQueue) {
            NowPlayingQueueSheet()
                .environmentObject(player)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(.dark)
        }
    }

    // MARK: 氛围背景（封面高斯模糊 + 压暗）

    private var ambientBackground: some View {
        ZStack {
            Color(hex: "0c0c0e")

            if let art = artwork {
                GeometryReader { geo in
                    Image(uiImage: art)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .blur(radius: 55, opaque: true)
                        .scaleEffect(1.25)
                        .saturation(1.35)
                        .id(ObjectIdentifier(art))
                        .transition(.opacity)
                }
            } else {
                LinearGradient(
                    colors: [pal.accent.opacity(0.34), Color(hex: "1a1816"), Color(hex: "0c0c0e")],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .transition(.opacity)
            }

            LinearGradient(
                colors: [Color.black.opacity(0.18), Color.black.opacity(0.42), Color.black.opacity(0.72)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    @MainActor
    private func loadArtwork(coverString: String) async {
        guard !coverString.isEmpty, let url = URL(string: coverString) else {
            withAnimation(.easeInOut(duration: 0.55)) { artwork = nil }
            return
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard !Task.isCancelled, let img = UIImage(data: data),
                  (player.current?.cover ?? "") == coverString else { return }
            withAnimation(.easeInOut(duration: 0.85)) {
                artwork = img
            }
        } catch {
            guard !Task.isCancelled, (player.current?.cover ?? "") == coverString else { return }
            withAnimation(.easeInOut(duration: 0.55)) { artwork = nil }
        }
    }

    // MARK: 顶栏

    private var topBar: some View {
        HStack(spacing: 0) {
            Button(action: { dismiss() }) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            VStack(spacing: 1) {
                Text("正在播放")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(2)
                    .foregroundColor(.white.opacity(0.6))
                if let song = player.current {
                    Text(sourceName(for: song))
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.42))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            Color.clear
                .frame(width: 44, height: 44)
        }
    }

    // MARK: 方形大封面

    private func coverArtwork(side: CGFloat) -> some View {
        ZStack {
            if let art = artwork {
                Image(uiImage: art)
                    .resizable()
                    .scaledToFill()
                    .frame(width: side, height: side)
                    .clipped()
                    .id(ObjectIdentifier(art))
                    .transition(.opacity)
            } else {
                coverFallback
                    .frame(width: side, height: side)
                    .transition(.opacity)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.8)
        )
        .shadow(color: Color.black.opacity(0.5), radius: 26, x: 0, y: 16)
        .scaleEffect(player.isPlaying ? 1.0 : 0.92)
        .animation(.spring(response: 0.42, dampingFraction: 0.78), value: player.isPlaying)
    }

    private var coverFallback: some View {
        ZStack {
            LinearGradient(
                colors: [pal.accent.opacity(0.85), Color(hex: "231f1b")],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "music.note")
                .font(.system(size: 54, weight: .ultraLight))
                .foregroundColor(.white.opacity(0.85))
        }
    }

    // MARK: 歌曲信息（左对齐 + 右侧收藏）

    private var songInfo: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(player.current?.name ?? "未在播放")
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .multilineTextAlignment(.leading)
                Text(player.current?.artist ?? "")
                    .font(.system(size: 15))
                    .foregroundColor(.white.opacity(0.58))
                    .lineLimit(1)
                    .multilineTextAlignment(.leading)
                if let err = player.errorText {
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "ff8a7a"))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .padding(.top, 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: {
                if let song = player.current { store.toggleFavorite(song) }
            }) {
                Image(systemName: isCurrentFavorite ? "heart.fill" : "heart")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundColor(isCurrentFavorite ? Color.white : Color.white.opacity(0.82))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isCurrentFavorite ? "取消收藏" : "收藏")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 细线进度条

    private var progressSection: some View {
        let total = max(player.duration, 0)
        let displayed = isScrubbing ? scrubTime : min(max(displayTime, 0), max(total, 0.01))
        return VStack(spacing: 6) {
            NowPlayingScrubber(
                time: displayed,
                duration: max(total, 0.01),
                isScrubbing: isScrubbing,
                onScrubChanged: { value in
                    if !isScrubbing {
                        wasPlayingBeforeScrub = player.isPlaying
                        isScrubbing = true
                    }
                    scrubTime = value
                },
                onScrubEnded: { value in
                    let target = max(0, min(value, max(total, 0.01)))
                    scrubTime = target
                    displayTime = target
                    isScrubbing = false
                    player.seek(target, resume: wasPlayingBeforeScrub)
                }
            )
            .padding(.top, 2)

            HStack {
                Text(Fmt.duration(displayed))
                Spacer()
                Text(Fmt.duration(total))
            }
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundColor(.white.opacity(0.5))
        }
        .padding(.top, 16)
    }

    // MARK: 同步歌词（无歌词时整段隐藏）

    private var currentLyricIndex: Int {
        let lines = player.lyrics
        guard !lines.isEmpty else { return -1 }
        let t = (isScrubbing ? scrubTime : displayTime) + 0.2
        var idx = -1
        for (i, l) in lines.enumerated() {
            if l.time <= t { idx = i } else { break }
        }
        return idx
    }

    private func lyricSection(height: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 12) {
                    ForEach(player.lyrics.indices, id: \.self) { i in
                        let active = i == currentLyricIndex
                        Text(player.lyrics[i].text)
                            .font(.system(size: active ? 17 : 14, weight: active ? .semibold : .regular))
                            .foregroundColor(active ? Color.white : Color.white.opacity(0.38))
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .scaleEffect(active ? 1.0 : 0.96)
                            .id(i)
                    }
                }
                .padding(.vertical, max(16, height * 0.42))
                .animation(.easeInOut(duration: 0.25), value: currentLyricIndex)
            }
            .frame(height: height)
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.18),
                        .init(color: .black, location: 0.82),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .onChange(of: currentLyricIndex) { idx in
                guard idx >= 0 else { return }
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo(idx, anchor: .center)
                }
            }
            .onChange(of: player.lyrics.count) { _ in
                let idx = currentLyricIndex
                guard idx >= 0 else { return }
                DispatchQueue.main.async {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        proxy.scrollTo(idx, anchor: .center)
                    }
                }
            }
        }
    }

    // MARK: 五个控制按钮

    private var controls: some View {
        HStack(spacing: 0) {
            controlButton(symbol: modeSymbol, size: 18) {
                player.toggleMode()
            }
            controlButton(symbol: "backward.fill", size: 25) {
                player.prev()
            }
            playPauseButton
            controlButton(symbol: "forward.fill", size: 25) {
                player.next()
            }
            controlButton(symbol: "list.bullet", size: 19) {
                showQueue = true
            }
        }
        .frame(height: 64)
        .padding(.top, 6)
    }

    private func controlButton(symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 64)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    private var playPauseButton: some View {
        Button(action: { player.toggle() }) {
            Group {
                if player.loading {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                        .frame(width: 44, height: 44)
                } else {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 42, weight: .semibold))
                        .foregroundColor(.white)
                        .offset(x: player.isPlaying ? 0 : 2)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    private var modeSymbol: String {
        switch player.playMode {
        case 1: return "repeat.1"
        case 2: return "shuffle"
        default: return "repeat"
        }
    }

    private var isCurrentFavorite: Bool {
        guard let song = player.current else { return false }
        return store.isFavorite(song)
    }

    private func sourceName(for song: Song) -> String {
        switch song.kind {
        case "netease": return "网易云音乐 · 直连"
        case "itunes": return "Apple iTunes · 30 秒试听"
        case "gd": return "GD 聚合音源"
        case "custom": return "自定义音源"
        default: return "Orbis 音库"
        }
    }
}

// MARK: - 细线进度条

private struct NowPlayingScrubber: View {
    let time: Double
    let duration: Double
    let isScrubbing: Bool
    let onScrubChanged: (Double) -> Void
    let onScrubEnded: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let ratio = CGFloat(min(max(duration > 0 ? time / duration : 0, 0), 1))
            let trackHeight: CGFloat = isScrubbing ? 7 : 4
            let knobSize: CGFloat = isScrubbing ? 14 : 9
            let knobX = min(max(width * ratio - knobSize / 2, 0), max(width - knobSize, 0))

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.22))
                    .frame(width: width, height: trackHeight)
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.92))
                    .frame(width: max(0, width * ratio), height: trackHeight)
                Circle()
                    .fill(Color.white)
                    .frame(width: knobSize, height: knobSize)
                    .offset(x: knobX)
                    .shadow(color: Color.black.opacity(0.25), radius: 2, y: 1)
            }
            .frame(width: width, height: geo.size.height, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let x = min(max(value.location.x, 0), width)
                        onScrubChanged(Double(x / width) * duration)
                    }
                    .onEnded { value in
                        let x = min(max(value.location.x, 0), width)
                        onScrubEnded(Double(x / width) * duration)
                    }
            )
            .animation(.easeInOut(duration: 0.16), value: isScrubbing)
        }
        .frame(height: 30)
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