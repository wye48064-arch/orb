import SwiftUI
import UniformTypeIdentifiers

struct BookSourceView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var urlText = ""
    @State private var importing = false
    @State private var importingName = ""
    @State private var showPasteSheet = false
    @State private var pasteText = ""
    @State private var showFileImporter = false

    private var fileTypes: [UTType] {
        [.json, .plainText, .text, .data]
    }

    var body: some View {
        NavigationStack {
            ZStack {
                OrbisBackdrop(pal: pal).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        quickImport
                        importByURL
                        importActions
                        sourceList
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 30)
                }
            }
            .navigationTitle("书源管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundColor(pal.accent)
                }
            }
            .sheet(isPresented: $showPasteSheet) {
                pasteSheet
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
            .sheet(isPresented: $showFileImporter) {
                DocumentPicker(
                    contentTypes: fileTypes,
                    allowsMultipleSelection: false,
                    onPick: { urls in
                        showFileImporter = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            if let url = urls.first { handlePickedFile(url) }
                        }
                    },
                    onCancel: { showFileImporter = false }
                )
            }
        }
    }

    // MARK: 一键导入

    private var quickImport: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "一键导入书源合集", trailing: "来自 GitHub 开源项目")
            VStack(spacing: 8) {
                QuickSourceRow(
                    title: "XIU2 / Yuedu · 精选书源",
                    detail: "22 个书源 · 起点/番茄/69书吧/速读谷 等",
                    tint: Color(hex: "9a7b4f")
                ) {
                    Task {
                        await doImport(named: "XIU2 书源", url: "https://raw.githubusercontent.com/XIU2/Yuedu/master/shuyuan")
                    }
                }
                QuickSourceRow(
                    title: "liufuyou / read · YCK 书源",
                    detail: "267 个书源",
                    tint: Color(hex: "4f8f88")
                ) {
                    Task {
                        await doImport(named: "YCK 书源", url: "https://raw.githubusercontent.com/liufuyou/read/main/sources/yck-novel.json")
                    }
                }
                QuickSourceRow(
                    title: "liufuyou / read · Yiove 书源",
                    detail: "714 个书源（量大，含 JS 规则书源）",
                    tint: Color(hex: "7a5c9e")
                ) {
                    Task {
                        await doImport(named: "Yiove 书源", url: "https://raw.githubusercontent.com/liufuyou/read/main/sources/yiove-novel.json")
                    }
                }
            }
            if importing {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在下载并解析「\(importingName)」…")
                        .font(.caption)
                        .foregroundColor(pal.sub)
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: 链接导入

    private var importByURL: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "从链接导入", trailing: "Legado 书源 JSON")
            HStack(spacing: 8) {
                TextField("粘贴书源 JSON 链接", text: $urlText)
                    .font(.system(size: 13))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(pal.card)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(pal.line, lineWidth: 0.6)
                    )
                Button(action: {
                    let u = urlText
                    urlText = ""
                    Task { await doImport(named: "自定义链接", url: u) }
                }) {
                    Text("导入")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 40)
                        .background(pal.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(importing)
                .opacity(importing ? 0.6 : 1)
            }
            Text("支持 GitHub 链接（会自动转 raw 地址）与任意直链 JSON。")
                .font(.system(size: 10))
                .foregroundColor(pal.sub)
        }
    }

    // MARK: 导入方式

    private var importActions: some View {
        HStack(spacing: 10) {
            Button(action: { showPasteSheet = true }) {
                HStack(spacing: 6) {
                    Image(systemName: "doc.on.clipboard")
                    Text("粘贴 JSON 文本")
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(pal.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .cardStyle(corner: 10)
            }
            .buttonStyle(.plain)

            Button(action: { showFileImporter = true }) {
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                    Text("从文件导入")
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(pal.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .cardStyle(corner: 10)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: 已装书源

    private var sourceList: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                title: "已装书源",
                trailing: "\(store.state.bookSources.count) 个 · 启用 \(store.state.bookSources.filter { $0.enabled }.count)"
            )
            if store.state.bookSources.isEmpty {
                EmptyHint(icon: "text.book.closed", title: "还没有书源", detail: "从上方一键导入书源合集，或粘贴自己的书源 JSON")
                    .cardStyle()
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(store.state.bookSources) { s in
                        BookSourceRow(source: s, onDelete: { remove(s) })
                        if s.id != store.state.bookSources.last?.id {
                            Divider().background(pal.line)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .cardStyle(corner: 16)
            }
        }
    }

    // MARK: 粘贴面板

    private var pasteSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("粘贴 Legado（阅读）书源 JSON：单个对象、数组或 { bookSources: [...] } 均可。")
                    .font(.system(size: 12))
                    .foregroundColor(pal.sub)
                TextEditor(text: $pasteText)
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(pal.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(pal.line, lineWidth: 0.6)
                    )
                    .frame(minHeight: 220)
                Button(action: {
                    let n = store.importBookSourcesData(Data(pasteText.utf8))
                    if n > 0 {
                        store.showToast("已新增 \(n) 个书源")
                        pasteText = ""
                        showPasteSheet = false
                    } else {
                        store.showToast("未解析到新书源（可能已存在或格式不符）")
                    }
                }) {
                    Text("导入")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(pal.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
            .padding(16)
            .background(OrbisBackdrop(pal: pal).ignoresSafeArea())
            .navigationTitle("粘贴书源 JSON")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { showPasteSheet = false }
                        .foregroundColor(pal.accent)
                }
            }
        }
    }

    // MARK: 逻辑

    @MainActor
    private func doImport(named: String, url: String) async {
        if importing { return }
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if u.isEmpty { return }
        importing = true
        importingName = named
        let n = await store.importBookSourcesFromURL(u)
        importing = false
        importingName = ""
        if n < 0 {
            store.showToast("\(named)：下载失败，请检查网络或链接")
        } else if n == 0 {
            store.showToast("\(named)：未解析到新书源（可能已存在或格式不符）")
        } else {
            store.showToast("\(named)：已新增 \(n) 个书源")
        }
    }

    private func handlePickedFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let n = store.importBookSourcesData(data)
            if n > 0 {
                store.showToast("已新增 \(n) 个书源（共 \(store.state.bookSources.count) 个）")
            } else {
                store.showToast("未解析到新书源（可能已全部存在或格式不符）")
            }
        } catch {
            store.showToast("读取文件失败：\(error.localizedDescription)")
        }
    }

    private func remove(_ s: BookSource) {
        store.removeBookSource(s.id)
        store.showToast("已删除书源：\(s.name)")
    }
}

