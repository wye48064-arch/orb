import SwiftUI
import WebKit

struct ReaderColors {
    let bg: String
    let fg: String
    let sub: String
}

func readerColors(_ name: String) -> ReaderColors {
    switch name {
    case "sepia": return ReaderColors(bg: "#f4ecd8", fg: "#4b3b28", sub: "#8a765c")
    case "night": return ReaderColors(bg: "#141414", fg: "#b9b3a6", sub: "#6e6a60")
    case "green": return ReaderColors(bg: "#dce8d4", fg: "#2c3a2a", sub: "#6b7a68")
    default: return ReaderColors(bg: "#faf7f0", fg: "#2e2a24", sub: "#8c8375")
    }
}

let readerThemeList: [(String, String, String)] = [
    ("paper", "纸白", "#faf7f0"),
    ("sepia", "羊皮", "#f4ecd8"),
    ("green", "墨绿", "#dce8d4"),
    ("night", "深夜", "#141414")
]

func buildReaderHTML(title: String, content: String, settings: AppState, colors: ReaderColors) -> String {
    let isHTML = content.contains("<") && content.contains(">")
    var bodyHTML = ""
    if isHTML {
        bodyHTML = content
    } else {
        var parts: [String] = []
        for raw in content.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            parts.append("<p>" + Net.escapeHTML(line) + "</p>")
        }
        bodyHTML = parts.joined(separator: "\n")
    }
    let fontSize = max(12, min(30, settings.fontSize))
    let lineHeight = max(1.2, min(2.6, settings.lineHeight))
    let css = """
    html,body{margin:0;padding:0;background:\(colors.bg);color:\(colors.fg);-webkit-text-size-adjust:none;}
    body{font-family:-apple-system,"Songti SC","STSong","Noto Serif CJK SC",serif;font-size:\(fontSize)px;line-height:\(lineHeight);padding:20px 20px 70px;word-wrap:break-word;overflow-wrap:break-word;}
    h1.chapter-title{font-size:\(fontSize + 4)px;font-weight:700;margin:4px 0 1.1em;line-height:1.4;text-align:left;color:\(colors.fg);}
    p{margin:0 0 0.8em;text-indent:2em;text-align:justify;}
    .epub{padding:0;}
    .epub p{text-indent:0;margin:0 0 0.8em;}
    .epub img{max-width:100%;height:auto;}
    .epub h1,.epub h2,.epub h3{line-height:1.4;margin:0.9em 0 0.5em;font-weight:700;}
    .epub blockquote{margin:0.8em 0;padding:0.2em 0.8em;border-left:3px solid \(colors.sub);color:\(colors.sub);}
    hr{border:none;height:1px;background:\(colors.sub);opacity:0.25;margin:1.2em 0;}
    a{color:\(colors.fg);}
    """
    let bodyClass = isHTML ? "epub" : "txt"
    return """
    <!DOCTYPE html>
    <html><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
    <style>\(css)</style></head>
    <body class="\(bodyClass)">
    <h1 class="chapter-title">\(Net.escapeHTML(title))</h1>
    <div class="\(bodyClass)">\(bodyHTML)</div>
    </body></html>
    """
}

// MARK: - WKWebView 阅读视图

struct ReaderWebView: UIViewRepresentable {
    let html: String
    let onTap: () -> Void
    let onProgress: (Double) -> Void

    final class Coordinator: NSObject, WKNavigationDelegate, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var onTap: (() -> Void)?
        var onProgress: ((Double) -> Void)?
        var lastHTML = ""
        var lastReported: Double = -1

        @objc func handleTap() {
            onTap?()
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            return true
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            report(scrollView)
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            report(scrollView)
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { report(scrollView) }
        }

        func report(_ sv: UIScrollView) {
            let maxY = max(sv.contentSize.height - sv.bounds.height, 1)
            let p = Double(min(max(sv.contentOffset.y / maxY, 0), 1))
            if abs(p - lastReported) > 0.01 {
                lastReported = p
                onProgress?(p)
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = context.coordinator
        wv.scrollView.delegate = context.coordinator
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.backgroundColor = .clear
        wv.scrollView.showsVerticalScrollIndicator = false
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap))
        tap.delegate = context.coordinator
        tap.numberOfTapsRequired = 1
        wv.scrollView.addGestureRecognizer(tap)
        context.coordinator.onTap = onTap
        context.coordinator.onProgress = onProgress
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.onTap = onTap
        context.coordinator.onProgress = onProgress
        if context.coordinator.lastHTML != html {
            context.coordinator.lastHTML = html
            context.coordinator.lastReported = -1
            uiView.loadHTMLString(html, baseURL: nil)
        }
    }
}

// MARK: - 阅读器

struct BookReaderView: View {
    let bookId: String
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var chapters: [BookChapter] = []
    @State private var index: Int = 0
    @State private var loading = false
    @State private var errorText = ""
    @State private var showTOC = false
    @State private var showSettings = false
    @State private var showChrome = true
    @State private var prepared = false
    @State private var savedProgress: Double = 0

