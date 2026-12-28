import SwiftUI

struct VideoSourceView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var urlText = ""
    @State private var importing = false
    @State private var importingName = ""
    @State private var showPasteSheet = false
    @State private var pasteText = ""
    @State private var manualName = ""
    @State private var manualAPI = ""

    var body: some View {
        NavigationStack {
            ZStack {
                OrbisBackdrop(pal: pal).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        intro
                        quickImport
                        importByURL
                        importActions
                        manualAdd
                        sourceList
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 30)
                }
            }
            .navigationTitle("影视源管理")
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
        }
    }

    // MARK: 说明

    private var intro: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "关于影视源", trailing: "苹果 CMS VOD 协议")
            Text("预置了 6 个已实测可直连的片源（豆瓣 / 360 / 非凡 / 红牛 / 豪华 / 金鹰）。也支持导入 GitHub 上的开源片源清单：LibreTV SourceList（{sources:[{name,url}]}）、TVBox 配置（sites / api_site）、maccms-source-checker 检测结果（results）以及裸 JSON 数组。解析时自动优先 m3u8 线路。")
                .font(.system(size: 11))
                .foregroundColor(pal.sub)
                .lineSpacing(3)
                .padding(12)
                .cardStyle(corner: 14)
        }
    }

    // MARK: 一键导入

    private var quickImport: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "一键导入片源列表", trailing: "来自 GitHub 开源项目")
            VStack(spacing: 8) {
                QuickSourceRow(
                    title: "LibreTV · 片源库（PacoZhou1）",
                    detail: "开源自建影视聚合站 LibreTV 同款源列表",
                    tint: Color(hex: "7a5c9e")
                ) {
                    Task {
                        await doImport(
                            named: "LibreTV 片源",
                            url: "https://raw.githubusercontent.com/PacoZhou1/libretv-sources/main/libretv-sources.json"
                        )
                    }
                }
                QuickSourceRow(
                    title: "maccms-source-checker · 检测结果",
                    detail: "WDXwang 自动检测后的可用片源清单",
                    tint: Color(hex: "4f8f88")
                ) {
                    Task {
                        await doImport(
                            named: "maccms 检测片源",
                            url: "https://raw.githubusercontent.com/WDXwang/maccms-source-checker/main/output/checked_sources.json"
                        )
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
            SectionHeader(title: "从链接导入", trailing: "JSON")
            HStack(spacing: 8) {
                TextField("粘贴片源清单 JSON 链接", text: $urlText)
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
        }
    }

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

            Button(action: {
                store.restoreDefaultVideoSources()
                store.showToast("已恢复预置片源")
            }) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.counterclockwise")
                    Text("恢复预置片源")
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

    // MARK: 手动添加

    private var manualAdd: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "手动添加片源", trailing: "苹果 CMS VOD 接口地址")
            HStack(spacing: 8) {
                TextField("名称（如：我的片源）", text: $manualName)
                    .font(.system(size: 12))
                    .padding(.horizontal, 10)
                    .frame(width: 104, height: 38)
                    .background(pal.card)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(pal.line, lineWidth: 0.6)
                    )
                TextField("https://example.com/api.php/provide/vod", text: $manualAPI)
                    .font(.system(size: 12))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(.horizontal, 10)
                    .frame(height: 38)
                    .background(pal.card)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(pal.line, lineWidth: 0.6)
                    )
                Button(action: {
                    let api = manualAPI.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard api.lowercased().hasPrefix("http") else {
                        store.showToast("请填写以 http 开头的接口地址")
                        return
                    }
                    store.addVideoSource(name: manualName, api: api)
                    manualName = ""
                    manualAPI = ""
                    store.showToast("已添加片源")
                }) {
                    Text("添加")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 38)
                        .background(pal.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: 已装片源

    private var sourceList: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                title: "已装片源",
                trailing: "\(store.state.videoSources.count) 个 · 启用 \(store.state.videoSources.filter { $0.enabled }.count)"
            )
            if store.state.videoSources.isEmpty {
                EmptyHint(icon: "film", title: "还没有影视源", detail: "从上方一键导入，或点「恢复预置片源」")
                    .cardStyle()
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(store.state.videoSources) { s in
                        VideoSourceRow(source: s, onDelete: {
                            store.removeVideoSource(s.id)
                            store.showToast("已删除片源：\(s.name)")
                        })
                        if s.id != store.state.videoSources.last?.id {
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
            ZStack {
                OrbisBackdrop(pal: pal).ignoresSafeArea()
                VStack(alignment: .leading, spacing: 10) {
                    Text("粘贴 LibreTV / TVBox / checked_sources 或裸数组 JSON，也支持单个 {\"name\":\"...\",\"api\":\"...\"}。")
                        .font(.system(size: 11))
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
                        .frame(minHeight: 200)
                    Button(action: {
                        let n = store.importVideoSourcesData(Data(pasteText.utf8))
                        if n > 0 {
                            store.showToast("已新增 \(n) 个片源")
                            pasteText = ""
                            showPasteSheet = false
                        } else {
                            store.showToast("未解析到新片源（可能已存在或格式不符）")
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
            }
            .navigationTitle("粘贴影视源 JSON")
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
        let n = await store.importVideoSourcesFromURL(u)
        importing = false
        importingName = ""
        if n < 0 {
            store.showToast("\(named)：下载失败，请检查网络或链接")
        } else if n == 0 {
            store.showToast("\(named)：未解析到新片源（可能已存在或格式不符）")
        } else {
            store.showToast("\(named)：已新增 \(n) 个片源")
        }
    }
}

struct VideoSourceRow: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    let source: VideoSource
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(source.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(pal.ink)
                        .lineLimit(1)
                    if !source.group.isEmpty {
                        TagChip(text: source.group, tint: pal.accent)
                    }
                }
                Text(source.api)
                    .font(.system(size: 10))
                    .foregroundColor(pal.sub)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: Binding(get: { source.enabled }, set: { v in
                store.setVideoSourceEnabled(source.id, v)
            }))
            .labelsHidden()
            .tint(pal.accent)
        }
        .padding(.vertical, 6)
        .contextMenu {
            Button(role: .destructive, action: onDelete) {
                Label("删除片源", systemImage: "trash")
            }
        }
    }
}