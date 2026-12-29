import Foundation

// MARK: - 书源（兼容 Legado / 阅读 书源 JSON）

struct BookRuleSearch: Codable, Hashable {
    var bookList: String = ""
    var name: String = ""
    var author: String = ""
    var intro: String = ""
    var kind: String = ""
    var lastChapter: String = ""
    var coverUrl: String = ""
    var bookUrl: String = ""
    var wordCount: String = ""
}

struct BookRuleBookInfo: Codable, Hashable {
    var name: String = ""
    var author: String = ""
    var intro: String = ""
    var kind: String = ""
    var lastChapter: String = ""
    var coverUrl: String = ""
    var tocUrl: String = ""
    var wordCount: String = ""
}

struct BookRuleToc: Codable, Hashable {
    var chapterList: String = ""
    var chapterName: String = ""
    var chapterUrl: String = ""
    var nextTocUrl: String = ""
    var updateTime: String = ""
}

struct BookRuleContent: Codable, Hashable {
    var content: String = ""
    var nextContentUrl: String = ""
    var replaceRegex: String = ""
    var title: String = ""
}

struct BookSource: Identifiable, Codable, Hashable {
    var id: String = UUID().uuidString
    var name: String = ""
    /// bookSourceUrl（站点根地址）
    var url: String = ""
    var group: String = ""
    var enabled: Bool = true
    /// legado = 规则书源；kuwo = 内置酷我小说 API；gutenberg = 古登堡公版书
    var kind: String = "legado"
    var searchUrl: String = ""
    var ruleSearch: BookRuleSearch = BookRuleSearch()
    var ruleBookInfo: BookRuleBookInfo = BookRuleBookInfo()
    var ruleToc: BookRuleToc = BookRuleToc()
    var ruleContent: BookRuleContent = BookRuleContent()
    var header: String = ""
    var comment: String = ""
    /// full / partial / unsupported
    var compatibility: String = "full"
}

// MARK: - 书籍

struct BookChapter: Codable, Hashable, Identifiable {
    var index: Int = 0
    var title: String = ""
    /// 在线章节地址；本地书籍为空
    var url: String = ""
    /// 本地章节内容（HTML 或纯文本）
    var content: String = ""
    var id: String { "\(index)|\(url)" }
}

struct Book: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var title: String = ""
    var author: String = ""
    var intro: String = ""
    var kind: String = ""
    var coverURL: String = ""
    /// 本地封面文件名（covers 目录）
    var coverFile: String = ""
    /// txt / epub / kuwo / legado / gutenberg
    var format: String = "txt"
    var sourceId: String = ""
    var sourceName: String = ""
    var sourceBookUrl: String = ""
    var tocURL: String = ""
    var chapters: [BookChapter] = []
    var chapterIndex: Int = 0
    /// 当前章节内进度 0...1
    var progress: Double = 0
    var addedAt: Date = Date()
    var lastReadAt: Date? = nil
    /// 本地内容文件名（books 目录）
    var contentFile: String = ""

    var totalChapters: Int { chapters.count }
    /// 本地书：内容已落在 books/ 目录（txt / epub）
    var isLocal: Bool { format == "txt" || format == "epub" || !contentFile.isEmpty }
}

// MARK: - 音源与歌曲

struct AudioSource: Identifiable, Codable, Hashable {
    var id: String = UUID().uuidString
    var name: String = ""
    /// netease / itunes / gd / custom
    var kind: String = "netease"
    var enabled: Bool = true
    /// gdstudio 或 自定义音源的 API 根地址
    var api: String = ""
    /// GD 聚合音源的上游平台（netease / tencent / kuwo ...）
    var musicSource: String = "netease"
    /// 自定义声明式音源字段
    var searchUrl: String = ""
    var listPath: String = ""
    var idPath: String = "$.id"
    var namePath: String = "$.name"
    var artistPath: String = "$.artist"
    var albumPath: String = "$.album"
    var coverPath: String = "$.pic"
    /// 播放地址模板，支持 {{id}} / {{trackId}}
    var playUrl: String = ""
    var lyricUrl: String = ""
}

struct Song: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var trackId: String = ""
    var sourceId: String = ""
    /// netease / itunes / gd / custom
    var kind: String = ""
    var name: String = ""
    var artist: String = ""
    var album: String = ""
    var cover: String = ""
    var previewURL: String = ""
    var duration: Double = 0
    var albumId: String = ""
}

/// 逐字歌词片段：TTML <span> / 网易云 YRC（QQ 音乐 QRC）里的一个音节（字 / 词）及其起止时间（秒）
struct LyricWord: Hashable {
    var text: String
    var start: Double
    var end: Double
}

struct LyricLine: Identifiable, Hashable {
    let id = UUID()
    let time: Double
    let text: String
    /// 译文（没有译文时为空，播放页不显示第二行）
    var translation: String = ""
    /// 逐字时间轴（普通 LRC 没有逐字数据时为空数组，播放页退化为整行高亮）
    var words: [LyricWord] = []
    /// 该行结束时间（逐字歌词才有；0 表示未知）
    var endTime: Double = 0
    /// 制作名单行（作词 / 作曲 / 混音工程师 / 母带工程师 等）：保留在时间轴里参与高亮与 seek 计算，只在播放页隐藏显示
    var isCredit: Bool = false
}

