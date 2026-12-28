import Foundation

enum BookAddResult {
    case local(Book, [BookChapter], Data?)
    case online(Book)
    case failure(String)
}

enum BookService {

    static func search(source: BookSource, key: String) async -> [OnlineBook] {
        switch source.kind {
        case "kuwo":
            return await KuwoService.search(source: source, key: key)
        case "gutenberg":
            return await GutenbergService.search(source: source, key: key)
        default:
            return await legadoSearch(source: source, key: key)
        }
    }

    static func searchAll(sources: [BookSource], key: String) async -> [OnlineBook] {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.isEmpty { return [] }
        let enabled = sources.filter { $0.enabled }
        return await withTaskGroup(of: [OnlineBook].self) { group in
            for s in enabled {
                group.addTask { await search(source: s, key: k) }
            }
            var out: [OnlineBook] = []
            for await arr in group { out.append(contentsOf: arr) }
            return out
        }
    }

    /// 准备加入书架：在线源抓取详情与目录；公版源下载 EPUB/TXT 并解析为本地书
    static func prepareForShelf(source: BookSource, online: OnlineBook) async -> BookAddResult {
        switch source.kind {
        case "kuwo":
            return await KuwoService.fetchDetail(source: source, online: online)
        case "gutenberg":
            return await GutenbergService.fetchDetail(source: source, online: online)
        default:
            return await legadoDetail(source: source, online: online)
        }
    }

    static func fetchContent(source: BookSource, chapterUrl: String) async throws -> String {
        if source.kind == "kuwo" {
            return try await KuwoService.fetchContent(chapterUrl: chapterUrl)
        }
        return try await legadoContent(source: source, chapterUrl: chapterUrl)
    }

    static func firstNonEmpty(_ arr: [String]) -> String {
        for s in arr {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { return t }
        }
        return ""
    }

    // MARK: - Legado 规则书源

    static func legadoSearch(source: BookSource, key: String) async -> [OnlineBook] {
        guard let req = Legado.buildSearchRequest(source: source, key: key, pageNo: 1) else { return [] }
        do {
            let res = try await Net.request(req.url, method: req.method, body: req.body, headers: req.headers, timeout: 20)
            let pg = Page(text: res.text, url: res.finalURL?.absoluteString ?? req.url)
            let baseCtx = EvalContext(page: pg, json: pg.json, node: pg.doc, key: key, pageNo: 1)
            let items = Legado.evalList(source.ruleSearch.bookList, ctx: baseCtx)
            var out: [OnlineBook] = []
            for item in items {
                let ctx: EvalContext
                if let node = item as? HNode {
                    ctx = EvalContext(page: pg, json: nil, node: node, key: key, pageNo: 1)
                } else {
                    ctx = EvalContext(page: pg, json: item, node: nil, key: key, pageNo: 1)
                }
                let name = Legado.evalString(source.ruleSearch.name, ctx: ctx)
                if name.isEmpty { continue }
                let rawURL = Legado.evalString(source.ruleSearch.bookUrl, ctx: ctx)
                let bookURL = Legado.absoluteURL(rawURL, base: pg.url) ?? rawURL
                if bookURL.isEmpty { continue }
                var o = OnlineBook()
                o.title = name
                o.author = Legado.evalString(source.ruleSearch.author, ctx: ctx)
                o.intro = Legado.evalString(source.ruleSearch.intro, ctx: ctx)
                o.kind = Legado.evalString(source.ruleSearch.kind, ctx: ctx)
                o.lastChapter = Legado.evalString(source.ruleSearch.lastChapter, ctx: ctx)
                let coverRaw = Legado.evalString(source.ruleSearch.coverUrl, ctx: ctx)
                o.cover = Legado.absoluteURL(coverRaw, base: pg.url) ?? coverRaw
                o.bookUrl = bookURL
                o.sourceId = source.id
                o.sourceName = source.name
                out.append(o)
                if out.count >= 60 { break }
            }
            return out
        } catch {
            return []
        }
    }

