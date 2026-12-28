import Foundation

struct EPUBChapter {
    var title: String
    var html: String
}

struct EPUBResult {
    var title: String
    var author: String
    var cover: Data?
    var chapters: [EPUBChapter]
}

final class OPFDelegate: NSObject, XMLParserDelegate {
    var manifest: [String: [String: String]] = [:]
    var spine: [String] = []
    var title: String = ""
    var creator: String = ""
    var coverId: String = ""
    private var currentText: String = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = normalize(elementName)
        if name == "item" {
            let id = attributeDict["id"] ?? ""
            manifest[id] = [
                "href": attributeDict["href"] ?? "",
                "media-type": attributeDict["media-type"] ?? "",
                "properties": attributeDict["properties"] ?? ""
            ]
        } else if name == "itemref" {
            if let idref = attributeDict["idref"] { spine.append(idref) }
        } else if name == "meta" {
            if (attributeDict["name"] ?? "").lowercased() == "cover" {
                coverId = attributeDict["content"] ?? ""
            }
        }
        currentText = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = normalize(elementName)
        let t = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        if name == "title" && title.isEmpty && !t.isEmpty { title = t }
        if name == "creator" && creator.isEmpty && !t.isEmpty { creator = t }
        currentText = ""
    }

    /// 去掉命名空间前缀（如 opf:item → item）并转小写
    private func normalize(_ elementName: String) -> String {
        let lower = elementName.lowercased()
        if let i = lower.lastIndex(of: ":") { return String(lower[lower.index(after: i)...]) }
        return lower
    }
}

enum EPUBParser {
    static func parse(_ data: Data) -> EPUBResult? {
        let files = MiniZip.unzip(data)
        if files.isEmpty { return nil }

        var opfPath = ""
        if let container = lookup(files, "META-INF/container.xml"),
           let s = String(data: container, encoding: .utf8) {
            opfPath = firstMatch(s, pattern: "full-path=\"([^\"]+)\"") ?? ""
        }
        if opfPath.isEmpty || lookup(files, opfPath) == nil {
            opfPath = files.keys.first(where: { $0.lowercased().hasSuffix(".opf") }) ?? ""
        }
        guard !opfPath.isEmpty, let opfData = lookup(files, opfPath) else { return nil }

        let delegate = OPFDelegate()
        let parser = XMLParser(data: opfData)
        parser.delegate = delegate
        parser.parse()

        let baseDir = (opfPath as NSString).deletingLastPathComponent

        func chapterFrom(_ chData: Data) -> EPUBChapter? {
            let s = Net.decode(data: chData)
            var body = extractBody(s)
            if body.isEmpty { body = s }
            let html = sanitizeBody(body)
            if html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
            var title = extractTitle(s)
            if title.isEmpty { title = "第 ? 章" }
            if title.count > 60 { title = String(title.prefix(60)) }
            return EPUBChapter(title: title, html: html)
        }

        var chapters: [EPUBChapter] = []
        for idref in delegate.spine {
            guard let item = delegate.manifest[idref], let href = item["href"] else { continue }
            let path = joinPath(baseDir, removingFragment(href))
            guard let chData = lookup(files, path) else { continue }
            let s = Net.decode(data: chData)
            var body = extractBody(s)
            if body.isEmpty { body = s }
            let html = sanitizeBody(body)
            if html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            var title = extractTitle(s)
            if title.isEmpty { title = "第 \(chapters.count + 1) 章" }
            if title.count > 60 { title = String(title.prefix(60)) }
            chapters.append(EPUBChapter(title: title, html: html))
        }
        // spine 为空或无有效章节时，回退到 manifest 里的所有 html/xhtml 条目
        if chapters.isEmpty {
            let htmlHrefs: [String] = delegate.manifest.values.compactMap { item -> String? in
                let mt = (item["media-type"] ?? "").lowercased()
                guard mt.contains("html") || mt.contains("xml") else { return nil }
                let href = item["href"] ?? ""
                return href.isEmpty ? nil : href
            }.sorted()
            for href in htmlHrefs {
                let path = joinPath(baseDir, removingFragment(href))
                guard let chData = lookup(files, path), let ch = chapterFrom(chData) else { continue }
                var ch2 = ch
                if ch2.title.isEmpty { ch2.title = "第 \(chapters.count + 1) 章" }
                chapters.append(ch2)
            }
        }
        // 最后兜底：把 zip 里的 xhtml/html 文件按路径排序全部当章节
        if chapters.isEmpty {
            let keys = files.keys.filter {
                let l = $0.lowercased()
                return l.hasSuffix(".xhtml") || l.hasSuffix(".html") || l.hasSuffix(".htm")
            }.sorted()
            for k in keys {
                guard let chData = files[k], let ch = chapterFrom(chData) else { continue }
                var ch2 = ch
                if ch2.title.isEmpty || ch2.title == "第 ? 章" { ch2.title = "第 \(chapters.count + 1) 章" }
                chapters.append(ch2)
            }
        }
        if chapters.isEmpty { return nil }

        var coverData: Data? = nil
        var coverHref = ""
        if !delegate.coverId.isEmpty, let item = delegate.manifest[delegate.coverId] {
            coverHref = item["href"] ?? ""
        }
        if coverHref.isEmpty {
            for (_, item) in delegate.manifest where (item["properties"] ?? "").contains("cover-image") {
                coverHref = item["href"] ?? ""
                break
            }
        }
        if coverHref.isEmpty {
            for (_, item) in delegate.manifest {
                let mt = item["media-type"] ?? ""
                if mt.hasPrefix("image/") {
                    coverHref = item["href"] ?? ""
                    break
                }
            }
        }
        if !coverHref.isEmpty {
            let path = joinPath(baseDir, coverHref)
            coverData = lookup(files, path)
        }

        return EPUBResult(title: delegate.title, author: delegate.creator, cover: coverData, chapters: chapters)
    }

