import SwiftUI

struct NowPlayingView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var angle: Double = 0
    private let timer = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [pal.accent.opacity(0.55), Color(hex: "16130f"), Color(hex: "0d0c0b")],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 8)
                disc
                Spacer(minLength: 12)
                info
                progressBar
                lyricBox
                controls
                Spacer(minLength: 12)
            }
            .padding(.horizontal, 22)
        }
        .preferredColorScheme(.dark)
        .onReceive(timer) { _ in
            if player.isPlaying {
                angle += 0.35
                if angle >= 360 { angle -= 360 }
            }
        }
    }

    // MARK: 顶栏

    private var topBar: some View {
        HStack {
            Button(action: { dismiss() }) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.white.opacity(0.9))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer()
            VStack(spacing: 1) {
                Text("正在播放")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(2)
                    .foregroundColor(.white.opacity(0.55))
                if let song = player.current {
                    Text(sourceName(for: song))
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.45))
                }
            }
            Spacer()
            Button(action: {
                if let song = player.current { store.toggleFavorite(song) }
            }) {
                Image(systemName: isCurrentFavorite ? "heart.fill" : "heart")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.white.opacity(0.9))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 6)
    }

    // MARK: 黑胶

    private var disc: some View {
        ZStack {
            // 外圈黑胶
            Circle()
                .fill(
                    AngularGradient(
                        gradient: Gradient(colors: [
                            Color(hex: "1a1a1a"), Color(hex: "2c2c2c"), Color(hex: "141414"),
                            Color(hex: "2a2a2a"), Color(hex: "181818"), Color(hex: "262626"),
                            Color(hex: "151515"), Color(hex: "2c2c2c"), Color(hex: "1a1a1a")
                        ]),
                        center: .center
                    )
                )
                .frame(width: 272, height: 272)
                .overlay(
                    Circle().stroke(Color.white.opacity(0.08), lineWidth: 1)
                )
                .overlay(
                    Circle().stroke(Color.white.opacity(0.06), lineWidth: 1).padding(16)
                )
                .overlay(
                    Circle().stroke(Color.white.opacity(0.05), lineWidth: 1).padding(30)
                )
                .overlay(
                    Circle().stroke(Color.white.opacity(0.05), lineWidth: 1).padding(44)
                )
                .shadow(color: Color.black.opacity(0.5), radius: 22, y: 12)

            // 旋转的封面
            coverView
                .frame(width: 150, height: 150)
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 2))
                .rotationEffect(.degrees(angle))
                .shadow(color: Color.black.opacity(0.35), radius: 8, y: 4)

            // 中心轴
            Circle()
                .fill(Color(hex: "0f0e0d"))
                .frame(width: 16, height: 16)
                .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
        }
        .frame(height: 280)
    }

    @ViewBuilder
    private var coverView: some View {
        if let song = player.current, !song.cover.isEmpty, let u = URL(string: song.cover) {
            AsyncImage(url: u) { phase in
                if case .success(let img) = phase {
                    img.resizable().aspectRatio(contentMode: .fill)
                } else {
                    coverFallback
                }
            }
        } else {
            coverFallback
        }
    }

    private var coverFallback: some View {
        ZStack {
            LinearGradient(colors: [pal.accent, Color(hex: "2a231c")], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "music.note")
                .font(.system(size: 44, weight: .light))
                .foregroundColor(.white.opacity(0.85))
        }
    }

    // MARK: 歌曲信息

    private var info: some View {
        VStack(spacing: 4) {
            Text(player.current?.name ?? "未在播放")
                .font(.system(size: 22, weight: .semibold, design: .serif))
                .foregroundColor(.white)
                .lineLimit(1)
            Text(player.current?.artist ?? "")
                .font(.system(size: 14))
                .foregroundColor(.white.opacity(0.7))
                .lineLimit(1)
            if let album = player.current?.album, !album.isEmpty {
                Text(album)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.45))
                    .lineLimit(1)
            }
            if let err = player.errorText {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: "ff8a7a"))
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)
            }
        }
        .padding(.horizontal, 10)
    }

    // MARK: 进度

    private var progressBar: some View {
        VStack(spacing: 4) {
            Slider(
                value: Binding(get: { player.progress }, set: { player.seek($0) }),
                in: 0...max(player.duration, 0.1)
            )
            .tint(.white.opacity(0.85))
            HStack {
                Text(Fmt.duration(player.progress))
                Spacer()
                Text(Fmt.duration(player.duration))
            }
            .font(.system(size: 11))
            .foregroundColor(.white.opacity(0.55))
        }
        .padding(.top, 14)
    }

    // MARK: 歌词

    private var currentLyricIndex: Int {
        let lines = player.lyrics
        if lines.isEmpty { return -1 }
        let t = player.progress + 0.3
        var idx = 0
        for (i, l) in lines.enumerated() {
            if l.time <= t { idx = i } else { break }
        }
        return idx
    }

    private var lyricBox: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 8) {
                    if player.lyrics.isEmpty {
                        Text(player.loading ? "歌词加载中…" : "暂无歌词")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.45))
                            .padding(.top, 30)
                    } else {
                        ForEach(player.lyrics.indices, id: \.self) { i in
                            Text(player.lyrics[i].text)
                                .font(.system(size: i == currentLyricIndex ? 15 : 13, weight: i == currentLyricIndex ? .semibold : .regular))
                                .foregroundColor(i == currentLyricIndex ? .white : .white.opacity(0.42))
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .id(i)
                        }
                    }
                }
                .padding(.vertical, 44)
            }
            .onChange(of: currentLyricIndex) { idx in
                if idx >= 0 {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        proxy.scrollTo(idx, anchor: .center)
                    }
                }
            }
        }
        .frame(height: 132)
        .padding(.top, 6)
    }

    // MARK: 控制条

    private var controls: some View {
        HStack(spacing: 0) {
            Button(action: { player.toggleMode() }) {
                Image(systemName: modeSymbol)
                    .font(.system(size: 17))
                    .foregroundColor(.white.opacity(0.8))
                    .frame(width: 52, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer()

            Button(action: { player.prev() }) {
                Image(systemName: "backward.fill")
                    .font(.system(size: 22))
                    .foregroundColor(.white)
                    .frame(width: 52, height: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer()

            Button(action: { player.toggle() }) {
                ZStack {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 64, height: 64)
                    if player.loading {
                        ProgressView()
                            .tint(Color(hex: "16130f"))
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundColor(Color(hex: "16130f"))
                            .offset(x: player.isPlaying ? 0 : 2)
                    }
                }
            }
            .buttonStyle(.plain)

            Spacer()

            Button(action: { player.next() }) {
                Image(systemName: "forward.fill")
                    .font(.system(size: 22))
                    .foregroundColor(.white)
                    .frame(width: 52, height: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer()

            Button(action: { player.toggleMode() }) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 16))
                    .foregroundColor(.white.opacity(0.7))
                    .frame(width: 52, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 14)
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