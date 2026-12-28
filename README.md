# OrbisClone — Orbis 的 iOS 原生复刻（SwiftUI）

参照 [orbis.4-ox.com](https://orbis.4-ox.com) 的功能定位（私人书 / 影 / 音本地档案馆），用 **纯原生 SwiftUI** 从零编写的 iOS App 工程，不依赖任何第三方 SPM 包，最低支持 **iOS 16**。自带证书签名环境可直接用 Xcode 打开并签名安装。

> 说明：本工程在 Windows 上编写，已通过 tree-sitter Swift 语法校验（29 个源文件，0 语法错误）与人工语义审查，但**尚未在 Xcode 中真实编译**。首次在 Xcode 打开如有个别编译报错，把报错原文发来即可快速修复。

---

## 一、四大部分功能

### 1. 书库
- **书架**：3 列网格、封面/阅读进度/章节数展示，长按可删除，右上角添加按钮支持导入本地 TXT / EPUB（`fileImporter`）。
- **本地书**：内置 TXT 章节切分（中文章节正则）、EPUB 解析（`MiniZip` 自研 ZIP 解包 + OPF/NCX 解析）。
- **在线书**：
  - 预置 **酷我小说** 直连书源（搜索 / 目录 / 正文）。
  - 预置 **古登堡公版书**（搜到后直接下载 EPUB/TXT 入本地书架）。
  - 支持导入 **Legado（阅读）书源 JSON**：单条/数组/`{bookSource:[...]}` 均可，URL 导入（GitHub blob 链接自动转 raw）；自研规则引擎支持搜索/详情/目录/正文，规则语法覆盖 CSS 风格选择器 + `@` 链（class/tag/id/text/href/src 等）、JSONPath（`$.` / `$..`）、XPath 子集、`{{}}` 模板、`##正则##替换`、`<js>` 容错降级。
- **阅读器**：`WKWebView` 注入排版模板；目录抽屉、上一章/下一章、滚动进度记录、字号 14–26、行距 1.4–2.4、4 种底色（纸白 / 羊皮 / 护眼绿 / 夜间）。

### 2. 音库
- **搜索**：按来源聚合搜索，三种模式（搜索 / 收藏 / 最近）。
- **播放**：`AVPlayer` + 后台播放（`UIBackgroundModes: audio`）+ 锁屏「正在播放」信息；播放模式 顺序 / 单曲 / 随机；上一首 / 下一首 / 进度拖动。
- **正在播放页**：深色渐变 + 旋转黑胶、歌词滚动高亮（支持解析 LRC / 双语歌词）。
- **音源**：
  - 预置 **网易云音乐**（搜索 / 歌词 / 外链播放）、**Apple iTunes 试听**（30 秒 preview）、**GD 聚合音乐 API**（`music-api.gdstudio.xyz`，source=netease）。
  - 支持导入自定义音源 JSON（支持 `search/url/lyric` 模板 URL 与 JSONPath 取字段），也可从 URL 导入。

### 3. 影库
- **聚合搜索**：多源并发搜索，2 列海报网格展示。
- **片源浏览**：点开任一启用的片源 → 分类 chips + 分页列表（滚动到底自动加载下一页）。
- **详情页**：海报 hero、简介可展开、播放线路切换、选集自适应网格、自动定位上次观看集数。
- **播放器**：`AVKit VideoPlayer` + 自绘控制层，支持续播（同一资源进度 >3 秒自动跳转）、每 5 秒落盘历史、播完自动下一集、倍速/画中画由系统原生控件提供、错误重试。
- **影视源**：默认预置 **6 个** 已实测直连可用的苹果 CMS VOD 接口（豆瓣 / 360 / 非凡 / 红牛 / 豪华 / 金鹰），解析逻辑按 `vod_play_from` `$$$`、`vod_play_url` `$$$ → # → $` 拆分，优先选名称含 m3u8 的线路。支持手动添加（名称 + API 地址）及从 GitHub 社区清单 URL 批量导入：
  - LibreTV SourceList v2（`PacoZhou1/libretv-sources`）
  - `WDXwang/maccms-source-checker` 的 `checked_sources.json`
  - TVBox 配置（`sites` 数组）、裸数组、`{data:[...]}` 等格式

### 4. 主页与其他
- **主页**：顶部「ORBIS / 私人藏馆」标题栏 + 设置入口；3 张可横滑的「轨道卡片」（书库 / 音库 / 影库，带半调圆点与圆环装饰，点击直达对应 Tab）；全局搜索框（一键三路并发搜书 / 歌 / 影，结果分段展示）；「继续阅读」「最近聆听」「继续观看」三个横滑区块；「来源速览」3 张统计卡。
- **统一搜索**：结果分书库 / 音源 / 影库三段，书库前 4 条可展开全部并可跳转完整搜索页。
- **底部 Tab + 迷你播放器**：任何页面底部常驻迷你播放条（封面、歌名、播放/暂停、下一首）。
- **外观**：纸墨 / 深夜双主题，莫奈取色开关 + 6 套色板（赭石 / 苔绿 / 靛青 / 绛紫 / 朱砂 / 松石）。
- **安全**：隐私遮罩（进入后台或非活跃时模糊遮挡）、4 位 PIN 码锁（冷启动锁屏、后台返回锁屏）、PIN 设置/修改/清除。
- **备份**：导出/导入全量 JSON 备份（书源、音源、影视源、书架、播放历史、设置）。
- **数据存储**：全部状态持久化在 `Documents/Orbis/store.json`（0.5 秒防抖写入），封面缓存在 `covers/`，本地书正文在 `books/`。

---

## 二、项目结构

```
OrbisClone/
├── OrbisClone.xcodeproj/          # Xcode 工程（含共享 scheme）
├── OrbisClone/
│   ├── App/                       # OrbisCloneApp.swift / RootView.swift
│   ├── Core/                      # Models / Net / HTMLLite / LegadoEngine / MiniZip / EPUB /
│   │                              # BookService / AudioService / VideoService / AppStore / Theme
│   ├── Features/                  # Components / HomeView / UnifiedSearchView / LockView / SettingsView
│   │   ├── Books/                 # BookShelfView / BookReaderView / BookSourceView / OnlineBookViews
│   │   ├── Audio/                 # AudioLibraryView / NowPlayingView / AudioSourceView
│   │   └── Video/                 # VideoLibraryView / VideoDetailView / VideoPlayerView / VideoSourceView
│   ├── Assets.xcassets/           # AppIcon（1024 单尺寸）与资源目录
│   └── Info.plist                 # ATS 允许 HTTP、后台音频、竖横屏等
├── .github/workflows/build-ipa.yml  # GitHub Actions 云构建未签名 IPA
├── project.yml                    # XcodeGen 备用工程描述（可选）
└── README.md
```

- Bundle ID：`com.orbis.clone`（可自行修改）
- 显示名：`Orbis 复刻`
- 版本：1.0.0 (1)

---

## 三、编译与签名

### 方式 A：Xcode 本地签名（推荐，你有证书）
1. 把整个 `OrbisClone` 文件夹拷贝到 Mac（或直接解压到 Mac 本地）。
2. 双击 `OrbisClone.xcodeproj` 用 Xcode 打开。
3. 选中左侧工程 `OrbisClone` → Targets `OrbisClone` → **Signing & Capabilities**：
   - 勾选 **Automatically manage signing**；
   - **Team** 选择你的证书/账号；
   - 如需改 Bundle Identifier（避免冲突）直接改 `com.orbis.clone`。
4. 连接 iPhone（需在设备上信任开发者），选择真机设备，点 ▶ Run（⌘R）。

命令行签名打包（可选，把 `<TEAM_ID>` 换成你的 Team ID）：
```bash
xcodebuild -project OrbisClone.xcodeproj -scheme OrbisClone \
  -configuration Release -sdk iphoneos -archivePath build/OrbisClone.xcarchive archive \
  DEVELOPMENT_TEAM=<TEAM_ID> -allowProvisioningUpdates
```

### 方式 B：GitHub Actions 构建未签名 IPA → 用你的证书自签
1. 在 GitHub 新建仓库，把 `OrbisClone` 文件夹内的全部内容（含 `.github`）推到 `main` 分支。
2. 进入仓库 **Actions → Build unsigned IPA → Run workflow**。
3. 完成后在该次运行页面下载 artifact `OrbisClone-unsigned-ipa`，得到 `OrbisClone-unsigned.ipa`。
4. 用你的签名方式（爱思助手 / Sideloadly / 轻松签 / 自建重签工具等）对 IPA 重签并安装到 iPhone。

> 若 Xcode 打开时提示工程格式问题，可在 Mac 上运行 `brew install xcodegen && cd OrbisClone && xcodegen generate` 用 `project.yml` 重新生成工程。

---

## 四、预置源与网络说明

| 类别 | 预置 | 备注 |
| --- | --- | --- |
| 书源 | 酷我小说、古登堡公版书 | 支持再导入 Legado JSON 书源（如 `XIU2/Yuedu`、`liufuyou/read` 的 yck / yiove 合集） |
| 音源 | 网易云音乐、Apple iTunes 试听、GD 聚合 | 自定义 JSON 音源导入 |
| 影视源 | 豆瓣资源 / 360影视 / 非凡影视 / 红牛资源 / 豪华资源 / 金鹰资源 | 6 个苹果 CMS VOD 接口（2026-12-28 实测直连可用）；支持从 URL 批量导入 LibreTV / maccms-checker / TVBox 清单 |

- 所有在线源均为第三方公开接口，可用性随对方服务变化；可在各「源管理」页停用/启用、删除或恢复默认。
- `Info.plist` 已开启 `NSAllowsArbitraryLoads` 以支持各类 HTTP 源；网易云 VIP/版权曲外链会 404，属正常现象，可切 iTunes 试听或 GD 源。
- 古登堡（gutendex.com）在国内可能超时，属可选源。

---

## 五、已知限制（首版）
- 未在本机真实编译，首次构建可能有个别 Swift 编译错误需微调（把报错发回即可）。
- 视频播放依赖系统 `AVPlayer` 对 m3u8 的支持，部分加密/特殊编码片源可能无法解码。
- 在线书正文缓存仅保留最近阅读章节（内存级），离线副本请使用本地导入的 TXT / EPUB。
- Legado 规则引擎为自研子集实现，极少数依赖 JS 脚本 / 复杂 XPath 的书源可能解析不全。