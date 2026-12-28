import SwiftUI

struct VideoDetailView: View {
    let source: VideoSource
    let brief: VideoBrief

    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var detail: VideoDetail?
    @State private var loading = true
    @State private var failed = false
    @State private var selectedLine = 0
    @State private var showFullIntro = false
    @State private var playCtx: PlayContext?

    private let episodeColumns = [
        GridItem(.adaptive(minimum: 76), spacing: 8)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                OrbisBackdrop(pal: pal).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        hero
                        if loading {
                            LoadingRow(text: "正在获取线路与剧集…")
                        } else if failed {
                            failureBox
                        } else if let d = detail {
                            actionRow(d)
                            introSection(d)
                            lineSection(d)
                            episodeSection(d)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 30)
                }
            }
            .navigationTitle(detail?.title.isEmpty == false ? (detail?.title ?? brief.title) : brief.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: toggleFavorite) {
                        Image(systemName: isFavorite ? "heart.fill" : "heart")
                            .foregroundColor(isFavorite ? Color.red : pal.accent)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundColor(pal.accent)
                }
            }
        }
        .task { await load() }
        .fullScreenCover(item: $playCtx) { ctx in
            VideoPlayerView(ctx: ctx)
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
    }

    // MARK: 头部信息

    private var hero: some View {
        HStack(alignment: .top, spacing: 12) {
            Poster(url: brief.poster, corner: 12)
                .frame(width: 108, height: 156)
                .shadow(color: Color.black.opacity(0.16), radius: 8, y: 4)
            VStack(alignment: .leading, spacing: 8) {
                Text(brief.title)
                    .font(.system(size: 19, weight: .semibold, design: .serif))
                    .foregroundColor(pal.ink)
                    .lineLimit(3)
                HStack(spacing: 6) {
                    if !brief.year.isEmpty { TagChip(text: brief.year, tint: pal.accent) }
                    if !brief.area.isEmpty { TagChip(text: brief.area, tint: pal.sub) }
                    if !brief.typeName.isEmpty { TagChip(text: brief.typeName, tint: pal.sub) }
                    if !brief.remark.isEmpty { TagChip(text: brief.remark, tint: pal.accent) }
                }
                if !brief.score.isEmpty && brief.score != "0.0" && brief.score != "0" {
                    HStack(spacing: 4) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 11))
                            .foregroundColor(Color(hex: "d8a24a"))
                        Text(brief.score)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Color(hex: "d8a24a"))
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    TagChip(text: brief.sourceName, tint: pal.accent)
                    Text(URL(string: source.api)?.host ?? "")
                        .font(.system(size: 10))
                        .foregroundColor(pal.sub)
                        .lineLimit(1)
                }
            }
            .frame(height: 156, alignment: .topLeading)
        }
    }

    private var failureBox: some View {
        VStack(spacing: 12) {
            EmptyHint(icon: "exclamationmark.triangle", title: "获取详情失败", detail: "该片源可能暂时不可用，或线路解析失败。可返回换一个片源/搜索词重试。")
            Button(action: { Task { await load() } }) {
                Text("重试")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 26)
                    .frame(height: 38)
                    .background(pal.accent)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .cardStyle()
    }

    // MARK: 操作按钮

    private func actionRow(_ d: VideoDetail) -> some View {
        HStack(spacing: 10) {
            if let h = historyForBook {
                Button(action: { resume() }) {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                        Text("继续观看 · \(h.episodeName.isEmpty ? "第 \(h.episodeIndex + 1) 集" : h.episodeName)")
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(pal.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)

                Button(action: { play(lineIndex: 0, episodeIndex: 0) }) {
                    Text("从头播放")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(pal.ink)
                        .padding(.horizontal, 16)
                        .frame(height: 46)
                        .cardStyle(corner: 14)
                }
                .buttonStyle(.plain)
            } else {
                Button(action: { play(lineIndex: 0, episodeIndex: 0) }) {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                        Text("立即播放 · \(d.lines.first?.episodes.first?.title ?? "正片")")
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(pal.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: 简介

    private func introSection(_ d: VideoDetail) -> some View {
        let text = d.intro.isEmpty ? (brief.brief.isEmpty ? "暂无简介" : brief.brief) : d.intro
        return VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "简介")
            VStack(alignment: .leading, spacing: 6) {
                Text(text)
                    .font(.system(size: 13))
                    .foregroundColor(pal.ink.opacity(0.86))
                    .lineSpacing(4)
                    .lineLimit(showFullIntro ? nil : 3)
                if text.count > 60 {
                    Button(action: { showFullIntro.toggle() }) {
                        Text(showFullIntro ? "收起" : "展开全部")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(pal.accent)
                    }
                    .buttonStyle(.plain)
                }
                if !d.director.isEmpty {
                    Text("导演：\(d.director)")
                        .font(.system(size: 11))
                        .foregroundColor(pal.sub)
                        .lineLimit(2)
                }
                if !d.actor.isEmpty {
                    Text("主演：\(d.actor)")
                        .font(.system(size: 11))
                        .foregroundColor(pal.sub)
                        .lineLimit(2)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle(corner: 14)
        }
    }

    // MARK: 线路

    private func lineSection(_ d: VideoDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "播放线路", trailing: "m3u8 线路已优先")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(d.lines.indices, id: \.self) { i in
                        let selected = selectedLine == i
                        Button(action: { selectedLine = i }) {
                            Text(d.lines[i].name)
                                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                .foregroundColor(selected ? .white : pal.sub)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(selected ? pal.accent : pal.card)
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(pal.line, lineWidth: selected ? 0 : 0.6))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: 剧集

    private func episodeSection(_ d: VideoDetail) -> some View {
        Group {
            if selectedLine >= 0 && selectedLine < d.lines.count {
                let line = d.lines[selectedLine]
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: "选集", trailing: "\(line.episodes.count) 集 · \(line.name)")
                    LazyVGrid(columns: episodeColumns, spacing: 8) {
                        ForEach(line.episodes.indices, id: \.self) { i in
                            let ep = line.episodes[i]
                            let current = isCurrentEpisode(lineIndex: selectedLine, episodeIndex: i, url: ep.url)
                            Button(action: { play(lineIndex: selectedLine, episodeIndex: i) }) {
                                Text(ep.title)
                                    .font(.system(size: 12, weight: current ? .semibold : .regular))
                                    .foregroundColor(current ? .white : pal.ink)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 36)
                                    .background(current ? pal.accent : pal.card)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(pal.line, lineWidth: current ? 0 : 0.6)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: 逻辑

    private var historyForBook: VideoHistory? {
        store.videoHistory(sourceId: source.id, vodId: brief.vodId)
    }

    private var isFavorite: Bool {
        store.isVideoFavorite(sourceId: source.id, vodId: brief.vodId)
    }

    private func toggleFavorite() {
        if store.state.hapticsEnabled { Haptics.tap() }
        let fav = VideoFavorite(
            id: "\(source.id)|\(brief.vodId)",
            sourceId: source.id,
            sourceName: source.name,
            vodId: brief.vodId,
            title: brief.title,
            poster: brief.poster,
            remark: brief.remark,
            year: brief.year,
            area: brief.area,
            typeName: brief.typeName,
            actor: brief.actor,
            director: brief.director,
            brief: brief.brief,
            score: brief.score,
            categoryId: brief.categoryId,
            addedAt: Date()
        )
        store.toggleVideoFavorite(fav)
    }

    private func isCurrentEpisode(lineIndex: Int, episodeIndex: Int, url: String) -> Bool {
        guard let h = historyForBook else { return false }
        return h.lineIndex == lineIndex && h.episodeIndex == episodeIndex
    }

    @MainActor
    private func load() async {
        loading = true
        failed = false
        let d = await VideoService.fetchDetail(source: source, vodId: brief.vodId)
        detail = d
        loading = false
        if let d = d, !d.lines.isEmpty {
            failed = false
            if let h = historyForBook, h.lineIndex >= 0, h.lineIndex < d.lines.count {
                selectedLine = h.lineIndex
            } else {
                selectedLine = 0
            }
        } else {
            failed = true
        }
    }

    private func play(lineIndex: Int, episodeIndex: Int) {
        let ctx = VideoService.makeContext(
            source: source, vodId: brief.vodId, title: brief.title, poster: brief.poster,
            detail: detail, lineIndex: lineIndex, episodeIndex: episodeIndex
        )
        if let ctx = ctx {
            playCtx = ctx
        } else {
            store.showToast("无法播放：没有可用线路")
        }
    }

    private func resume() {
        if let h = historyForBook {
            play(lineIndex: h.lineIndex, episodeIndex: h.episodeIndex)
        } else {
            play(lineIndex: 0, episodeIndex: 0)
        }
    }
}