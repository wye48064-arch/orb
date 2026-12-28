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
        let name = elementName.lowercased()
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
        let name = elementName.lowercased()
        let t = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        if name == "title" && title.isEmpty && !t.isEmpty { title = t }
        if name == "creator" && creator.isEmpty && !t.isEmpty { creator = t }
        currentText = ""
    }
}

enum EPUBParser {
    static func parse(_ data: Data) -> EPUBResult? {
        let files = MiniZip.unzip(data)
        if files.isEmpty { return nil }

        var opfPath = ""
        if let container = files["META-INF/container.xml"],
           let s = String(data: container, encoding: .utf8) {
            opfPath = firstMatch(s, pattern: "full-path=\"([^\"]+)\"") ?? ""
        }
        if opfPath.isEmpty {
            opfPath = files.keys.first(where: { $0.lowercased().hasSuffix(".opf") }) ?? ""
        }
        guard !opfPath.isEmpty, let opfData = files[opfPath] else { return nil }

        let delegate = OPFDelegate()
        let parser = XMLParser(data: opfData)
        parser.delegate = delegate
        parser.parse()

        let baseDir = (opfPath as NSString).deletingLastPathComponent

        var chapters: [EPUBChapter] = []
        for idref in delegate.spine {
            guard let item = delegate.manifest[idref], let href = item["href"] else { continue }
            let path = joinPath(baseDir, removingFragment(href))
            guard let chData = files[path] else { continue }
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
            coverData = files[path]
        }

        return EPUBResult(title: delegate.title, author: delegate.creator, cover: coverData, chapters: chapters)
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