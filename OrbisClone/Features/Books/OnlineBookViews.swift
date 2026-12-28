import SwiftUI

struct OnlineSearchView: View {
    let initialQuery: String

    init(initialQuery: String = "") {
        self.initialQuery = initialQuery
    }

    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var results: [OnlineBook] = []
    @State private var searching = false
    @State private var searched = false
    @State private var scopeId = ""
    @State private var addingKey: String?
    @State private var addedKeys: Set<String> = []

    private var enabledSources: [BookSource] {
        store.state.bookSources.filter { $0.enabled }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                OrbisBackdrop(pal: pal).ignoresSafeArea()
                VStack(spacing: 0) {
                    searchHeader
                    scopeBar
                    content
                }
            }
            .navigationTitle("在线找书")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundColor(pal.accent)
                }
            }
            .task {
                if !initialQuery.isEmpty && !searched && !searching {
                    query = initialQuery
                    runSearch()
                }
            }
        }
    }

    // MARK: 搜索框

    private var searchHeader: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(pal.sub)
                TextField("书名 / 作者", text: $query)
                    .font(.system(size: 14))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { runSearch() }
                if !query.isEmpty {
                    Button(action: { query = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(pal.sub.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(pal.card)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(pal.line, lineWidth: 0.6)
            )

            Button(action: { runSearch() }) {
                Text("搜索")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 40)
                    .background(pal.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(searching || query.trimmingCharacters(in: .whitespaces).isEmpty)
            .opacity(searching || query.trimmingCharacters(in: .whitespaces).isEmpty ? 0.6 : 1)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    // MARK: 范围选择

    private var scopeBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                scopeChip(title: "全部书源", id: "")
                ForEach(enabledSources) { s in
                    scopeChip(title: s.name, id: s.id)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    private func scopeChip(title: String, id: String) -> some View {
        let selected = scopeId == id
        return Button(action: { scopeId = id }) {
            Text(title)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundColor(selected ? .white : pal.sub)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(selected ? pal.accent : pal.card)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(pal.line, lineWidth: selected ? 0 : 0.6))
        }
        .buttonStyle(.plain)
    }

    // MARK: 内容区

    @ViewBuilder
    private var content: some View {
        if searching {
            LoadingRow(text: "正在并行搜索 \(searchTargets.count) 个书源…")
            Spacer()
        } else if !searched {
            ScrollView {
                EmptyHint(
                    icon: "magnifyingglass",
                    title: enabledSources.isEmpty ? "没有启用的书源" : "输入书名或作者开始搜索",
                    detail: enabledSources.isEmpty ? "请先到「书源管理」启用或导入书源" : "会在已启用的书源中并行检索；内置「酷我小说」可直接阅读，古登堡公版书会下载到本地书架"
                )
                .padding(.top, 40)
            }
        } else if results.isEmpty {
            ScrollView {
                EmptyHint(icon: "questionmark.circle", title: "没有找到相关书籍", detail: "换个关键词，或检查对应书源是否可用（部分 Legado 书源依赖 JS 规则，可能无法解析）")
                    .padding(.top, 40)
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(results.indices, id: \.self) { i in
                        resultRow(results[i])
                        if i < results.count - 1 {
                            Divider().background(pal.line)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .background(pal.card)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(pal.line, lineWidth: 0.6)
                )
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
        }
    }

    private func resultRow(_ o: OnlineBook) -> some View {
        let key = o.sourceId + "|" + o.bookUrl
        return HStack(alignment: .top, spacing: 10) {
            Poster(url: o.cover, corner: 6)
                .frame(width: 42, height: 58)

            VStack(alignment: .leading, spacing: 3) {
                Text(o.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(pal.ink)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    if !o.author.isEmpty {
                        Text(o.author)
                            .font(.system(size: 11))
                            .foregroundColor(pal.sub)
                            .lineLimit(1)
                    }
                    TagChip(text: o.sourceName, tint: pal.accent)
                }
                if !o.kind.isEmpty || !o.lastChapter.isEmpty {
                    Text([o.kind, o.lastChapter.isEmpty ? "" : "最新：\(o.lastChapter)"].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 10))
                        .foregroundColor(pal.sub)
                        .lineLimit(1)
                }
                if !o.intro.isEmpty {
                    Text(o.intro)
                        .font(.system(size: 11))
                        .foregroundColor(pal.sub.opacity(0.9))
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 4)

            if addingKey == key {
                ProgressView()
                    .padding(.top, 12)
            } else if isOnShelf(o) {
                Text("已在书架")
                    .font(.system(size: 11))
                    .foregroundColor(pal.sub)
                    .padding(.top, 12)
            } else {
                Button(action: { Task { await add(o) } }) {
                    Text("加入")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(pal.accent)
                        .clipShape(Capsule())
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 8)
    }

    private var searchTargets: [BookSource] {
        store.state.bookSources.filter { $0.enabled && (scopeId.isEmpty || $0.id == scopeId) }
    }

    private func isOnShelf(_ o: OnlineBook) -> Bool {
        if addedKeys.contains(o.sourceId + "|" + o.bookUrl) { return true }
        return store.state.books.contains(where: { $0.sourceId == o.sourceId && $0.sourceBookUrl == o.bookUrl })
    }

    // MARK: 逻辑

    @MainActor
    private func runSearch() {
        let k = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.isEmpty || searching { return }
        searching = true
        searched = false
        results = []
        let targets = searchTargets
        Task {
            let r = await BookService.searchAll(sources: targets, key: k)
            results = r
            searching = false
            searched = true
        }
    }

    @MainActor
    private func add(_ o: OnlineBook) async {
        let key = o.sourceId + "|" + o.bookUrl
        if addingKey == key || isOnShelf(o) { return }
        guard let src = store.state.bookSources.first(where: { $0.id == o.sourceId }) else {
            store.showToast("书源不存在")
            return
        }
        addingKey = key
        let res = await BookService.prepareForShelf(source: src, online: o)
        addingKey = nil
        if let id = store.addPreparedBook(res) {
            addedKeys.insert(key)
            store.showToast("已加入书架：\(o.title)")
            if let b = store.book(by: id), !b.coverURL.isEmpty {
                store.downloadCover(for: id, urlString: b.coverURL)
            }
        }
    }
}