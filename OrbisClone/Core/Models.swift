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

struct LyricLine: Identifiable, Hashable {
    let id = UUID()
    let time: Double
    let text: String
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

// MARK: - 全局状态

struct AppState: Codable {
    var theme: String = "paper"          // paper / dark
    var accentHex: String = "9a7b4f"
    var monet: Bool = true
    var bookSources: [BookSource] = []
    var audioSources: [AudioSource] = []
    var videoSources: [VideoSource] = []
    var books: [Book] = []
    var favorites: [Song] = []
    var recentSongs: [Song] = []
    var videoHistory: [VideoHistory] = []
    var pin: String = ""
    var privacyBlur: Bool = true
    var fontSize: Double = 18
    var lineHeight: Double = 1.8
    var readerTheme: String = "paper"    // paper / sepia / night / green
    var seeded: Bool = false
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