// MARK: - 影视源（苹果 CMS VOD）

struct VideoSource: Identifiable, Codable, Hashable {
    var id: String = UUID().uuidString
    var name: String = ""
    var api: String = ""
    var enabled: Bool = true
    var group: String = ""
}

struct VideoHistory: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var sourceId: String = ""
    var sourceName: String = ""
    var vodId: String = ""
    var title: String = ""
    var poster: String = ""
    var episodeIndex: Int = 0
    var episodeName: String = ""
    var lineIndex: Int = 0
    var url: String = ""
    var progress: Double = 0
    var duration: Double = 0
    var updatedAt: Date = Date()
}

// MARK: - 影视收藏

struct VideoFavorite: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var sourceId: String = ""
    var sourceName: String = ""
    var vodId: String = ""
    var title: String = ""
    var poster: String = ""
    var remark: String = ""
    var year: String = ""
    var area: String = ""
    var typeName: String = ""
    var actor: String = ""
    var director: String = ""
    var brief: String = ""
    var score: String = ""
    var categoryId: String = ""
    var addedAt: Date = Date()
}

// MARK: - 本地视频 / 相册视频

struct LocalVideo: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var title: String = ""
    var fileName: String = ""
    var sizeBytes: Int64 = 0
    /// files = 系统文件导入；photos = 相册导入
    var origin: String = "files"
    var addedAt: Date = Date()
}

// MARK: - 全局状态

struct AppState: Codable {
    var theme: String = "glass"          // glass / light（均为磨砂玻璃风格）
    var accentHex: String = "5b8cff"
    var monet: Bool = true
    var tmdbKey: String = ""             // TMDB API Key（v3）或 Read Access Token；留空使用内置趋势精选
    var bookSources: [BookSource] = []
    var audioSources: [AudioSource] = []
    var videoSources: [VideoSource] = []
    var books: [Book] = []
    var favorites: [Song] = []
    var recentSongs: [Song] = []
    var videoHistory: [VideoHistory] = []
    var videoFavorites: [VideoFavorite] = []
    var pin: String = ""
    var privacyBlur: Bool = true
    var fontSize: Double = 18
    var lineHeight: Double = 1.8
    var readerTheme: String = "paper"    // paper / sepia / night / green
    var seeded: Bool = false

    // 导航与底栏
    var tabBarAutoCollapse: Bool = true
    var tabBarShowLabels: Bool = true
    var tabBarGlass: Bool = true
    var hideMiniPlayer: Bool = false
    var rememberLastTab: Bool = true
    var lastTab: Int = 0
    var hapticsEnabled: Bool = true
    // 主页
    var homeShowOrbitCards: Bool = true
    // 影视播放（参考 KSPlayer / SenPlayer 的设置项）
    var videoAutoNext: Bool = true
    var videoSpeed: Double = 1.0
    var videoAspectFill: Bool = false
    var videoResume: Bool = true
    var videoSeekSeconds: Double = 10
    var videoKeepAwake: Bool = true
    // 本地视频 / 相册视频
    var localVideos: [LocalVideo] = []

    enum CodingKeys: String, CodingKey {
        case theme, accentHex, monet, bookSources, audioSources, videoSources, books, favorites, recentSongs, videoHistory, videoFavorites, pin, privacyBlur, fontSize, lineHeight, readerTheme, seeded
        case tabBarAutoCollapse, tabBarShowLabels, tabBarGlass, hideMiniPlayer, rememberLastTab, lastTab, hapticsEnabled
        case homeShowOrbitCards, videoAutoNext, videoSpeed, videoAspectFill, videoResume, videoSeekSeconds, videoKeepAwake, localVideos, tmdbKey
    }
}