    private var book: Book? { store.book(by: bookId) }

    private var colors: ReaderColors { readerColors(store.state.readerTheme) }

    private var chapterTitle: String {
        if index >= 0 && index < chapters.count { return chapters[index].title }
        return book?.title ?? ""
    }

    private var currentContent: String {
        if index >= 0 && index < chapters.count { return chapters[index].content }
        return ""
    }

    private var html: String {
        let content = currentContent
        if content.isEmpty { return "" }
        return buildReaderHTML(title: chapterTitle, content: content, settings: store.state, colors: colors)
    }

    var body: some View {
        ZStack {
            Color(hex: colors.bg).ignoresSafeArea()
            contentArea
            if !chapters.isEmpty && showChrome {
                VStack(spacing: 0) {
                    topBar
                    Spacer()
                    bottomBar
                }
                .transition(.opacity)
            }
        }
        .task { await prepare() }
        .onDisappear {
            store.saveReadingProgress(bookId: bookId, chapterIndex: index, progress: savedProgress)
            store.save()
        }
        .sheet(isPresented: $showTOC) {
            tocSheet
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
        .sheet(isPresented: $showSettings) {
            readerSettingsSheet
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
    }

    // MARK: 内容区

    @ViewBuilder
    private var contentArea: some View {
        if chapters.isEmpty {
            VStack(spacing: 14) {
                if book == nil {
                    Text("书籍不存在或已移除")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    Button("返回") { dismiss() }
                        .buttonStyle(.bordered)
                } else {
                    ProgressView()
                }
            }
        } else if html.isEmpty {
            VStack(spacing: 12) {
                if loading {
                    LoadingRow(text: "正在加载正文…")
                } else {
                    Text(errorText.isEmpty ? "本章暂无内容" : errorText)
                        .font(.footnote)
                        .foregroundColor(Color(hex: colors.sub))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 30)
                    if index >= 0 && index < chapters.count && !chapters[index].url.isEmpty {
                        Button("重新加载") {
                            Task { await loadContentIfNeeded() }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(pal.accent)
                    }
                }
            }
        } else {
            ReaderWebView(
                html: html,
                onTap: {
                    withAnimation(.easeInOut(duration: 0.18)) { showChrome.toggle() }
                },
                onProgress: { p in handleScroll(p) }
            )
            .ignoresSafeArea()

            if loading {
                VStack {
                    HStack(spacing: 6) {
                        ProgressView()
                        Text("加载中…")
                            .font(.caption)
                            .foregroundColor(Color(hex: colors.sub))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(hex: colors.bg).opacity(0.92))
                    .clipShape(Capsule())
                    Spacer()
                }
                .padding(.top, 54)
            }
        }
    }

    // MARK: 顶栏 / 底栏

    private var topBar: some View {
        HStack(spacing: 8) {
            Button(action: closeReader) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 1) {
                Text(book?.title ?? "")
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Text(chapterTitle)
                    .font(.system(size: 10))
                    .foregroundColor(Color(hex: colors.sub))
                    .lineLimit(1)
            }
            Spacer()
            Button(action: { showTOC = true }) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: { showSettings = true }) {
                Image(systemName: "textformat.size")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .foregroundColor(Color(hex: colors.fg))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            Color(hex: colors.bg).opacity(0.96)
                .ignoresSafeArea(edges: .top)
        )
    }

    private var bottomBar: some View {
        HStack {
            Button(action: { goChapter(index - 1) }) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                    Text("上一章")
                }
                .font(.system(size: 13, weight: .medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .disabled(index <= 0)
            .opacity(index <= 0 ? 0.35 : 1)

            Text("\(index + 1) / \(max(chapters.count, 1))")
                .font(.system(size: 12))
                .foregroundColor(Color(hex: colors.sub))

            Button(action: { goChapter(index + 1) }) {
                HStack(spacing: 4) {
                    Text("下一章")
                    Image(systemName: "chevron.right")
                }
                .font(.system(size: 13, weight: .medium))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .disabled(index >= chapters.count - 1)
            .opacity(index >= chapters.count - 1 ? 0.35 : 1)
        }
        .buttonStyle(.plain)
        .foregroundColor(Color(hex: colors.fg))
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(
            Color(hex: colors.bg).opacity(0.96)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    // MARK: 目录

    private var tocSheet: some View {
        let bg = Color(hex: colors.bg)
        return NavigationStack {
            ScrollViewReader { proxy in
                List {
                    ForEach(chapters.indices, id: \.self) { i in
                        let c = chapters[i]
                        Button(action: {
                            showTOC = false
                            goChapter(i)
                        }) {
                            HStack(spacing: 8) {
                                if i == index {
                                    Image(systemName: "bookmark.fill")
                                        .font(.system(size: 11))
                                        .foregroundColor(pal.accent)
                                }
                                Text(c.title)
                                    .font(.system(size: 14, weight: i == index ? .semibold : .regular))
                                    .foregroundColor(i == index ? pal.accent : Color(hex: colors.fg))
                                    .lineLimit(1)
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(pal.card)
                        .id(i)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(bg.ignoresSafeArea())
                .onAppear {
                    proxy.scrollTo(index, anchor: .center)
                }
            }
            .navigationTitle("目录 · \(chapters.count) 章")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { showTOC = false }
                        .foregroundColor(pal.accent)
                }
            }
        }
        .preferredColorScheme(store.state.readerTheme == "night" ? .dark : .light)
    }

    // MARK: 阅读设置

    private var readerSettingsSheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("阅读设置")
                    .font(.system(.headline, design: .serif))
                    .foregroundColor(pal.ink)
                Spacer()
                Button("完成") { showSettings = false }
                    .foregroundColor(pal.accent)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("字号").font(.system(size: 13)).foregroundColor(pal.sub)
                    Spacer()
                    Text("\(Int(store.state.fontSize))").font(.system(size: 13, weight: .medium)).foregroundColor(pal.ink)
                }
                Slider(
                    value: Binding(get: { store.state.fontSize }, set: { store.state.fontSize = $0.rounded() }),
                    in: 14...26,
                    step: 1
                )
                .tint(pal.accent)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("行距").font(.system(size: 13)).foregroundColor(pal.sub)
                    Spacer()
                    Text(String(format: "%.1f", store.state.lineHeight)).font(.system(size: 13, weight: .medium)).foregroundColor(pal.ink)
                }
                Slider(
                    value: Binding(get: { store.state.lineHeight }, set: { store.state.lineHeight = ($0 * 10).rounded() / 10 }),
                    in: 1.4...2.4,
                    step: 0.1
                )
                .tint(pal.accent)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("底色").font(.system(size: 13)).foregroundColor(pal.sub)
                HStack(spacing: 14) {
                    ForEach(readerThemeList.indices, id: \.self) { i in
                        let item = readerThemeList[i]
                        Button(action: { store.state.readerTheme = item.0 }) {
                            VStack(spacing: 5) {
                                Circle()
                                    .fill(Color(hex: item.2))
                                    .frame(width: 30, height: 30)
                                    .overlay(
                                        Circle().stroke(
                                            store.state.readerTheme == item.0 ? pal.accent : pal.line,
                                            lineWidth: store.state.readerTheme == item.0 ? 2.5 : 1
                                        )
                                    )
                                Text(item.1)
                                    .font(.system(size: 11))
                                    .foregroundColor(store.state.readerTheme == item.0 ? pal.accent : pal.sub)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(20)
        .padding(.top, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(pal.bg.ignoresSafeArea())
        .presentationDetents([.height(370)])
        .presentationDragIndicator(.visible)
    }

    // MARK: 逻辑

    @MainActor
    private func prepare() async {
        if prepared { return }
        prepared = true
        guard let b = store.book(by: bookId) else { return }
        if b.isLocal && !b.contentFile.isEmpty {
            chapters = store.loadBookChapters(b)
        } else {
            chapters = b.chapters
        }
        if chapters.isEmpty {
            errorText = "本书没有可读章节"
            return
        }
        index = min(max(0, b.chapterIndex), chapters.count - 1)
        savedProgress = b.progress
        await loadContentIfNeeded()
    }

    @MainActor
    private func loadContentIfNeeded() async {
        guard index >= 0 && index < chapters.count else { return }
        if !chapters[index].content.isEmpty { return }
        let url = chapters[index].url
        if url.isEmpty {
            errorText = "本章暂无内容"
            return
        }
        loading = true
        errorText = ""
        do {
            let text: String
            if let b = store.book(by: bookId), b.format == "kuwo" {
                text = try await KuwoService.fetchContent(chapterUrl: url)
            } else if let b = store.book(by: bookId), let src = store.state.bookSources.first(where: { $0.id == b.sourceId }) {
                text = try await BookService.fetchContent(source: src, chapterUrl: url)
            } else {
                throw NetError.message("找不到该书对应的书源")
            }
            if index < chapters.count, chapters[index].url == url {
                chapters[index].content = text
            }
            errorText = ""
        } catch {
            errorText = error.localizedDescription
        }
        loading = false
    }

    @MainActor
    private func goChapter(_ newIndex: Int) {
        guard newIndex >= 0 && newIndex < chapters.count else { return }
        index = newIndex
        savedProgress = 0
        store.saveReadingProgress(bookId: bookId, chapterIndex: newIndex, progress: 0)
        if chapters[newIndex].content.isEmpty {
            Task { await loadContentIfNeeded() }
        }
    }

    private func handleScroll(_ p: Double) {
        if abs(p - savedProgress) > 0.01 {
            savedProgress = p
            store.saveReadingProgress(bookId: bookId, chapterIndex: index, progress: p)
        }
    }

    private func closeReader() {
        store.saveReadingProgress(bookId: bookId, chapterIndex: index, progress: savedProgress)
        store.save()
        dismiss()
    }
}