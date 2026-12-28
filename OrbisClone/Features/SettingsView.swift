import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var showPinSheet = false
    @State private var showRestoreImporter = false
    @State private var backupURL: URL?
    @State private var backupError = ""
    @State private var showClearConfirm = false

    var body: some View {
        NavigationStack {
            ZStack {
                OrbisBackdrop(pal: pal).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        appearanceSection
                        readingSection
                        securitySection
                        backupSection
                        dataSection
                        aboutSection
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 30)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundColor(pal.accent)
                }
            }
            .sheet(isPresented: $showPinSheet) {
                PinSetupView()
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
            .fileImporter(isPresented: $showRestoreImporter, allowedContentTypes: [.json, .data], allowsMultipleSelection: false) { result in
                handleRestore(result)
            }
            .confirmationDialog("清空全部数据", isPresented: $showClearConfirm, titleVisibility: .visible) {
                Button("清空全部数据", role: .destructive) {
                    backupURL = nil
                    store.clearAllData()
                    store.showToast("已清空并恢复默认预置源")
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("会删除所有本地书文件、封面、阅读进度、收藏、观看记录与自定义源，并恢复默认预置源。此操作不可撤销。")
            }
        }
    }

    // MARK: 外观

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "外观")
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("主题")
                        .font(.system(size: 14))
                        .foregroundColor(pal.ink)
                    Spacer()
                    HStack(spacing: 6) {
                        themeChip(title: "纸墨", value: "paper")
                        themeChip(title: "深夜", value: "dark")
                    }
                }
                Divider().background(pal.line)
                Toggle(isOn: Binding(get: { store.state.monet }, set: { store.state.monet = $0 })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("莫奈取色")
                            .font(.system(size: 14))
                            .foregroundColor(pal.ink)
                        Text("开启后使用下方色板作为强调色；关闭则使用默认赭石色")
                            .font(.system(size: 10))
                            .foregroundColor(pal.sub)
                    }
                }
                .tint(pal.accent)

                HStack(spacing: 12) {
                    ForEach(OrbisTheme.monetPresets.indices, id: \.self) { i in
                        let preset = OrbisTheme.monetPresets[i]
                        Button(action: {
                            store.state.accentHex = preset.hex
                            store.state.monet = true
                        }) {
                            VStack(spacing: 4) {
                                Circle()
                                    .fill(Color(hex: preset.hex))
                                    .frame(width: 30, height: 30)
                                    .overlay(
                                        Circle().stroke(
                                            store.state.accentHex == preset.hex ? pal.ink : Color.clear,
                                            lineWidth: 2
                                        )
                                    )
                                Text(preset.name)
                                    .font(.system(size: 10))
                                    .foregroundColor(pal.sub)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                }
                .opacity(store.state.monet ? 1 : 0.45)
            }
            .padding(14)
            .cardStyle(corner: 16)
        }
    }

    private func themeChip(title: String, value: String) -> some View {
        let selected = store.state.theme == value
        return Button(action: { store.state.theme = value }) {
            Text(title)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundColor(selected ? .white : pal.sub)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(selected ? pal.accent : pal.card)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(pal.line, lineWidth: selected ? 0 : 0.6))
        }
        .buttonStyle(.plain)
    }

    // MARK: 阅读偏好

    private var readingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "阅读偏好", trailing: "全局默认")
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("字号")
                        .font(.system(size: 14))
                        .foregroundColor(pal.ink)
                    Spacer()
                    Button(action: { store.state.fontSize = max(14, store.state.fontSize - 1) }) {
                        Image(systemName: "minus.circle")
                            .font(.system(size: 20))
                            .foregroundColor(pal.accent)
                    }
                    .buttonStyle(.plain)
                    Text("\(Int(store.state.fontSize))")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(pal.ink)
                        .frame(width: 34)
                    Button(action: { store.state.fontSize = min(26, store.state.fontSize + 1) }) {
                        Image(systemName: "plus.circle")
                            .font(.system(size: 20))
                            .foregroundColor(pal.accent)
                    }
                    .buttonStyle(.plain)
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("行距")
                            .font(.system(size: 14))
                            .foregroundColor(pal.ink)
                        Spacer()
                        Text(String(format: "%.1f", store.state.lineHeight))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(pal.sub)
                    }
                    Slider(
                        value: Binding(get: { store.state.lineHeight }, set: { store.state.lineHeight = ($0 * 10).rounded() / 10 }),
                        in: 1.4...2.4,
                        step: 0.1
                    )
                    .tint(pal.accent)
                }
            }
            .padding(14)
            .cardStyle(corner: 16)
        }
    }

    // MARK: 安全与隐私

    private var securitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "安全与隐私")
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: Binding(get: { store.state.privacyBlur }, set: { store.state.privacyBlur = $0 })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("后台隐私遮罩")
                            .font(.system(size: 14))
                            .foregroundColor(pal.ink)
                        Text("切到后台或应用切换器中模糊并遮挡内容")
                            .font(.system(size: 10))
                            .foregroundColor(pal.sub)
                    }
                }
                .tint(pal.accent)

                Divider().background(pal.line)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("PIN 锁")
                            .font(.system(size: 14))
                            .foregroundColor(pal.ink)
                        Text(store.state.pin.isEmpty ? "未设置 · 设置后启动与回到前台需输入 4 位 PIN" : "已设置 · 启动与回到前台需解锁")
                            .font(.system(size: 10))
                            .foregroundColor(pal.sub)
                    }
                    Spacer()
                    if store.state.pin.isEmpty {
                        Button("设置") { showPinSheet = true }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(pal.accent)
                            .buttonStyle(.plain)
                    } else {
                        HStack(spacing: 14) {
                            Button("修改") { showPinSheet = true }
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(pal.accent)
                                .buttonStyle(.plain)
                            Button("清除") {
                                store.state.pin = ""
                                store.showToast("已清除 PIN")
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.red)
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(14)
            .cardStyle(corner: 16)
        }
    }

    // MARK: 备份与恢复

    private var backupSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "备份与恢复")
            VStack(alignment: .leading, spacing: 10) {
                Text("备份为 JSON：包含书源 / 音源 / 影视源配置、书架书目与阅读进度、收藏与观影记录。不包含本地书正文文件与封面图片。")
                    .font(.system(size: 11))
                    .foregroundColor(pal.sub)
                    .lineSpacing(2)
                HStack(spacing: 10) {
                    Button(action: { createBackup() }) {
                        HStack(spacing: 6) {
                            Image(systemName: "square.and.arrow.up")
                            Text("生成备份")
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(pal.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .cardStyle(corner: 10)
                    }
                    .buttonStyle(.plain)

                    Button(action: { showRestoreImporter = true }) {
                        HStack(spacing: 6) {
                            Image(systemName: "square.and.arrow.down")
                            Text("从文件恢复")
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(pal.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .cardStyle(corner: 10)
                    }
                    .buttonStyle(.plain)
                }
                if let url = backupURL {
                    ShareLink(item: url) {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.badge.arrow.up")
                            Text("分享备份文件（\(url.lastPathComponent)）")
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(pal.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                if !backupError.isEmpty {
                    Text(backupError)
                        .font(.system(size: 11))
                        .foregroundColor(.red)
                }
            }
            .padding(14)
            .cardStyle(corner: 16)
        }
    }

    // MARK: 数据

    private var dataSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "数据")
            Button(action: { showClearConfirm = true }) {
                HStack {
                    Image(systemName: "trash")
                    Text("清空全部数据")
                    Spacer()
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.red)
                .padding(14)
                .cardStyle(corner: 16)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: 关于

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "关于")
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Orbis 复刻 · 原生 SwiftUI")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(pal.ink)
                    Spacer()
                    Text("v1.0.0")
                        .font(.system(size: 12))
                        .foregroundColor(pal.sub)
                }
                Text("私人书影音档案馆：书库（本地 TXT / EPUB + Legado 书源）、音库（多音源搜索与歌词黑胶播放）、影库（苹果 CMS 影视源 + 线路选集 + 续播）。")
                    .font(.system(size: 11))
                    .foregroundColor(pal.sub)
                    .lineSpacing(2)
                Text("致谢开源项目：Legado（书源规则格式）、XIU2/Yuedu 与 liufuyou/read（书源合集）、LibreTV 与 maccms-source-checker（影视源清单）、GD 音乐 API、Gutendex。")
                    .font(.system(size: 11))
                    .foregroundColor(pal.sub)
                    .lineSpacing(2)
                    .padding(.top, 2)
            }
            .padding(14)
            .cardStyle(corner: 16)
        }
    }

    // MARK: 逻辑

    private func createBackup() {
        backupError = ""
        guard let data = store.exportBackupData() else {
            backupError = "生成备份失败"
            return
        }
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        let name = "Orbis-backup-\(f.string(from: Date())).json"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try data.write(to: url, options: .atomic)
            backupURL = url
            store.showToast("备份已生成，点下方按钮分享保存")
        } catch {
            backupError = "写入备份文件失败：\(error.localizedDescription)"
        }
    }

    private func handleRestore(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                store.showToast("读取备份文件失败")
                return
            }
            if store.importBackup(data) {
                backupURL = nil
                store.showToast("已恢复备份")
            } else {
                store.showToast("备份文件格式不正确")
            }
        case .failure(let err):
            store.showToast("选择文件失败：\(err.localizedDescription)")
        }
    }
}