// 自定义解码：旧版 store.json / 备份文件缺少新字段时自动使用默认值，避免升级后数据丢失
extension AppState {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // 旧版 paper / dark 统一升级为新的深色磨砂玻璃主题；旧默认赭石强调色升级为冰川蓝
        let oldTheme = try c.decodeIfPresent(String.self, forKey: .theme) ?? "glass"
        theme = (oldTheme == "light") ? "light" : "glass"
        let oldAccent = try c.decodeIfPresent(String.self, forKey: .accentHex) ?? "5b8cff"
        accentHex = (oldAccent == "9a7b4f") ? "5b8cff" : oldAccent
        monet = try c.decodeIfPresent(Bool.self, forKey: .monet) ?? true
        tmdbKey = try c.decodeIfPresent(String.self, forKey: .tmdbKey) ?? ""
        bookSources = try c.decodeIfPresent([BookSource].self, forKey: .bookSources) ?? []
        audioSources = try c.decodeIfPresent([AudioSource].self, forKey: .audioSources) ?? []
        videoSources = try c.decodeIfPresent([VideoSource].self, forKey: .videoSources) ?? []
        books = try c.decodeIfPresent([Book].self, forKey: .books) ?? []
        favorites = try c.decodeIfPresent([Song].self, forKey: .favorites) ?? []
        recentSongs = try c.decodeIfPresent([Song].self, forKey: .recentSongs) ?? []
        videoHistory = try c.decodeIfPresent([VideoHistory].self, forKey: .videoHistory) ?? []
        videoFavorites = try c.decodeIfPresent([VideoFavorite].self, forKey: .videoFavorites) ?? []
        pin = try c.decodeIfPresent(String.self, forKey: .pin) ?? ""
        privacyBlur = try c.decodeIfPresent(Bool.self, forKey: .privacyBlur) ?? true
        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 18
        lineHeight = try c.decodeIfPresent(Double.self, forKey: .lineHeight) ?? 1.8
        readerTheme = try c.decodeIfPresent(String.self, forKey: .readerTheme) ?? "paper"
        seeded = try c.decodeIfPresent(Bool.self, forKey: .seeded) ?? false
        tabBarAutoCollapse = try c.decodeIfPresent(Bool.self, forKey: .tabBarAutoCollapse) ?? true
        tabBarShowLabels = try c.decodeIfPresent(Bool.self, forKey: .tabBarShowLabels) ?? true
        tabBarGlass = try c.decodeIfPresent(Bool.self, forKey: .tabBarGlass) ?? true
        hideMiniPlayer = try c.decodeIfPresent(Bool.self, forKey: .hideMiniPlayer) ?? false
        rememberLastTab = try c.decodeIfPresent(Bool.self, forKey: .rememberLastTab) ?? true
        lastTab = try c.decodeIfPresent(Int.self, forKey: .lastTab) ?? 0
        hapticsEnabled = try c.decodeIfPresent(Bool.self, forKey: .hapticsEnabled) ?? true
        homeShowOrbitCards = try c.decodeIfPresent(Bool.self, forKey: .homeShowOrbitCards) ?? true
        videoAutoNext = try c.decodeIfPresent(Bool.self, forKey: .videoAutoNext) ?? true
        videoSpeed = try c.decodeIfPresent(Double.self, forKey: .videoSpeed) ?? 1.0
        videoAspectFill = try c.decodeIfPresent(Bool.self, forKey: .videoAspectFill) ?? false
        videoResume = try c.decodeIfPresent(Bool.self, forKey: .videoResume) ?? true
        videoSeekSeconds = try c.decodeIfPresent(Double.self, forKey: .videoSeekSeconds) ?? 10
        videoKeepAwake = try c.decodeIfPresent(Bool.self, forKey: .videoKeepAwake) ?? true
        localVideos = try c.decodeIfPresent([LocalVideo].self, forKey: .localVideos) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(theme, forKey: .theme)
        try c.encode(accentHex, forKey: .accentHex)
        try c.encode(monet, forKey: .monet)
        try c.encode(bookSources, forKey: .bookSources)
        try c.encode(audioSources, forKey: .audioSources)
        try c.encode(videoSources, forKey: .videoSources)
        try c.encode(books, forKey: .books)
        try c.encode(favorites, forKey: .favorites)
        try c.encode(recentSongs, forKey: .recentSongs)
        try c.encode(videoHistory, forKey: .videoHistory)
        try c.encode(videoFavorites, forKey: .videoFavorites)
        try c.encode(pin, forKey: .pin)
        try c.encode(privacyBlur, forKey: .privacyBlur)
        try c.encode(fontSize, forKey: .fontSize)
        try c.encode(lineHeight, forKey: .lineHeight)
        try c.encode(readerTheme, forKey: .readerTheme)
        try c.encode(seeded, forKey: .seeded)
        try c.encode(tabBarAutoCollapse, forKey: .tabBarAutoCollapse)
        try c.encode(tabBarShowLabels, forKey: .tabBarShowLabels)
        try c.encode(tabBarGlass, forKey: .tabBarGlass)
        try c.encode(hideMiniPlayer, forKey: .hideMiniPlayer)
        try c.encode(rememberLastTab, forKey: .rememberLastTab)
        try c.encode(lastTab, forKey: .lastTab)
        try c.encode(hapticsEnabled, forKey: .hapticsEnabled)
        try c.encode(homeShowOrbitCards, forKey: .homeShowOrbitCards)
        try c.encode(videoAutoNext, forKey: .videoAutoNext)
        try c.encode(videoSpeed, forKey: .videoSpeed)
        try c.encode(videoAspectFill, forKey: .videoAspectFill)
        try c.encode(videoResume, forKey: .videoResume)
        try c.encode(videoSeekSeconds, forKey: .videoSeekSeconds)
        try c.encode(videoKeepAwake, forKey: .videoKeepAwake)
        try c.encode(localVideos, forKey: .localVideos)
        try c.encode(tmdbKey, forKey: .tmdbKey)
    }
}

// MARK: - 在线搜索结果

struct OnlineBook: Hashable, Identifiable {
    var id: String { bookUrl }
    var title: String = ""
    var author: String = ""
    var intro: String = ""
    var kind: String = ""
    var lastChapter: String = ""
    var cover: String = ""
    var bookUrl: String = ""
    var sourceId: String = ""
    var sourceName: String = ""
}