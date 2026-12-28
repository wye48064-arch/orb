import SwiftUI
import UniformTypeIdentifiers

struct BookShelfView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal

    @State private var showImporter = false
    @State private var showOnlineSearch = false
    @State private var showSources = false
    @State private var readerRef: BookRef?
    @State private var pendingDelete: Book?
    @State private var shelfFilter = 0   // 0 全部藏书 / 1 本地图书 / 2 在线藏书

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    private var bookTypes: [UTType] {
        var types: [UTType] = [.plainText, .text]
        if let epub = UTType(filenameExtension: "epub") { types.append(epub) }
        // 带上 .data 兜底，避免部分文件提供方把 txt 标成通用类型导致文件不可选
        types.append(.data)
        return types
    }

    private var localCount: Int {
        store.state.books.filter { $0.isLocal }.count
    }

    private var onlineCount: Int {
        store.state.books.filter { !$0.isLocal }.count
    }

    private var shelfFilterTitle: String {
        ["全部藏书", "本地图书", "在线藏书"][min(max(shelfFilter, 0), 2)]
    }

    private var shelfFilterIcon: String {
        ["books.vertical.fill", "doc.text.fill", "globe"][min(max(shelfFilter, 0), 2)]
    }

    private var filteredBooks: [Book] {
        switch shelfFilter {
        case 1: return store.state.books.filter { $0.isLocal }
        case 2: return store.state.books.filter { !$0.isLocal }
        default: return store.state.books
        }
    }

    var body: some View {
        ZStack {
            OrbisBackdrop(pal: pal).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if store.state.books.isEmpty {
                        emptyState
                    } else if filteredBooks.isEmpty {
                        filterEmptyState
                    } else {
                        grid
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
        }
        .sheet(isPresented: $showImporter) {
            DocumentPicker(
                contentTypes: bookTypes,
                allowsMultipleSelection: false,
                onPick: { urls in
                    showImporter = false
                    // 等选择器完全收起后再解析，避免转场卡顿
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        handlePicked(urls)
                    }
                },
                onCancel: { showImporter = false }
            )
        }
        .sheet(isPresented: $showOnlineSearch) {
            OnlineSearchView()
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
        .sheet(isPresented: $showSources) {
            BookSourceView()
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
        .fullScreenCover(item: $readerRef) { ref in
            BookReaderView(bookId: ref.id)
                .environmentObject(store)
                .environment(\.orbis, pal)
        }
        .alert("移除书籍", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
            Button("取消", role: .cancel) { pendingDelete = nil }
            Button("移除", role: .destructive) {
                if let b = pendingDelete {
                    store.removeBooks(ids: [b.id])
                    store.showToast("已移除《\(b.title)》")
                }
                pendingDelete = nil
            }
        } message: {
            Text("确定把《\(pendingDelete?.title ?? "")》从书架移除吗？本地导入的书文件也会一并删除。")
        }
        .task {
            // 后台补抓在线封面
            for b in store.state.books where b.coverFile.isEmpty && !b.coverURL.isEmpty {
                store.downloadCover(for: b.id, urlString: b.coverURL)
            }
        }
    }

    // MARK: 头部

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                // 左上角数据源 / 范围切换胶囊（参考 WeBox 首页的左上角来源胶囊）
                Menu {
                    Button { withAnimation { shelfFilter = 0 } } label: { Label("全部藏书", systemImage: "books.vertical") }
                    Button { withAnimation { shelfFilter = 1 } } label: { Label("本地图书", systemImage: "doc.text") }
                    Button { withAnimation { shelfFilter = 2 } } label: { Label("在线藏书", systemImage: "globe") }
                    Divider()
                    Button { showOnlineSearch = true } label: { Label("在线找书（多书源）", systemImage: "magnifyingglass") }
                    Button { showSources = true } label: { Label("书源管理（\(store.state.bookSources.count) 个）", systemImage: "text.book.closed") }
                    Button { showImporter = true } label: { Label("导入本地书籍", systemImage: "doc.badge.plus") }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: shelfFilterIcon)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(pal.accent)
                        Text(shelfFilterTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(pal.ink)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(pal.sub)
                    }
                    .padding(.horizontal, 13)
                    .frame(height: 38)
                    .contentShape(Capsule(style: .continuous))
                    .liquidGlassCapsule(fillOpacity: 0.5, depth: 0.6, interactive: true)
                }
                Spacer(minLength: 4)
                HStack(spacing: 8) {
                    HeaderIconButton(symbol: "plus", tint: pal.accent) { showImporter = true }
                    HeaderIconButton(symbol: "globe", tint: pal.accent) { showOnlineSearch = true }
                    HeaderIconButton(symbol: "text.book.closed", tint: pal.accent) { showSources = true }
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("书库")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundColor(pal.ink)
                Text("\(store.state.books.count) 本藏书 · 本地 \(localCount) · 在线 \(onlineCount)")
                    .font(.system(size: 12))
                    .foregroundColor(pal.sub)
            }
        }
    }

    private var filterEmptyState: some View {
        VStack(spacing: 12) {
            EmptyHint(
                icon: shelfFilterIcon,
                title: shelfFilter == 1 ? "还没有本地图书" : "还没有在线藏书",
                detail: shelfFilter == 1 ? "从系统「文件」导入 TXT / EPUB，就能在这里离线阅读" : "用左上角的书源去在线找书，加入书架后会出现在这里"
            )
            HStack(spacing: 10) {
                Button { withAnimation { shelfFilter = 0 } } label: {
                    Text("查看全部藏书")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 18)
                        .frame(height: 42)
                        .background(pal.accent)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                Button {
                    if shelfFilter == 1 { showImporter = true } else { showOnlineSearch = true }
                } label: {
                    Text(shelfFilter == 1 ? "导入本地书" : "在线找书")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(pal.accent)
                        .padding(.horizontal, 18)
                        .frame(height: 42)
                        .liquidGlassCapsule(fillOpacity: 0.5, depth: 0.6, interactive: true)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 32)
    }

    // MARK: 空状态

    private var emptyState: some View {
        VStack(spacing: 12) {
            EmptyHint(icon: "books.vertical", title: "书架还空着", detail: "导入本地 TXT / EPUB，或通过书源在线找书并直接加入书架")
            HStack(spacing: 10) {
                ActionTile(symbol: "doc.badge.plus", title: "导入本地书", detail: "TXT · EPUB", tint: pal.accent) { showImporter = true }
                ActionTile(symbol: "globe", title: "在线找书", detail: "多书源聚合搜索", tint: Color(hex: "4f8f88")) { showOnlineSearch = true }
                ActionTile(symbol: "text.book.closed", title: "管理书源", detail: "导入 Legado 书源", tint: Color(hex: "7a5c9e")) { showSources = true }
            }
        }
        .padding(.top, 30)
    }

    // MARK: 书架网格

    private var grid: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
            ForEach(filteredBooks) { b in
                Button(action: { readerRef = BookRef(id: b.id) }) {
                    VStack(alignment: .leading, spacing: 6) {
                        ZStack(alignment: .bottomLeading) {
                            CoverView(book: b, corner: 8)
                                .aspectRatio(0.72, contentMode: .fit)
                                .shadow(color: Color.black.opacity(0.14), radius: 5, y: 3)
                            if b.isLocal {
                                Text(b.format.uppercased())
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Color.black.opacity(0.55))
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                    .padding(4)
                            }
                        }
                        Text(b.title)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(pal.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(b.author.isEmpty ? (b.sourceName.isEmpty ? "未知作者" : b.sourceName) : b.author)
                            .font(.system(size: 10))
                            .foregroundColor(pal.sub)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(action: { readerRef = BookRef(id: b.id) }) {
                        Label("开始阅读", systemImage: "book")
                    }
                    Button(role: .destructive, action: { pendingDelete = b }) {
                        Label("从书架移除", systemImage: "trash")
                    }
                }
            }
        }
        .padding(.top, 4)
    }

    // MARK: 导入处理

    private func handlePicked(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        var okTitles: [String] = []
        var lastErr = ""
        for url in urls {
            let r = store.importLocalFile(url: url)
            switch r {
            case .local(let book, _, _):
                okTitles.append(book.title)
            case .failure(let msg):
                lastErr = msg
            default:
                break
            }
        }
        if okTitles.count == 1 {
            store.showToast("已导入《\(okTitles[0])》")
        } else if okTitles.count > 1 {
            store.showToast("已导入 \(okTitles.count) 本书")
        } else if !lastErr.isEmpty {
            store.showToast("导入失败：\(lastErr)")
        }
    }
}

// MARK: - 小部件

struct HeaderIconButton: View {
    @Environment(\.orbis) private var pal
    let symbol: String
    var tint: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(tint ?? pal.ink)
                .frame(width: 40, height: 40)
                .contentShape(Circle())
                .liquidGlassCircle(
                    fillOpacity: 0.60,
                    depth: 0.6,
                    interactive: true
                )
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ActionTile: View {
    @Environment(\.orbis) private var pal
    let symbol: String
    let title: String
    let detail: String
    var tint: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 18))
                    .foregroundColor(tint ?? pal.accent)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(pal.ink)
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundColor(pal.sub)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .cardStyle(corner: 14)
        }
        .buttonStyle(.plain)
    }
}