    /// 大小写不敏感地查找 zip 内文件：先精确匹配 → 忽略大小写 → 按文件名匹配
    static func lookup(_ files: [String: Data], _ path: String) -> Data? {
        if let d = files[path] { return d }
        let lowered = path.lowercased()
        if let hit = files.first(where: { $0.key.lowercased() == lowered }) { return hit.value }
        let base = lowered.split(separator: "/").last.map(String.init) ?? lowered
        if let hit = files.first(where: {
            let k = $0.key.lowercased().split(separator: "/").last.map(String.init) ?? ""
            return k == base
        }) { return hit.value }
        return nil
    }

    static func joinPath(_ base: String, _ href: String) -> String {
        let decoded = (href.removingPercentEncoding ?? href).replacingOccurrences(of: "\\", with: "/")
        var comps: [String] = []
        if !decoded.hasPrefix("/") {
            comps = base.split(separator: "/").map(String.init)
        }
        for part in decoded.split(separator: "/").map(String.init) {
            if part == "." || part.isEmpty { continue }
            if part == ".." {
                if !comps.isEmpty { comps.removeLast() }
                continue
            }
            comps.append(part)
        }
        return comps.joined(separator: "/")
    }

    static func removingFragment(_ s: String) -> String {
        if let i = s.firstIndex(of: "#") { return String(s[..<i]) }
        return s
    }

    static func firstMatch(_ s: String, pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    static func extractBody(_ s: String) -> String {
        if let m = firstMatch(s, pattern: "<body[^>]*>([\\s\\S]*?)</body>") { return m }
        return s
    }

    static func extractTitle(_ s: String) -> String {
        var t = firstMatch(s, pattern: "<h[1-3][^>]*>([\\s\\S]*?)</h[1-3]>") ?? ""
        if t.isEmpty { t = firstMatch(s, pattern: "<title[^>]*>([\\s\\S]*?)</title>") ?? "" }
        t = Net.stripTags(t)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func sanitizeBody(_ body: String) -> String {
        var s = body
        s = s.replacingOccurrences(of: "(?is)<(script|style|iframe|svg|noscript|head)[^>]*>[\\s\\S]*?</\\1>", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?is)<img[^>]*>", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?is)<(?!/?(p|br|h[1-6]|div|span|b|i|em|strong|u|blockquote|ul|ol|li|hr|ruby|rt|rp|sub|sup|a|table|tr|td|th|tbody|thead|pre|code)\\b)[^>]*>", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)\\son\\w+\\s*=\\s*(\"[^\"]*\"|'[^']*')", with: "", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - TXT 分章

enum TXTParser {
    static func split(_ text: String) -> [BookChapter] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let pattern = "(?m)^[ \\t]*(第[0-9零一二三四五六七八九十百千万两〇]{1,12}[章节回卷集部篇][^\\n]{0,30}|Chapter\\s+\\d+[^\\n]{0,40})\\s*$"
        guard let re = try? NSRegularExpression(pattern: pattern, options: []) else {
            return [BookChapter(index: 0, title: "全文", url: "", content: Net.cleanParagraphs(normalized))]
        }
        let ns = normalized as NSString
        let matches = re.matches(in: normalized, range: NSRange(location: 0, length: ns.length))
        if matches.isEmpty {
            return [BookChapter(index: 0, title: "全文", url: "", content: Net.cleanParagraphs(normalized))]
        }
        var chapters: [BookChapter] = []
        let firstLoc = matches[0].range.location
        if firstLoc > 300 {
            let pre = ns.substring(with: NSRange(location: 0, length: firstLoc)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !pre.isEmpty {
                var c = BookChapter()
                c.index = chapters.count
                c.title = "前言"
                c.content = Net.cleanParagraphs(pre)
                chapters.append(c)
            }
        }
        for (i, m) in matches.enumerated() {
            let title = ns.substring(with: m.range).trimmingCharacters(in: .whitespacesAndNewlines)
            let start = m.range.location + m.range.length
            let end = i + 1 < matches.count ? matches[i + 1].range.location : ns.length
            let len = max(0, end - start)
            let body = ns.substring(with: NSRange(location: start, length: len)).trimmingCharacters(in: .whitespacesAndNewlines)
            var c = BookChapter()
            c.index = chapters.count
            c.title = title
            c.content = Net.cleanParagraphs(body)
            chapters.append(c)
        }
        return chapters
    }
}