    static func legadoDetail(source: BookSource, online: OnlineBook) async -> BookAddResult {
        do {
            let res = try await Net.get(online.bookUrl, headers: Legado.requestHeaders(source), timeout: 20)
            let pg = Page(text: res.text, url: res.finalURL?.absoluteString ?? online.bookUrl)
            let ctx = EvalContext(page: pg, json: pg.json, node: pg.doc)

            var book = Book()
            book.title = firstNonEmpty([Legado.evalString(source.ruleBookInfo.name, ctx: ctx), online.title])
            book.author = firstNonEmpty([Legado.evalString(source.ruleBookInfo.author, ctx: ctx), online.author])
            book.intro = firstNonEmpty([Legado.evalString(source.ruleBookInfo.intro, ctx: ctx), online.intro])
            book.kind = firstNonEmpty([Legado.evalString(source.ruleBookInfo.kind, ctx: ctx), online.kind])
            let coverRaw = firstNonEmpty([Legado.evalString(source.ruleBookInfo.coverUrl, ctx: ctx), online.cover])
            book.coverURL = Legado.absoluteURL(coverRaw, base: pg.url) ?? coverRaw
            book.format = "legado"
            book.sourceId = source.id
            book.sourceName = source.name
            book.sourceBookUrl = online.bookUrl

            let tocRule = Legado.evalString(source.ruleBookInfo.tocUrl, ctx: ctx)
            let tocURL = tocRule.isEmpty ? pg.url : (Legado.absoluteURL(tocRule, base: pg.url) ?? pg.url)
            book.tocURL = tocURL

            var chapters: [BookChapter] = []
            var nextToc: String? = tocURL
            var guardCount = 0
            var visited = Set<String>()
            while let cur = nextToc, !cur.isEmpty, guardCount < 8, !visited.contains(cur) {
                guardCount += 1
                visited.insert(cur)
                let tr = try await Net.get(cur, headers: Legado.requestHeaders(source), timeout: 20)
                let tpg = Page(text: tr.text, url: tr.finalURL?.absoluteString ?? cur)
                let tctx = EvalContext(page: tpg, json: tpg.json, node: tpg.doc)
                let items = Legado.evalList(source.ruleToc.chapterList, ctx: tctx)
                for item in items {
                    let ictx: EvalContext
                    if let node = item as? HNode {
                        ictx = EvalContext(page: tpg, json: nil, node: node)
                    } else {
                        ictx = EvalContext(page: tpg, json: item, node: nil)
                    }
                    let title = Legado.evalString(source.ruleToc.chapterName, ctx: ictx)
                    let raw = Legado.evalString(source.ruleToc.chapterUrl, ctx: ictx)
                    let abs = Legado.absoluteURL(raw, base: tpg.url) ?? raw
                    if title.isEmpty || abs.isEmpty { continue }
                    var c = BookChapter()
                    c.index = chapters.count
                    c.title = title
                    c.url = abs
                    chapters.append(c)
                    if chapters.count > 5000 { break }
                }
                var nt = Legado.evalString(source.ruleToc.nextTocUrl, ctx: tctx)
                if !nt.isEmpty { nt = Legado.absoluteURL(nt, base: tpg.url) ?? "" }
                nextToc = nt.isEmpty ? nil : nt
            }
            if chapters.isEmpty { return .failure("目录为空（书源可能已失效或需要 JS 规则）") }
            book.chapters = chapters
            return .online(book)
        } catch {
            return .failure("获取详情失败：\(error.localizedDescription)")
        }
    }

