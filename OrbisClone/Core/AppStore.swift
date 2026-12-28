import Foundation
import SwiftUI
import UIKit

final class AppStore: ObservableObject {
    @Published var state: AppState {
        didSet { scheduleSave() }
    }
    @Published var toast: String?

    let baseDir: URL
    let coversDir: URL
    let booksDir: URL
    let videosDir: URL
    private let storeURL: URL
    private var saveWork: DispatchWorkItem?

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let base = docs.appendingPathComponent("Orbis", isDirectory: true)
        let covers = base.appendingPathComponent("covers", isDirectory: true)
        let books = base.appendingPathComponent("books", isDirectory: true)
        let videos = base.appendingPathComponent("videos", isDirectory: true)
        try? FileManager.default.createDirectory(at: covers, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: books, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: videos, withIntermediateDirectories: true)
        baseDir = base
        coversDir = covers
        booksDir = books
        videosDir = videos
        storeURL = base.appendingPathComponent("store.json")

        var loaded = AppState()
        if let data = try? Data(contentsOf: base.appendingPathComponent("store.json")),
           let decoded = try? JSONDecoder().decode(AppState.self, from: data) {
            loaded = decoded
        }
        state = loaded
        if !state.seeded {
            seedDefaults()
            state.seeded = true
            performSave()
        }
        seedBundledBookSourcesIfNeeded()
    }

    // MARK: - 持久化

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.performSave() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func save() {
        saveWork?.cancel()
        performSave()
    }

    private func performSave() {
        do {
            let data = try JSONEncoder().encode(state)
            try data.write(to: storeURL, options: .atomic)
        } catch {
            toast = "保存失败：\(error.localizedDescription)"
        }
    }

    func showToast(_ msg: String) {
        toast = msg
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { [weak self] in
            if self?.toast == msg { self?.toast = nil }
        }
    }

    // MARK: - 默认预置源

    func seedDefaults() {
        if state.bookSources.isEmpty { state.bookSources = Self.defaultBookSources() }
        if state.audioSources.isEmpty { state.audioSources = Self.defaultAudioSources() }
        if state.videoSources.isEmpty { state.videoSources = Self.defaultVideoSources() }
    }

    static func defaultBookSources() -> [BookSource] {
        var kuwo = BookSource()
        kuwo.id = "book-kuwo"
        kuwo.name = "酷我小说"
        kuwo.url = "https://appi.kuwo.cn"
        kuwo.group = "内置"
        kuwo.enabled = true
        kuwo.kind = "kuwo"
        kuwo.compatibility = "full"
        kuwo.comment = "内置直连书源：搜索、目录、正文可用"

        var gb = BookSource()
        gb.id = "book-gutenberg"
        gb.name = "古登堡公版书"
        gb.url = "https://gutendex.com"
        gb.group = "内置"
        gb.enabled = true
        gb.kind = "gutenberg"
        gb.compatibility = "full"
        gb.comment = "Gutendex 公版书检索，选书后下载 EPUB/TXT 入本地书架（国内网络可能不可达）"
        return [kuwo, gb]
    }

    // MARK: - 内置 Legado 书源（随包附带，已静态检测）

    /// 读取随 App 打包的 builtin_sources.json
    /// 来源：用户提供的 242 条 Legado 书源合集，经静态检测：
    /// 仅保留文本源（bookSourceType=0）、有可用搜索/目录/正文规则、且关键规则不含 JS 的条目。
    static func bundledBookSources() -> [BookSource] {
        guard let url = Bundle.main.url(forResource: "builtin_sources", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        var list = Legado.parseSources(data)
        for i in list.indices {
            let u = list[i].url
            list[i].id = "builtin-" + stableHash(u)
            list[i].kind = "legado"
            if list[i].comment.isEmpty {
                list[i].comment = "内置书源 · 静态检测通过（无 JS 关键规则）"
            }
        }
        return list
    }

    private static func stableHash(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 {
            h ^= UInt64(b)
            h = h &* 0x100000001b3
        }
        return String(h, radix: 16)
    }

    /// 首次启动 / 覆盖升级后，把内置书源合并进现有书源（按 URL 去重，不覆盖已存在条目）
    private func seedBundledBookSourcesIfNeeded() {
        let key = "orbis.builtinBookSources.v1"
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: key) { return }
        let bundled = Self.bundledBookSources()
        guard !bundled.isEmpty else { return }
        let known = Set(state.bookSources.map { $0.url })
        let missing = bundled.filter { !known.contains($0.url) }
        if !missing.isEmpty {
            state.bookSources.append(contentsOf: missing)
            performSave()
        }
        defaults.set(true, forKey: key)
    }

    static func defaultAudioSources() -> [AudioSource] {
        var ne = AudioSource()
        ne.id = "audio-netease"
        ne.name = "网易云音乐"
        ne.kind = "netease"
        ne.enabled = true

        var it = AudioSource()
        it.id = "audio-itunes"
        it.name = "Apple iTunes 试听"
        it.kind = "itunes"
        it.enabled = true

        var gd = AudioSource()
        gd.id = "audio-gd"
        gd.name = "GD 聚合音源"
        gd.kind = "gd"
        gd.enabled = true
        gd.api = "https://music-api.gdstudio.xyz/api.php"
        gd.musicSource = "netease"
        return [ne, it, gd]
    }

    static func defaultVideoSources() -> [VideoSource] {
        let items: [(String, String, String)] = [
            ("豆瓣资源", "https://api.apibdzy.com/api.php/provide/vod", "预置"),
            ("360资源", "https://360zy.com/api.php/provide/vod", "预置"),
            ("非凡资源", "https://api.ffzyapi.com/api.php/provide/vod/from/ffm3u8", "预置"),
            ("红牛资源", "https://www.hongniuzy2.com/api.php/provide/vod", "预置"),
            ("豪华资源", "https://hhzyapi.com/api.php/provide/vod", "预置"),
            ("金鹰资源", "https://jyzyapi.com/provide/vod", "预置")
        ]
        var out: [VideoSource] = []
        for (name, api, group) in items {
            var s = VideoSource()
            s.id = "video-" + name
            s.name = name
            s.api = api
            s.enabled = true
            s.group = group
            out.append(s)
        }
        return out
    }

    // MARK: - 书库：本地导入 / 封面 / 内容

    func book(by id: String) -> Book? {
        state.books.first(where: { $0.id == id })
    }

    func updateBook(_ id: String, _ body: (inout Book) -> Void) {
        guard let i = state.books.firstIndex(where: { $0.id == id }) else { return }
        body(&state.books[i])
    }

    func saveCover(_ data: Data, id: String) -> String? {
        guard let img = UIImage(data: data) else { return nil }
        let jpg = img.resizedForCover().jpegData(compressionQuality: 0.82)
        return writeCoverData(jpg, id: id)
    }

    func writeCoverData(_ data: Data?, id: String) -> String? {
        guard let data = data else { return nil }
        let name = id + ".jpg"
        do {
            try data.write(to: coversDir.appendingPathComponent(name), options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    func coverImage(for book: Book) -> UIImage? {
        if !book.coverFile.isEmpty {
            if let img = UIImage(contentsOfFile: coversDir.appendingPathComponent(book.coverFile).path) {
                return img
            }
        }
        return nil
    }

    func downloadCover(for bookId: String, urlString: String) {
        guard let b = book(by: bookId), b.coverFile.isEmpty else { return }
        guard !urlString.isEmpty, let url = URL(string: urlString) else { return }
        Task {
            guard let (data, _) = try? await URLSession.shared.data(from: url) else { return }
            guard let img = UIImage(data: data) else { return }
            let jpg = img.resizedForCover().jpegData(compressionQuality: 0.82)
            if let name = writeCoverData(jpg, id: bookId), let cur = book(by: bookId), cur.coverFile.isEmpty {
                updateBook(bookId) { $0.coverFile = name }
            }
        }
    }

    func saveLocalChapters(_ chapters: [BookChapter], bookId: String) {
        if let data = try? JSONEncoder().encode(chapters) {
            try? data.write(to: booksDir.appendingPathComponent(bookId + ".json"), options: .atomic)
        }
    }

    func loadBookChapters(_ book: Book) -> [BookChapter] {
        if book.isLocal && !book.contentFile.isEmpty {
            let url = booksDir.appendingPathComponent(book.contentFile)
            if let data = try? Data(contentsOf: url),
               let arr = try? JSONDecoder().decode([BookChapter].self, from: data) {
                return arr
            }
        }
        return book.chapters
    }

    private func deleteBookFiles(_ book: Book) {
        if !book.coverFile.isEmpty {
            try? FileManager.default.removeItem(at: coversDir.appendingPathComponent(book.coverFile))
        }
        if !book.contentFile.isEmpty {
            try? FileManager.default.removeItem(at: booksDir.appendingPathComponent(book.contentFile))
        }
    }

    private func upsertBook(_ book: Book) {
        if let i = state.books.firstIndex(where: { $0.id == book.id }) {
            var nb = book
            nb.chapterIndex = state.books[i].chapterIndex
            nb.progress = state.books[i].progress
            nb.lastReadAt = state.books[i].lastReadAt
            nb.addedAt = state.books[i].addedAt
            state.books[i] = nb
        } else {
            state.books.insert(book, at: 0)
        }
    }

    /// 把 BookService 的结果落入书架：本地书写文件，在线书存目录
    @discardableResult
    func addPreparedBook(_ result: BookAddResult) -> String? {
        switch result {
        case .local(var book, let chapters, let cover):
            if let cover = cover, let f = saveCover(cover, id: book.id) {
                book.coverFile = f
            }
            saveLocalChapters(chapters, bookId: book.id)
            book.contentFile = book.id + ".json"
            book.chapters = chapters.map { BookChapter(index: $0.index, title: $0.title, url: "", content: "") }
            book.addedAt = Date()
            upsertBook(book)
            return book.id
        case .online(var book):
            if book.chapters.isEmpty { return nil }
            book.addedAt = Date()
            upsertBook(book)
            return book.id
        case .failure(let msg):
            showToast(msg)
            return nil
        }
    }

    func removeBooks(at offsets: IndexSet) {
        let ids = offsets.compactMap { state.books.indices.contains($0) ? state.books[$0].id : nil }
        removeBooks(ids: ids)
    }

    func removeBooks(ids: [String]) {
        for id in ids {
            if let b = state.books.first(where: { $0.id == id }) { deleteBookFiles(b) }
        }
        state.books.removeAll { ids.contains($0.id) }
    }

    func saveReadingProgress(bookId: String, chapterIndex: Int, progress: Double) {
        guard let i = state.books.firstIndex(where: { $0.id == bookId }) else { return }
        if state.books[i].chapterIndex == chapterIndex && abs(state.books[i].progress - progress) < 0.004 { return }
        state.books[i].chapterIndex = chapterIndex
        state.books[i].progress = progress
        state.books[i].lastReadAt = Date()
    }

    func decodeText(_ data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        let base = data.startIndex
        // 1. UTF-16 BOM（先判断，避免被 GB18030「成功解码」成乱码）
        if data.count >= 2 {
            let b0 = data[base], b1 = data[base + 1]
            if b0 == 0xFF && b1 == 0xFE, let s = String(data: data, encoding: .utf16LittleEndian) {
                return stripBOM(s)
            }
            if b0 == 0xFE && b1 == 0xFF, let s = String(data: data, encoding: .utf16BigEndian) {
                return stripBOM(s)
            }
        }
        // 2. 去掉 UTF-8 BOM
        var body = data
        if data.count >= 3, data[base] == 0xEF, data[base + 1] == 0xBB, data[base + 2] == 0xBF {
            body = data.subdata(in: (base + 3)..<data.endIndex)
        }
        // 3. UTF-8 → GB18030 → UTF-16 → Latin1
        if let s = String(data: body, encoding: .utf8), !s.contains("\u{FFFD}") { return stripBOM(s) }
        if let s = Net.gbDecode(body), !s.contains("\u{FFFD}") { return stripBOM(s) }
        if let s = String(data: body, encoding: .utf16), !s.contains("\u{FFFD}") { return stripBOM(s) }
        if let s = String(data: body, encoding: .isoLatin1) { return stripBOM(s) }
        return nil
    }

    private func stripBOM(_ s: String) -> String {
        if s.hasPrefix("\u{FEFF}") { return String(s.dropFirst()) }
        return s
    }

    /// 粗略判断是否为二进制文件（PDF、mobi、图片、压缩包等）
    private func looksBinary(_ data: Data) -> Bool {
        let n = min(data.count, 8192)
        guard n > 0 else { return false }
        let base = data.startIndex
        // 带 UTF-16 BOM 的按文本处理
        if n >= 2 {
            let b0 = data[base], b1 = data[base + 1]
            if (b0 == 0xFF && b1 == 0xFE) || (b0 == 0xFE && b1 == 0xFF) { return false }
        }
        // %PDF
        if n >= 4, data[base] == 0x25, data[base + 1] == 0x50, data[base + 2] == 0x44, data[base + 3] == 0x46 {
            return true
        }
        var zeros = 0
        for i in 0..<n where data[base + i] == 0 { zeros += 1 }
        return zeros > max(2, n / 50)
    }

    func importLocalFile(url: URL) -> BookAddResult {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return .failure("读取文件失败：\(error.localizedDescription)")
        }
        if data.isEmpty { return .failure("文件内容为空") }
        let ext = url.pathExtension.lowercased()
        let name = url.deletingPathExtension().lastPathComponent
        if ["pdf", "mobi", "azw", "azw3", "djvu", "doc", "docx", "rtf"].contains(ext) {
            return .failure("暂不支持 .\(ext.uppercased()) 格式，目前仅支持 TXT 与 EPUB")
        }
        let isZip = data.count > 4 && data[data.startIndex] == 0x50 && data[data.startIndex + 1] == 0x4b
        if ext == "epub" || (isZip && ext != "txt") {
            guard let parsed = EPUBParser.parse(data), !parsed.chapters.isEmpty else {
                return .failure("EPUB 解析失败（文件可能加密、损坏或不是标准 EPUB）")
            }
            var book = Book()
            book.id = UUID().uuidString
            book.title = parsed.title.isEmpty ? name : parsed.title
            book.author = parsed.author
            book.format = "epub"
            book.kind = "本地"
            book.sourceName = "本地导入"
            var chapters: [BookChapter] = []
            for (i, ch) in parsed.chapters.enumerated() {
                var c = BookChapter()
                c.index = i
                c.title = ch.title
                c.content = ch.html
                chapters.append(c)
            }
            let result = BookAddResult.local(book, chapters, parsed.cover)
            if let id = addPreparedBook(result) {
                return .local(self.book(by: id) ?? book, chapters, nil)
            }
            return .failure("导入失败")
        }
        if looksBinary(data) {
            return .failure("不是可读取的文本文件（.\(ext.isEmpty ? "无扩展名" : ext)），目前仅支持 TXT 与 EPUB")
        }
        guard let raw = decodeText(data) else { return .failure("文本解码失败（不是有效的 UTF-8 / GBK 文本）") }
        let text = stripBOM(raw)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .failure("文件内容为空") }
        let chapters = TXTParser.split(text)
        var book = Book()
        book.id = UUID().uuidString
        book.title = name
        book.format = "txt"
        book.kind = "本地"
        book.sourceName = "本地导入"
        let result = BookAddResult.local(book, chapters, nil)
        if let id = addPreparedBook(result) {
            return .local(self.book(by: id) ?? book, chapters, nil)
        }
        return .failure("导入失败")
    }

    // MARK: - 书源导入

    @discardableResult
    func importBookSources(_ sources: [BookSource]) -> Int {
        var added = 0
        for var s in sources {
            // 以 URL 作为主键：同名不同 URL 的书源（如多个「笔趣阁」）必须各自保留；
            // 仅当 URL 为空（或非 legado 内置源）时才退回按 name + kind 匹配
            let matchIndex = state.bookSources.firstIndex(where: { existing in
                if existing.id == s.id { return true }
                if !s.url.isEmpty && existing.url == s.url { return true }
                if s.url.isEmpty && existing.name == s.name && existing.kind == s.kind { return true }
                if s.kind != "legado" && existing.name == s.name && existing.kind == s.kind { return true }
                return false
            })
            if let i = matchIndex {
                let keepId = state.bookSources[i].id
                let keepEnabled = state.bookSources[i].enabled
                s.id = keepId
                s.enabled = keepEnabled
                state.bookSources[i] = s
            } else {
                state.bookSources.append(s)
                added += 1
            }
        }
        return added
    }

    func importBookSourcesData(_ data: Data) -> Int {
        let srcs = Legado.parseSources(data)
        if srcs.isEmpty { return 0 }
        let added = importBookSources(srcs)
        return added
    }

    func normalizeRawURL(_ urlString: String) -> String {
        var s = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.contains("github.com") && s.contains("/blob/") {
            s = s.replacingOccurrences(of: "github.com", with: "raw.githubusercontent.com")
            s = s.replacingOccurrences(of: "/blob/", with: "/")
        }
        return s
    }

    func importBookSourcesFromURL(_ urlString: String) async -> Int {
        let s = normalizeRawURL(urlString)
        if s.isEmpty { return 0 }
        guard let res = try? await Net.get(s, timeout: 35) else { return -1 }
        return importBookSourcesData(res.data)
    }

    // MARK: - 音源导入

    func importAudioSourcesData(_ data: Data) -> Int {
        guard let raw = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return 0 }
        var dicts: [[String: Any]] = []
        if let arr = raw as? [[String: Any]] {
            dicts = arr
        } else if let d = raw as? [String: Any] {
            if let arr = d["sources"] as? [[String: Any]] { dicts = arr }
            else { dicts = [d] }
        }
        var count = 0
        for d in dicts {
            var src = AudioSource()
            src.name = Legado.str(d["name"])
            if src.name.isEmpty { src.name = "自定义音源" }
            let kind = Legado.str(d["kind"])
            if kind == "netease" || kind == "itunes" || kind == "gd" {
                src.kind = kind
                src.api = Legado.str(d["api"])
                let ms = Legado.str(d["musicSource"])
                if !ms.isEmpty { src.musicSource = ms }
            } else {
                src.kind = "custom"
                src.searchUrl = Legado.str(d["searchUrl"])
                src.listPath = Legado.str(d["listPath"])
                src.idPath = BookService.firstNonEmpty([Legado.str(d["idPath"]), "$.id"])
                src.namePath = BookService.firstNonEmpty([Legado.str(d["namePath"]), "$.name"])
                src.artistPath = BookService.firstNonEmpty([Legado.str(d["artistPath"]), "$.artist"])
                src.albumPath = BookService.firstNonEmpty([Legado.str(d["albumPath"]), "$.album"])
                src.coverPath = BookService.firstNonEmpty([Legado.str(d["coverPath"]), "$.pic"])
                src.playUrl = Legado.str(d["playUrl"])
                src.lyricUrl = Legado.str(d["lyricUrl"])
                if src.searchUrl.isEmpty || src.playUrl.isEmpty { continue }
            }
            src.id = UUID().uuidString
            src.enabled = true
            if let i = state.audioSources.firstIndex(where: { $0.name == src.name && $0.kind == src.kind }) {
                src.id = state.audioSources[i].id
                state.audioSources[i] = src
            } else {
                state.audioSources.append(src)
            }
            count += 1
        }
        return count
    }

    func importAudioSourcesFromURL(_ urlString: String) async -> Int {
        let s = normalizeRawURL(urlString)
        if s.isEmpty { return -1 }
        guard let res = try? await Net.get(s, timeout: 30) else { return -1 }
        return importAudioSourcesData(res.data)
    }

    // MARK: - 影视源导入

    func importVideoSourcesData(_ data: Data) -> Int {
        let srcs = VideoService.parseSources(data: data)
        if srcs.isEmpty { return 0 }
        return importVideoSources(srcs)
    }

    @discardableResult
    func importVideoSources(_ srcs: [VideoSource]) -> Int {
        var n = 0
        for var s in srcs {
            if let i = state.videoSources.firstIndex(where: { $0.api == s.api }) {
                s.id = state.videoSources[i].id
                s.enabled = state.videoSources[i].enabled
                state.videoSources[i] = s
            } else {
                state.videoSources.append(s)
                n += 1
            }
        }
        return n
    }

    func importVideoSourcesFromURL(_ urlString: String) async -> Int {
        let s = normalizeRawURL(urlString)
        if s.isEmpty { return -1 }
        guard let res = try? await Net.get(s, timeout: 35) else { return -1 }
        return importVideoSourcesData(res.data)
    }

    // MARK: - 音库：最近 / 收藏

    func addRecentSong(_ song: Song) {
        state.recentSongs.removeAll { $0.id == song.id }
        state.recentSongs.insert(song, at: 0)
        if state.recentSongs.count > 30 {
            state.recentSongs = Array(state.recentSongs.prefix(30))
        }
    }

    func isFavorite(_ song: Song) -> Bool {
        state.favorites.contains(where: { $0.id == song.id })
    }

    func toggleFavorite(_ song: Song) {
        if let i = state.favorites.firstIndex(where: { $0.id == song.id }) {
            state.favorites.remove(at: i)
            showToast("已取消收藏")
        } else {
            state.favorites.insert(song, at: 0)
            showToast("已收藏")
        }
    }

    // MARK: - 影库：观看记录

    func videoHistory(sourceId: String, vodId: String) -> VideoHistory? {
        state.videoHistory.first(where: { $0.sourceId == sourceId && $0.vodId == vodId })
    }

    func saveVideoHistory(_ h: VideoHistory) {
        state.videoHistory.removeAll { $0.sourceId == h.sourceId && $0.vodId == h.vodId }
        state.videoHistory.insert(h, at: 0)
        if state.videoHistory.count > 60 {
            state.videoHistory = Array(state.videoHistory.prefix(60))
        }
    }

    func removeVideoHistory(vodId: String, sourceId: String) {
        state.videoHistory.removeAll { $0.vodId == vodId && $0.sourceId == sourceId }
    }

    // MARK: - 影库：影视收藏

    func isVideoFavorite(sourceId: String, vodId: String) -> Bool {
        state.videoFavorites.contains(where: { $0.sourceId == sourceId && $0.vodId == vodId })
    }

    func toggleVideoFavorite(_ fav: VideoFavorite) {
        if state.videoFavorites.contains(where: { $0.sourceId == fav.sourceId && $0.vodId == fav.vodId }) {
            state.videoFavorites.removeAll { $0.sourceId == fav.sourceId && $0.vodId == fav.vodId }
            showToast("已取消影视收藏")
        } else {
            state.videoFavorites.insert(fav, at: 0)
            showToast("已收藏到我的影视")
        }
    }

    func removeVideoFavorite(sourceId: String, vodId: String) {
        state.videoFavorites.removeAll { $0.sourceId == sourceId && $0.vodId == vodId }
    }

    // MARK: - 影库：本地视频 / 相册视频

    func localVideoURL(_ v: LocalVideo) -> URL {
        videosDir.appendingPathComponent(v.fileName)
    }

    func importLocalVideo(from url: URL, origin: String = "files") -> LocalVideo? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return nil }
        var v = LocalVideo()
        v.id = UUID().uuidString
        let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension.lowercased()
        let name = url.deletingPathExtension().lastPathComponent
        v.title = name.isEmpty ? "未命名视频" : name
        v.fileName = v.id + "." + ext
        v.origin = origin
        let dest = videosDir.appendingPathComponent(v.fileName)
        do {
            try fm.copyItem(at: url, to: dest)
            let attrs = try? fm.attributesOfItem(atPath: dest.path)
            v.sizeBytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            v.addedAt = Date()
            state.localVideos.insert(v, at: 0)
            return v
        } catch {
            return nil
        }
    }

    func removeLocalVideo(_ v: LocalVideo) {
        try? FileManager.default.removeItem(at: localVideoURL(v))
        state.localVideos.removeAll { $0.id == v.id }
    }

    // MARK: - 源开关 / 删除

    func setBookSourceEnabled(_ id: String, _ v: Bool) {
        guard let i = state.bookSources.firstIndex(where: { $0.id == id }) else { return }
        state.bookSources[i].enabled = v
    }

    func removeBookSource(_ id: String) {
        state.bookSources.removeAll { $0.id == id }
    }

    func setAudioSourceEnabled(_ id: String, _ v: Bool) {
        guard let i = state.audioSources.firstIndex(where: { $0.id == id }) else { return }
        state.audioSources[i].enabled = v
    }

    func removeAudioSource(_ id: String) {
        state.audioSources.removeAll { $0.id == id }
    }

    func setVideoSourceEnabled(_ id: String, _ v: Bool) {
        guard let i = state.videoSources.firstIndex(where: { $0.id == id }) else { return }
        state.videoSources[i].enabled = v
    }

    func removeVideoSource(_ id: String) {
        state.videoSources.removeAll { $0.id == id }
    }

    func restoreDefaultBookSources() {
        let builtins = Self.defaultBookSources() + Self.bundledBookSources()
        for s in builtins where !state.bookSources.contains(where: { $0.id == s.id || ($0.url == s.url && !s.url.isEmpty) }) {
            state.bookSources.append(s)
        }
    }

    func restoreDefaultAudioSources() {
        for s in Self.defaultAudioSources() where !state.audioSources.contains(where: { $0.id == s.id || ($0.name == s.name && $0.kind == s.kind) }) {
            state.audioSources.append(s)
        }
    }

    func restoreDefaultVideoSources() {
        for s in Self.defaultVideoSources() where !state.videoSources.contains(where: { $0.id == s.id || $0.api == s.api }) {
            state.videoSources.append(s)
        }
    }

    func addVideoSource(name: String, api: String) {
        var s = VideoSource()
        s.id = UUID().uuidString
        s.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "自定义片源" : name.trimmingCharacters(in: .whitespacesAndNewlines)
        s.api = api.trimmingCharacters(in: .whitespacesAndNewlines)
        s.enabled = true
        s.group = "手动"
        if !s.api.isEmpty { state.videoSources.append(s) }
    }

    // MARK: - 备份 / 恢复 / 清空

    func exportBackupData() -> Data? {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        return try? enc.encode(state)
    }

    @discardableResult
    func importBackup(_ data: Data) -> Bool {
        guard let s = try? JSONDecoder().decode(AppState.self, from: data) else { return false }
        state = s
        if !state.seeded {
            seedDefaults()
            state.seeded = true
        }
        save()
        return true
    }

    func clearAllData() {
        for b in state.books { deleteBookFiles(b) }
        for v in state.localVideos { try? FileManager.default.removeItem(at: localVideoURL(v)) }
        state = AppState()
        seedDefaults()
        state.seeded = true
        UserDefaults.standard.set(false, forKey: "orbis.builtinBookSources.v1")
        seedBundledBookSourcesIfNeeded()
        save()
    }
}