// MARK: - 书源行

struct BookSourceRow: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    let source: BookSource
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(source.name.isEmpty ? "未命名书源" : source.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(pal.ink)
                        .lineLimit(1)
                    compatChip
                    if source.kind != "legado" || source.group.hasPrefix("内置") {
                        TagChip(text: "内置", tint: pal.accent)
                    }
                }
                Text(source.group.isEmpty ? source.url : "\(source.group) · \(source.url)")
                    .font(.system(size: 10))
                    .foregroundColor(pal.sub)
                    .lineLimit(1)
                if !source.comment.isEmpty {
                    Text(source.comment)
                        .font(.system(size: 11))
                        .foregroundColor(pal.sub)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            Toggle("", isOn: Binding(get: { source.enabled }, set: { v in
                store.setBookSourceEnabled(source.id, v)
            }))
            .labelsHidden()
            .tint(pal.accent)
        }
        .padding(.vertical, 6)
        .contextMenu {
            Button(role: .destructive, action: onDelete) {
                Label("删除书源", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private var compatChip: some View {
        if source.kind == "legado" {
            switch source.compatibility {
            case "full":
                TagChip(text: "完整规则", tint: Color.green)
            case "partial":
                TagChip(text: "部分规则", tint: Color.orange)
            default:
                TagChip(text: "仅导入", tint: Color.gray)
            }
        }
    }
}

struct QuickSourceRow: View {
    @Environment(\.orbis) private var pal
    let title: String
    let detail: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(tint.opacity(0.16))
                        .frame(width: 38, height: 38)
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 16))
                        .foregroundColor(tint)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(pal.ink)
                        .lineLimit(1)
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundColor(pal.sub)
                        .lineLimit(1)
                }
                Spacer()
                Text("导入")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(tint)
            }
            .padding(12)
            .cardStyle(corner: 14)
        }
        .buttonStyle(.plain)
    }
}