    static func legadoContent(source: BookSource, chapterUrl: String) async throws -> String {
        var parts: [String] = []
        var next: String? = chapterUrl
        var guardCount = 0
        var visited = Set<String>()
        while let cur = next, !cur.isEmpty, guardCount < 4, !visited.contains(cur) {
            guardCount += 1
            visited.insert(cur)
            let res = try await Net.get(cur, headers: Legado.requestHeaders(source), timeout: 20)
            let pg = Page(text: res.text, url: res.finalURL?.absoluteString ?? cur)
            let ctx = EvalContext(page: pg, json: pg.json, node: pg.doc)
            let raw = Legado.evalString(source.ruleContent.content, ctx: ctx)
            var piece: String
            if raw.contains("<") {
                piece = Net.stripTags(raw)
            } else {
                piece = Net.cleanParagraphs(HTMLLite.decodeEntities(raw))
            }
            if !source.ruleContent.replaceRegex.isEmpty {
                piece = Legado.applyReplaceRegex(piece, rule: source.ruleContent.replaceRegex)
            }
            if !piece.isEmpty { parts.append(piece) }
            var nt = Legado.evalString(source.ruleContent.nextContentUrl, ctx: ctx)
            if !nt.isEmpty { nt = Legado.absoluteURL(nt, base: pg.url) ?? "" }
            next = nt.isEmpty ? nil : nt
        }
        let text = parts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { throw NetError.message("正文为空（书源规则不兼容或章节需要登录）") }
        return text
    }
}

// MARK: - 酷我小说 API（内置书源）

enum KuwoService {
    static let headers = ["Referer": "https://appi.kuwo.cn/", "User-Agent": Net.ua]

    static func search(source: BookSource, key: String) async -> [OnlineBook] {
        let enc = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
        let url = "https://appi.kuwo.cn/novels/api/book/search?keyword=\(enc)&pi=1&ps=30"
        guard let res = try? await Net.get(url, headers: headers, timeout: 20),
              let raw = try? JSONSerialization.jsonObject(with: res.data, options: []),
              let root = raw as? [String: Any],
              let arr = root["data"] as? [[String: Any]] else { return [] }
        var out: [OnlineBook] = []
        for it in arr {
            var o = OnlineBook()
            o.title = Legado.str(it["title"])
            o.author = Legado.str(it["author_name"])
            o.intro = Legado.str(it["intro"])
            let cat = Legado.str(it["category_name"])
            let status = Legado.str(it["status"])
            let statusText = status == "50" ? "完结" : (status == "30" ? "连载" : "")
            o.kind = [cat, statusText].filter { !$0.isEmpty }.joined(separator: " · ")
            o.cover = Legado.str(it["cover_url"])
            o.bookUrl = Legado.str(it["book_id"])
            o.sourceId = source.id
            o.sourceName = source.name
            if !o.title.isEmpty && !o.bookUrl.isEmpty { out.append(o) }
        }
        return out
    }

    static func fetchDetail(source: BookSource, online: OnlineBook) async -> BookAddResult {
        let bid = online.bookUrl
        let tocURL = "https://appi.kuwo.cn/novels/api/book/\(bid)/chapters?paging=0"
        guard let res = try? await Net.get(tocURL, headers: headers, timeout: 25),
              let raw = try? JSONSerialization.jsonObject(with: res.data, options: []),
              let root = raw as? [String: Any],
              let arr = root["data"] as? [[String: Any]] else {
            return .failure("获取目录失败，请稍后重试")
        }
        var chapters: [BookChapter] = []
        for (i, it) in arr.enumerated() {
            let cid = Legado.str(it["chapter_id"])
            if cid.isEmpty { continue }
            var c = BookChapter()
            c.index = chapters.count
            c.title = Legado.str(it["chapter_title"])
            c.url = "https://appi.kuwo.cn/novels/api/book/\(bid)/chapters/\(cid)"
            chapters.append(c)
            if chapters.count > 5000 { break }
        }
        if chapters.isEmpty { return .failure("目录为空") }
        var book = Book()
        book.title = online.title
        book.author = online.author
        book.intro = online.intro
        book.kind = online.kind
        book.coverURL = online.cover
        book.format = "kuwo"
        book.sourceId = source.id
        book.sourceName = source.name
        book.sourceBookUrl = bid
        book.tocURL = tocURL
        book.chapters = chapters
        return .online(book)
    }

