import SwiftUI

struct AudioSourceView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var urlText = ""
    @State private var importing = false
    @State private var showPasteSheet = false
    @State private var pasteText = ""

    var body: some View {
        NavigationStack {
            ZStack {
                OrbisBackdrop(pal: pal).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        intro
                        importByURL
                        importActions
                        sourceList
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 30)
                }
            }
            .navigationTitle("音源管理")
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

    private var intro: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "关于音源", trailing: "预置 3 个 · 支持自定义声明式导入")
            Text("预置音源：网易云音乐直连（搜索 / 歌词 / 外链播放）、Apple iTunes 试听（30 秒片段）、GD 聚合音乐 API。也可以粘贴 JSON 接入自己的接口——只需要提供「搜索地址」「播放地址模板」和 JSON 字段路径，Orbis 会按路径解析歌曲列表。")
                .font(.system(size: 11))
                .foregroundColor(pal.sub)
                .lineSpacing(3)
                .padding(12)
                .cardStyle(corner: 14)
        }
    }

    private var importByURL: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "从链接导入音源", trailing: "JSON")
            HStack(spacing: 8) {
                TextField("粘贴音源 JSON 链接", text: $urlText)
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
                    Task { await doImport(url: u) }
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
            if importing {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在下载并解析音源…")
                        .font(.caption)
                        .foregroundColor(pal.sub)
                }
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
                store.restoreDefaultAudioSources()
                store.showToast("已恢复预置音源")
            }) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.counterclockwise")
                    Text("恢复预置音源")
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

    private var sourceList: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                title: "已装音源",
                trailing: "\(store.state.audioSources.count) 个 · 启用 \(store.state.audioSources.filter { $0.enabled }.count)"
            )
            if store.state.audioSources.isEmpty {
                EmptyHint(icon: "waveform", title: "还没有音源", detail: "点「恢复预置音源」或导入自己的音源 JSON")
                    .cardStyle()
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(store.state.audioSources) { s in
                        AudioSourceRow(source: s, onDelete: {
                            store.removeAudioSource(s.id)
                            store.showToast("已删除音源：\(s.name)")
                        })
                        if s.id != store.state.audioSources.last?.id {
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

    private var pasteSheet: some View {
        NavigationStack {
            ZStack {
                OrbisBackdrop(pal: pal).ignoresSafeArea()
                VStack(alignment: .leading, spacing: 10) {
                    Text("自定义音源 JSON（单个对象或数组）。字段说明：searchUrl 支持 {{key}} / {{page}}；listPath 为歌曲数组的 JSONPath；playUrl / lyricUrl 支持 {{id}} / {{trackId}} / {{name}} 模板。")
                        .font(.system(size: 11))
                        .foregroundColor(pal.sub)
                        .lineSpacing(2)
                    Text(sampleJSON)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(pal.sub)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(pal.card)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(pal.line, lineWidth: 0.6)
                        )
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
                        .frame(minHeight: 150)
                    Button(action: {
                        let n = store.importAudioSourcesData(Data(pasteText.utf8))
                        if n > 0 {
                            store.showToast("已导入 \(n) 个音源")
                            pasteText = ""
                            showPasteSheet = false
                        } else {
                            store.showToast("未解析到可用音源，请检查 JSON 字段")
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
            .navigationTitle("粘贴音源 JSON")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { showPasteSheet = false }
                        .foregroundColor(pal.accent)
                }
            }
        }
    }

    private var sampleJSON: String {
        """
        {
          "name": "我的音源",
          "searchUrl": "https://api.example.com/search?q={{key}}&page={{page}}",
          "listPath": "$.data.list",
          "idPath": "$.id",
          "namePath": "$.title",
          "artistPath": "$.artist",
          "albumPath": "$.album",
          "coverPath": "$.cover",
          "playUrl": "https://api.example.com/play?id={{id}}",
          "lyricUrl": "https://api.example.com/lyric?id={{id}}"
        }
        """
    }

    @MainActor
    private func doImport(url: String) async {
        if importing { return }
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if u.isEmpty { return }
        importing = true
        let n = await store.importAudioSourcesFromURL(u)
        importing = false
        if n < 0 {
            store.showToast("下载失败，请检查网络或链接")
        } else if n == 0 {
            store.showToast("未解析到可用音源，请检查 JSON 字段")
        } else {
            store.showToast("已导入 \(n) 个音源")
        }
    }
}

struct AudioSourceRow: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    let source: AudioSource
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(source.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(pal.ink)
                        .lineLimit(1)
                    TagChip(text: kindLabel, tint: pal.accent)
                    if source.id.hasPrefix("audio-") {
                        TagChip(text: "预置", tint: Color.gray)
                    }
                }
                Text(detailText)
                    .font(.system(size: 11))
                    .foregroundColor(pal.sub)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: Binding(get: { source.enabled }, set: { v in
                store.setAudioSourceEnabled(source.id, v)
            }))
            .labelsHidden()
            .tint(pal.accent)
        }
        .padding(.vertical, 6)
        .contextMenu {
            Button(role: .destructive, action: onDelete) {
                Label("删除音源", systemImage: "trash")
            }
        }
    }

    private var kindLabel: String {
        switch source.kind {
        case "netease": return "网易云直连"
        case "itunes": return "iTunes 试听"
        case "gd": return "GD 聚合"
        case "custom": return "自定义"
        default: return "未知"
        }
    }

    private var detailText: String {
        switch source.kind {
        case "netease":
            return "直连 music.163.com Web API：搜索 / 歌词 / 外链播放，VIP 歌曲可能无法播放"
        case "itunes":
            return "iTunes Search API：30 秒试听片段"
        case "gd":
            let api = source.api.isEmpty ? "https://music-api.gdstudio.xyz/api.php" : source.api
            return "API：\(api) · 上游：\(source.musicSource)"
        case "custom":
            return "搜索：\(source.searchUrl)"
        default:
            return ""
        }
    }
}