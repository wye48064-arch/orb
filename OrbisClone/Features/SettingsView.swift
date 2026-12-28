import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.orbis) private var pal

    @State private var showPinSheet = false
    @State private var showRestoreImporter = false
    @State private var backupURL: URL?
    @State private var backupError = ""
    @State private var showClearConfirm = false
    @State private var showBookSources = false
    @State private var showAudioSources = false
    @State private var showVideoSources = false
    @State private var showLocalVideos = false

    private let speedOptions: [Double] = [0.75, 1.0, 1.25, 1.5, 2.0]
    private let seekOptions: [Double] = [5, 10, 15, 30]

    var body: some View {
        NavigationStack {
            ZStack {
                OrbisBackdrop(pal: pal).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        appearanceSection
                        navigationSection
                        playbackSection
                        mediaSection
                        tmdbSection
                        readingSection
                        securitySection
                        dataSection
                        aboutSection
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 36)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationBarHidden(true)
            .sheet(isPresented: $showPinSheet) {
                PinSetupView()
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
            .sheet(isPresented: $showBookSources) {
                BookSourceView()
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
            .sheet(isPresented: $showAudioSources) {
                AudioSourceView()
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
            .sheet(isPresented: $showVideoSources) {
                VideoSourceView()
                    .environmentObject(store)
                    .environment(\.orbis, pal)
            }
            .sheet(isPresented: $showLocalVideos) {
                LocalVideosView()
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
                Text("会删除所有本地书文件、封面、本地视频、阅读进度、收藏、观看记录与自定义源，并恢复默认预置源。此操作不可撤销。")
            }
        }
    }

    // MARK: 顶部标题（参考 WeBox 的大标题 + 分组磨砂卡片，无 Pro 卡片）

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("设置")
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundColor(pal.ink)
            Text("外观、底栏、播放与数据")
                .font(.system(size: 12))
                .foregroundColor(pal.sub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 分组容器

    private func groupCard<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(pal.sub)
                .padding(.leading, 8)
            VStack(alignment: .leading, spacing: 14) {
                content()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle(corner: 24)
        }
    }

    private func toggleRow(_ title: String, _ detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14))
                    .foregroundColor(pal.ink)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 10))
                        .foregroundColor(pal.sub)
                }
            }
        }
        .tint(pal.accent)
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundColor(selected ? .white : pal.sub)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(selected ? pal.accent : pal.card)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(pal.line, lineWidth: selected ? 0 : 0.6))
        }
        .buttonStyle(.plain)
    }

    // MARK: 外观

    private var appearanceSection: some View {
        groupCard("外观", icon: "paintpalette") {
            HStack {
                Text("主题")
                    .font(.system(size: 14))
                    .foregroundColor(pal.ink)
                Spacer()
                HStack(spacing: 6) {
                    chip("深色磨砂", selected: store.state.theme != "light") { store.state.theme = "glass" }
                    chip("浅色磨砂", selected: store.state.theme == "light") { store.state.theme = "light" }
                }
            }
            Divider().background(pal.line)
            toggleRow("莫奈取色", "开启后使用下方色板作为强调色；关闭则使用默认赭石色", isOn: Binding(
                get: { store.state.monet },
                set: { store.state.monet = $0 }
            ))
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
            Divider().background(pal.line)
            toggleRow("主页显示轨道卡片", "关闭后主页不显示书库 / 音库 / 影库三张大卡片轮播", isOn: Binding(
                get: { store.state.homeShowOrbitCards },
                set: { store.state.homeShowOrbitCards = $0 }
            ))
        }
    }

    // MARK: 导航与底栏

    private var navigationSection: some View {
        groupCard("导航与底栏", icon: "rectangle.bottomthird.inset.filled") {
            toggleRow("底栏滚动自动收起", "向下滑动时缩成当前页面小胶囊，向上滑动或点按展开", isOn: Binding(
                get: { store.state.tabBarAutoCollapse },
                set: { store.state.tabBarAutoCollapse = $0 }
            ))
            Divider().background(pal.line)
            toggleRow("底栏显示文字", "关闭后底栏只显示图标，更紧凑", isOn: Binding(
                get: { store.state.tabBarShowLabels },
                set: { store.state.tabBarShowLabels = $0 }
            ))
            Divider().background(pal.line)
            toggleRow("底栏液态玻璃", "关闭后使用纯色不透明底栏", isOn: Binding(
                get: { store.state.tabBarGlass },
                set: { store.state.tabBarGlass = $0 }
            ))
            Divider().background(pal.line)
            toggleRow("隐藏迷你播放条", "关闭底部迷你播放条；音乐仍会继续播放", isOn: Binding(
                get: { store.state.hideMiniPlayer },
                set: { store.state.hideMiniPlayer = $0 }
            ))
            Divider().background(pal.line)
            toggleRow("记住上次停留的标签", "重新打开 App 时回到上次的书库 / 音库 / 影库", isOn: Binding(
                get: { store.state.rememberLastTab },
                set: { store.state.rememberLastTab = $0 }
            ))
            Divider().background(pal.line)
            toggleRow("触感反馈", "切换标签、倍速、收藏等操作时提供轻微振动", isOn: Binding(
                get: { store.state.hapticsEnabled },
                set: { store.state.hapticsEnabled = $0 }
            ))
        }
    }

    // MARK: 影视播放（参考 KSPlayer 的播放设置）

    private var playbackSection: some View {
        groupCard("影视播放 · 参考 KSPlayer", icon: "play.rectangle") {
            toggleRow("自动播放下一集", "本集播完后自动切到下一集", isOn: Binding(
                get: { store.state.videoAutoNext },
                set: { store.state.videoAutoNext = $0 }
            ))
            Divider().background(pal.line)
            toggleRow("自动续播上次进度", "重新打开同一部剧时从上次位置继续", isOn: Binding(
                get: { store.state.videoResume },
                set: { store.state.videoResume = $0 }
            ))
            Divider().background(pal.line)
            toggleRow("播放时屏幕常亮", "进入播放器时禁止自动锁屏，退出后恢复", isOn: Binding(
                get: { store.state.videoKeepAwake },
                set: { store.state.videoKeepAwake = $0 }
            ))
            Divider().background(pal.line)
            VStack(alignment: .leading, spacing: 8) {
                Text("画面比例")
                    .font(.system(size: 14))
                    .foregroundColor(pal.ink)
                Text("也可在播放页顶栏一键切换")
                    .font(.system(size: 10))
                    .foregroundColor(pal.sub)
                HStack(spacing: 8) {
                    chip("适应屏幕", selected: !store.state.videoAspectFill) { store.state.videoAspectFill = false }
                    chip("填充屏幕", selected: store.state.videoAspectFill) { store.state.videoAspectFill = true }
                }
            }
            Divider().background(pal.line)
            VStack(alignment: .leading, spacing: 8) {
                Text("默认倍速")
                    .font(.system(size: 14))
                    .foregroundColor(pal.ink)
                Text("进入播放器后自动使用该倍速，也可在播放页顶栏随时切换")
                    .font(.system(size: 10))
                    .foregroundColor(pal.sub)
                HStack(spacing: 6) {
                    ForEach(speedOptions, id: \.self) { v in
                        let selected = abs(store.state.videoSpeed - v) < 0.01
                        Button(action: { store.state.videoSpeed = v }) {
                            Text(Fmt.speed(v))
                                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                .foregroundColor(selected ? .white : pal.sub)
                                .frame(maxWidth: .infinity)
                                .frame(height: 30)
                                .background(selected ? pal.accent : pal.card)
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(pal.line, lineWidth: selected ? 0 : 0.6))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Divider().background(pal.line)
            VStack(alignment: .leading, spacing: 8) {
                Text("双击快进 / 快退步长")
                    .font(.system(size: 14))
                    .foregroundColor(pal.ink)
                Text("播放页双击画面左 / 右侧生效（需先隐藏控制栏）")
                    .font(.system(size: 10))
                    .foregroundColor(pal.sub)
                HStack(spacing: 8) {
                    ForEach(seekOptions, id: \.self) { v in
                        chip("\(Int(v)) 秒", selected: abs(store.state.videoSeekSeconds - v) < 0.01) {
                            store.state.videoSeekSeconds = v
                        }
                    }
                }
            }
            Divider().background(pal.line)
            HStack(spacing: 10) {
                Image(systemName: "cpu")
                    .font(.system(size: 14))
                    .foregroundColor(pal.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("播放内核：系统 AVPlayer（原生）")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(pal.ink)
                    Text("HLS / m3u8 原生硬解；倍速、连播、续播、画面填充、双击快进、收藏均已内置")
                        .font(.system(size: 10))
                        .foregroundColor(pal.sub)
                        .lineSpacing(2)
                }
            }
        }
    }

    // MARK: 媒体库

    private var mediaSection: some View {
        groupCard("媒体库", icon: "books.vertical") {
            settingsNavRow(icon: "text.book.closed", title: "书源管理", detail: "\(store.state.bookSources.count) 个书源 · 启用 \(store.state.bookSources.filter { $0.enabled }.count)") {
                showBookSources = true
            }
            Divider().background(pal.line)
            settingsNavRow(icon: "waveform", title: "音源管理", detail: "\(store.state.audioSources.count) 个音源 · 启用 \(store.state.audioSources.filter { $0.enabled }.count)") {
                showAudioSources = true
            }
            Divider().background(pal.line)
            settingsNavRow(icon: "film", title: "影视源管理", detail: "\(store.state.videoSources.count) 个片源 · 启用 \(store.state.videoSources.filter { $0.enabled }.count)") {
                showVideoSources = true
            }
            Divider().background(pal.line)
            settingsNavRow(icon: "folder", title: "本地视频", detail: "\(store.state.localVideos.count) 个本地 / 相册视频") {
                showLocalVideos = true
            }
            Divider().background(pal.line)
            VStack(alignment: .leading, spacing: 8) {
                Text("恢复预置与内置资源")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(pal.ink)
                Text("补回预置书源（含 88 条内置 Legado 书源）、音源、影视源；不会删除已有自定义源")
                    .font(.system(size: 10))
                    .foregroundColor(pal.sub)
                    .lineSpacing(2)
                HStack(spacing: 8) {
                    restoreButton("书源") {
                        store.restoreDefaultBookSources()
                        store.showToast("已恢复预置与内置书源")
                    }
                    restoreButton("音源") {
                        store.restoreDefaultAudioSources()
                        store.showToast("已恢复预置音源")
                    }
                    restoreButton("影视源") {
                        store.restoreDefaultVideoSources()
                        store.showToast("已恢复预置影视源")
                    }
                }
            }
        }
    }

    // MARK: 影视数据源 · TMDB

    private var tmdbSection: some View {
        groupCard("影视数据源 · TMDB", icon: "sparkles.tv") {
            Text("影库首页默认使用 TMDB 作为发现数据源。留空时使用随包附带的本周趋势精选；填入你自己的 TMDB API Key（v3）或 API Read Access Token 后，会实时拉取本周趋势并支持 TMDB 搜索。")
                .font(.system(size: 11))
                .foregroundColor(pal.sub)
                .lineSpacing(3)
            TextField("TMDB API Key / Read Access Token", text: Binding(
                get: { store.state.tmdbKey },
                set: { store.state.tmdbKey = $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            ))
            .font(.system(size: 13))
            .foregroundColor(pal.ink)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .textContentType(.password)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(Color.white.opacity(pal.isDark ? 0.06 : 0.5))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(pal.line, lineWidth: 0.6)
            )
            HStack(spacing: 8) {
                Image(systemName: "checkmark.shield")
                    .font(.system(size: 13))
                    .foregroundColor(pal.accent)
                Text(store.state.tmdbKey.isEmpty ? "当前：内置 TMDB 本周趋势精选（离线可用）" : "当前：实时 TMDB API")
                    .font(.system(size: 11))
                    .foregroundColor(pal.sub)
                Spacer(minLength: 0)
            }
            Link(destination: URL(string: "https://www.themoviedb.org/settings/api")!) {
                HStack(spacing: 6) {
                    Image(systemName: "link")
                    Text("申请免费 TMDB API Key")
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .semibold))
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(pal.accent)
            }
            Text("This product uses the TMDB API but is not endorsed or certified by TMDB.")
                .font(.system(size: 10))
                .foregroundColor(pal.sub.opacity(0.8))
        }
    }

    private func settingsNavRow(icon: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(pal.accentSoft)
                        .frame(width: 34, height: 34)
                    Image(systemName: icon)
                        .font(.system(size: 14))
                        .foregroundColor(pal.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(pal.ink)
                    Text(detail)
                        .font(.system(size: 10))
                        .foregroundColor(pal.sub)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(pal.sub.opacity(0.55))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func restoreButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(pal.accent)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(pal.accentSoft)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: 阅读偏好

    private var readingSection: some View {
        groupCard("阅读偏好 · 全局默认", icon: "book") {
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
    }

    // MARK: 安全与隐私

    private var securitySection: some View {
        groupCard("安全与隐私", icon: "lock.shield") {
            toggleRow("后台隐私遮罩", "切到后台或应用切换器中模糊并遮挡内容", isOn: Binding(
                get: { store.state.privacyBlur },
                set: { store.state.privacyBlur = $0 }
            ))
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
    }

    // MARK: 数据（备份与恢复 / 清空）

    private var dataSection: some View {
        groupCard("数据", icon: "externaldrive") {
            Text("备份为 JSON：包含书源 / 音源 / 影视源配置、书架书目与阅读进度、收藏与观影记录。不包含本地书正文、本地视频文件与封面图片。")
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
            Divider().background(pal.line)
            Button(action: { showClearConfirm = true }) {
                HStack {
                    Image(systemName: "trash")
                    Text("清空全部数据")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .opacity(0.6)
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.red)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: 关于

    private var aboutSection: some View {
        groupCard("关于", icon: "info.circle") {
            HStack {
                Text("Orbis 复刻 · 原生 SwiftUI")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(pal.ink)
                Spacer()
                Text("v1.3.1")
                    .font(.system(size: 12))
                    .foregroundColor(pal.sub)
            }
            Text("私人书影音档案馆：书库（本地 TXT / EPUB + Legado 书源）、音库（多音源搜索与歌词黑胶播放）、影库（TMDB 沉浸式首页 / 继续观看 / 资源库 / 记录 / 苹果 CMS 片源 + 线路选集 + 续播 + 本地与网络播放）。")
                .font(.system(size: 11))
                .foregroundColor(pal.sub)
                .lineSpacing(2)
            Text("界面与交互参考：iOS 26 Liquid Glass 人机界面指南、WeBox（沉浸式首页、磨砂玻璃与悬浮标签栏）、SenPlayer 与 kingslay/KSPlayer（倍速、自动连播、续播、画面比例、双击快进等播放能力）。书源规则兼容 Legado；影视元数据来自 TMDB，本产品使用 TMDB API 但未获 TMDB 认可或认证。")
                .font(.system(size: 11))
                .foregroundColor(pal.sub)
                .lineSpacing(2)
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