    static func fetchContent(chapterUrl: String) async throws -> String {
        let res = try await Net.get(chapterUrl, headers: headers, timeout: 25)
        guard let raw = try? JSONSerialization.jsonObject(with: res.data, options: []),
              let root = raw as? [String: Any],
              let data = root["data"] as? [String: Any] else {
            throw NetError.message("章节内容解析失败")
        }
        let content = Legado.str(data["content"])
        if content.isEmpty { throw NetError.message("章节内容为空（可能需要付费）") }
        return Net.cleanParagraphs(content)
    }
}

// MARK: - 古登堡公版书（Gutendex）

enum GutenbergService {
    static func search(source: BookSource, key: String) async -> [OnlineBook] {
        let enc = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
        let url = "https://gutendex.com/books?search=\(enc)"
        guard let res = try? await Net.get(url, timeout: 25),
              let raw = try? JSONSerialization.jsonObject(with: res.data, options: []),
              let root = raw as? [String: Any],
              let arr = root["results"] as? [[String: Any]] else { return [] }
        var out: [OnlineBook] = []
        for it in arr {
            var o = OnlineBook()
            o.title = Legado.str(it["title"])
            if let authors = it["authors"] as? [[String: Any]], let a = authors.first {
                o.author = Legado.str(a["name"])
            }
            if let langs = it["languages"] as? [String] {
                o.kind = "公版 · " + langs.joined(separator: "/")
            }
            if let formats = it["formats"] as? [String: Any] {
                let epub = Legado.str(formats["application/epub+zip"])
                let txt = Legado.str(formats["text/plain; charset=utf-8"])
                o.bookUrl = epub.isEmpty ? txt : epub
                o.cover = Legado.str(formats["image/jpeg"])
            }
            o.sourceId = source.id
            o.sourceName = source.name
            if !o.bookUrl.isEmpty && !o.title.isEmpty { out.append(o) }
        }
        return out
    }

    static func fetchDetail(source: BookSource, online: OnlineBook) async -> BookAddResult {
        let url = online.bookUrl
        guard let res = try? await Net.get(url, timeout: 45) else {
            return .failure("下载失败：当前网络可能无法访问 gutendex / gutenberg.org")
        }
        let isZip = res.data.count > 4 && res.data[0] == 0x50 && res.data[1] == 0x4b
        if url.lowercased().contains(".epub") || isZip {
            if let parsed = EPUBParser.parse(res.data), !parsed.chapters.isEmpty {
                var book = Book()
                book.title = parsed.title.isEmpty ? online.title : parsed.title
                book.author = parsed.author.isEmpty ? online.author : parsed.author
                book.intro = online.intro
                book.kind = online.kind
                book.coverURL = online.cover
                book.format = "epub"
                book.sourceId = source.id
                book.sourceName = source.name
                book.sourceBookUrl = online.bookUrl
                var chapters: [BookChapter] = []
                for (i, ch) in parsed.chapters.enumerated() {
                    var c = BookChapter()
                    c.index = i
                    c.title = ch.title
                    c.content = ch.html
                    chapters.append(c)
                }
                return .local(book, chapters, parsed.cover)
            }
        }
        let text = res.text
        if text.count < 200 { return .failure("书籍内容为空或格式不支持") }
        let chapters = TXTParser.split(text)
        var book = Book()
        book.title = online.title
        book.author = online.author
        book.intro = online.intro
        book.kind = online.kind
        book.coverURL = online.cover
        book.format = "txt"
        book.sourceId = source.id
        book.sourceName = source.name
        book.sourceBookUrl = online.bookUrl
        return .local(book, chapters, nil)
    }
}