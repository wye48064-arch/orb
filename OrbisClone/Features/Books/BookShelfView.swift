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

    private var pageBackground: Color {
        pal.isDark ? Color.black : Color(.systemGroupedBackground)
    }

    private var bookTypes: [UTType] {
        var types: [UTType] = [.plainText, .text]
        if let epub = UTType(filenameExtension: "epub") { types.append(epub) }
        types.append(.data)
        return types
    }

    private var shelfFilterTitle: String {
        ["全部藏书", "本地图书", "在线藏书"][min(max(shelfFilter, 0), 2)]
    }

    private var filteredBooks: [Book] {
        switch shelfFilter {
        case 1: return store.state.books.filter { $0.isLocal }
        case 2: return store.state.books.filter { !$0.isLocal }
        default: return store.state.books
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                pageBackground.ignoresSafeArea()

                if store.state.books.isEmpty {
                    emptyState
                } else if filteredBooks.isEmpty {
                    filterEmptyState
                } else {
                    shelfGrid
                }
            }
            .navigationTitle("书库")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    filterMenu
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    addMenu
                }
            }
            .sheet(isPresented: $showImporter) {
                DocumentPicker(
                    contentTypes: bookTypes,
                    allowsMultipleSelection: false,
                    onPick: { urls in
                        showImporter = false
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
                for b in store.state.books where b.coverFile.isEmpty && !b.coverURL.isEmpty {
                    store.downloadCover(for: b.id, urlString: b.coverURL)
                }
            }
        }
    }

    // MARK: 顶部工具栏

    private var filterMenu: some View {
        Menu {
            Picker("筛选", selection: $shelfFilter) {
                Text("全部藏书").tag(0)
                Text("本地图书").tag(1)
                Text("在线藏书").tag(2)
            }
        } label: {
            HStack(spacing: 4) {
                Text(shelfFilterTitle)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.primary)
        }
    }

    private var addMenu: some View {
        Menu {
            Button { showImporter = true } label: {
                Label("导入本地书籍", systemImage: "doc.badge.plus")
            }
            Button { showOnlineSearch = true } label: {
                Label("在线找书", systemImage: "magnifyingglass")
            }
            Button { showSources = true } label: {
                Label("管理书源", systemImage: "text.book.closed")
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.primary)
        }
        .accessibilityLabel("添加")
    }

    // MARK: 书架网格

    private var shelfGrid: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 22) {
                ForEach(filteredBooks) { b in
                    Button(action: { readerRef = BookRef(id: b.id) }) {
                        VStack(alignment: .leading, spacing: 6) {
                            CoverView(book: b, corner: 6)
                                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                                .shadow(color: Color.black.opacity(pal.isDark ? 0.55 : 0.18), radius: 4, x: 0, y: 2)
                            Text(b.title)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(b.author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未知作者" : b.author)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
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
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 28)
        }
    }

    // MARK: 空状态（居中，无卡片）

    private var emptyState: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 14) {
                    Image(systemName: "books.vertical")
                        .font(.system(size: 40, weight: .regular))
                        .foregroundStyle(.secondary)
                    Text("书架还空着")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Button("导入书籍") { showImporter = true }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .tint(pal.accent)
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: max(geo.size.height - 1, 0), alignment: .center)
            }
        }
    }

    private var filterEmptyState: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 12) {
                    Image(systemName: shelfFilter == 1 ? "doc.text" : "globe")
                        .font(.system(size: 36, weight: .regular))
                        .foregroundStyle(.secondary)
                    Text(shelfFilter == 1 ? "没有本地图书" : "没有在线藏书")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: max(geo.size.height - 1, 0), alignment: .center)
            }
        }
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