// MARK: - PIN 设置

struct PinSetupView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal
    @Environment(\.dismiss) private var dismiss

    @State private var input = ""
    @State private var firstCode = ""
    @State private var stage = 0
    @State private var errorText = ""

    private let keys: [[String]] = [
        ["1", "2", "3"],
        ["4", "5", "6"],
        ["7", "8", "9"],
        ["取消", "0", "删除"]
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                OrbisBackdrop(pal: pal).ignoresSafeArea()
                VStack(spacing: 20) {
                    Text(stage == 0 ? "设置 4 位 PIN" : "再次输入确认")
                        .font(.system(.headline, design: .serif))
                        .foregroundColor(pal.ink)
                        .padding(.top, 10)

                    HStack(spacing: 16) {
                        ForEach(0..<4, id: \.self) { i in
                            Circle()
                                .fill(i < input.count ? pal.accent : Color.clear)
                                .frame(width: 14, height: 14)
                                .overlay(Circle().stroke(pal.sub.opacity(0.5), lineWidth: 1))
                        }
                    }
                    .frame(height: 20)

                    if !errorText.isEmpty {
                        Text(errorText)
                            .font(.caption)
                            .foregroundColor(.red)
                    }

                    Spacer(minLength: 0)

                    VStack(spacing: 12) {
                        ForEach(0..<4, id: \.self) { row in
                            HStack(spacing: 16) {
                                ForEach(keys[row], id: \.self) { key in
                                    Button(action: { tap(key) }) {
                                        Text(key)
                                            .font(.system(size: key.count > 1 ? 15 : 24, weight: .medium))
                                            .frame(width: 72, height: 54)
                                            .background(key == "取消" ? Color.clear : pal.card)
                                            .foregroundColor(pal.ink)
                                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    Spacer(minLength: 10)
                }
                .padding(.horizontal, 20)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                        .foregroundColor(pal.accent)
                }
            }
        }
        .onChange(of: input) { v in
            if v.count >= 4 {
                if stage == 0 {
                    firstCode = v
                    input = ""
                    stage = 1
                    errorText = ""
                } else if v == firstCode {
                    store.state.pin = firstCode
                    store.showToast("PIN 已设置")
                    dismiss()
                } else {
                    errorText = "两次输入不一致，请重新设置"
                    input = ""
                    firstCode = ""
                    stage = 0
                }
            }
        }
    }

    private func tap(_ key: String) {
        if key == "删除" {
            if !input.isEmpty { input.removeLast() }
            errorText = ""
        } else if key == "取消" {
            input = ""
            errorText = ""
        } else if input.count < 4 {
            input += key
        }
    }
}