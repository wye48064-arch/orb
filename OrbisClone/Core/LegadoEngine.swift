import Foundation

// MARK: - 页面与求值上下文

final class Page {
    let url: String
    let text: String
    let doc: HNode?
    let json: Any?

    init(text: String, url: String) {
        self.text = text
        self.url = url
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var parsed: Any? = nil
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            parsed = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8), options: [.fragmentsAllowed])
        }
        self.json = parsed
        self.doc = parsed == nil ? HTMLLite.parse(text) : nil
    }
}

struct EvalContext {
    var page: Page
    var json: Any?
    var node: HNode?
    var key: String = ""
    var pageNo: Int = 1
}

// MARK: - JSONPath 子集

enum JP {
    enum Seg {
        case key(String)
        case index(Int)
        case all
        case recursive(String)
    }

    static func parse(_ path: String) -> [Seg] {
        var segs: [Seg] = []
        let chars = Array(path)
        var i = 0
        let n = chars.count
        if i < n && chars[i] == "$" { i += 1 }
        while i < n {
            let c = chars[i]
            if c == "." {
                if i + 1 < n && chars[i + 1] == "." {
                    i += 2
                    var key = ""
                    while i < n && chars[i] != "." && chars[i] != "[" && chars[i] != "*" {
                        key.append(chars[i])
                        i += 1
                    }
                    if !key.isEmpty { segs.append(.recursive(key)) }
                } else {
                    i += 1
                    var key = ""
                    while i < n && chars[i] != "." && chars[i] != "[" && chars[i] != "*" {
                        key.append(chars[i])
                        i += 1
                    }
                    if !key.isEmpty { segs.append(.key(key)) }
                }
            } else if c == "*" {
                segs.append(.all)
                i += 1
            } else if c == "[" {
                i += 1
                var inner = ""
                while i < n && chars[i] != "]" {
                    inner.append(chars[i])
                    i += 1
                }
                if i < n { i += 1 }
                let t = inner.trimmingCharacters(in: .whitespaces)
                if t == "*" {
                    segs.append(.all)
                } else if (t.hasPrefix("'") && t.hasSuffix("'")) || (t.hasPrefix("\"") && t.hasSuffix("\"")) {
                    segs.append(.key(String(t.dropFirst().dropLast())))
                } else if let idx = Int(t) {
                    segs.append(.index(idx))
                }
            } else {
                i += 1
            }
        }
        return segs
    }

    static func eval(_ path: String, _ root: Any?) -> Any? {
        guard let root = root else { return nil }
        let segs = parse(path)
        var current: Any? = root
        for seg in segs {
            guard let cur = current else { return nil }
            switch seg {
            case .key(let k):
                if let dict = cur as? [String: Any] {
                    current = dict[k]
                } else if let arr = cur as? [Any] {
                    var found: [Any] = []
                    for item in arr {
                        if let d = item as? [String: Any], let v = d[k] { found.append(v) }
                    }
                    if found.isEmpty { current = nil }
                    else if found.count == 1 { current = found[0] }
                    else { current = found }
                } else {
                    current = nil
                }
            case .index(let idx):
                if let arr = cur as? [Any] {
                    let real = idx < 0 ? arr.count + idx : idx
                    if real >= 0 && real < arr.count { current = arr[real] } else { current = nil }
                } else {
                    current = nil
                }
            case .all:
                if let arr = cur as? [Any] { current = arr } else { current = [cur] }
            case .recursive(let k):
                current = findRecursive(cur, key: k)
            }
        }
        return current
    }

    static func findRecursive(_ node: Any, key: String) -> Any? {
        if let dict = node as? [String: Any] {
            if let v = dict[key] { return v }
            for (_, v) in dict {
                if let found = findRecursive(v, key: key) { return found }
            }
        } else if let arr = node as? [Any] {
            for v in arr {
                if let found = findRecursive(v, key: key) { return found }
            }
        }
        return nil
    }

    static func string(_ v: Any?) -> String {
        guard let v = v else { return "" }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        if let arr = v as? [Any] {
            for item in arr {
                let s = string(item)
                if !s.isEmpty { return s }
            }
            return ""
        }
        if let dict = v as? [String: Any] {
            if let s = dict["name"] as? String { return s }
            if let s = dict["title"] as? String { return s }
            return ""
        }
        return ""
    }
}

// MARK: - Legado 规则引擎

struct LegadoSearchRequest {
    var url: String
    var method: String
    var body: String?
    var headers: [String: String]
}

enum Legado {

    // MARK: 书源解析

    static func str(_ v: Any?) -> String {
        guard let v = v else { return "" }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    static func parseSources(_ data: Data) -> [BookSource] {
        var clean = data
        if clean.count >= 3 {
            let p = [UInt8](clean.prefix(3))
            if p[0] == 0xEF && p[1] == 0xBB && p[2] == 0xBF { clean = clean.dropFirst(3) }
        }
        guard let root = try? JSONSerialization.jsonObject(with: clean, options: [.fragmentsAllowed]) else { return [] }
        var arr: [[String: Any]] = []
        if let list = root as? [[String: Any]] {
            arr = list
        } else if let dict = root as? [String: Any] {
            if let list = dict["bookSources"] as? [[String: Any]] {
                arr = list
            } else if let list = dict["bookSource"] as? [[String: Any]] {
                arr = list
            } else if let list = dict["sources"] as? [[String: Any]] {
                arr = list
            } else if let inner = dict["data"] as? [String: Any], let list = inner["bookSources"] as? [[String: Any]] {
                arr = list
            } else if let list = dict["data"] as? [[String: Any]] {
                arr = list
            } else if dict["bookSourceName"] != nil || dict["bookSourceUrl"] != nil {
                arr = [dict]
            }
        }
        return arr.compactMap { sourceFrom($0) }
    }

    static func sourceFrom(_ d: [String: Any]) -> BookSource? {
        let name = str(d["bookSourceName"])
        let url = str(d["bookSourceUrl"])
        if name.isEmpty && url.isEmpty { return nil }
        var s = BookSource()
        s.name = name.isEmpty ? url : name
        s.url = url
        s.group = str(d["bookSourceGroup"])
        if let e = d["enabled"] as? Bool { s.enabled = e }
        s.searchUrl = str(d["searchUrl"])
        s.header = str(d["header"])
        s.comment = str(d["bookSourceComment"])
        if let r = d["ruleSearch"] as? [String: Any] {
            s.ruleSearch.bookList = str(r["bookList"])
            s.ruleSearch.name = str(r["name"])
            s.ruleSearch.author = str(r["author"])
            s.ruleSearch.intro = str(r["intro"])
            s.ruleSearch.kind = str(r["kind"])
            s.ruleSearch.lastChapter = str(r["lastChapter"])
            s.ruleSearch.coverUrl = str(r["coverUrl"])
            s.ruleSearch.bookUrl = str(r["bookUrl"])
            s.ruleSearch.wordCount = str(r["wordCount"])
        }
        if let r = d["ruleBookInfo"] as? [String: Any] {
            s.ruleBookInfo.name = str(r["name"])
            s.ruleBookInfo.author = str(r["author"])
            s.ruleBookInfo.intro = str(r["intro"])
            s.ruleBookInfo.kind = str(r["kind"])
            s.ruleBookInfo.lastChapter = str(r["lastChapter"])
            s.ruleBookInfo.coverUrl = str(r["coverUrl"])
            s.ruleBookInfo.tocUrl = str(r["tocUrl"])
            s.ruleBookInfo.wordCount = str(r["wordCount"])
        }
        if let r = d["ruleToc"] as? [String: Any] {
            s.ruleToc.chapterList = str(r["chapterList"])
            s.ruleToc.chapterName = str(r["chapterName"])
            s.ruleToc.chapterUrl = str(r["chapterUrl"])
            s.ruleToc.nextTocUrl = str(r["nextTocUrl"])
            s.ruleToc.updateTime = str(r["updateTime"])
        }
        if let r = d["ruleContent"] as? [String: Any] {
            s.ruleContent.content = str(r["content"])
            s.ruleContent.nextContentUrl = str(r["nextContentUrl"])
            s.ruleContent.replaceRegex = str(r["replaceRegex"])
            s.ruleContent.title = str(r["title"])
        }
        s.compatibility = compatibility(of: s)
        return s
    }

    private static func hasJS(_ r: String) -> Bool {
        let t = r.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.hasPrefix("@js:") || t.hasPrefix("<js>") || t.contains("<js>")
    }

    private static func compatibility(of s: BookSource) -> String {
        if s.searchUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "unsupported" }
        if hasJS(s.searchUrl) { return "partial" }
        if hasJS(s.ruleSearch.bookList) || hasJS(s.ruleSearch.name) || hasJS(s.ruleSearch.bookUrl) { return "partial" }
        if hasJS(s.ruleToc.chapterList) || hasJS(s.ruleToc.chapterName) || hasJS(s.ruleContent.content) { return "partial" }
        return "full"
    }

    // MARK: 请求构建

    static func requestHeaders(_ source: BookSource) -> [String: String] {
        var h: [String: String] = [:]
        if let d = source.header.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: d, options: []),
           let dict = obj as? [String: Any] {
            for (k, v) in dict {
                if let s = v as? String { h[k] = s }
                else if let n = v as? NSNumber { h[k] = n.stringValue }
            }
        }
        if h["Referer"] == nil, let u = URL(string: source.url) {
            if let scheme = u.scheme, let host = u.host {
                h["Referer"] = scheme + "://" + host + "/"
            }
        }
        return h
    }

    static func buildSearchRequest(source: BookSource, key: String, pageNo: Int) -> LegadoSearchRequest? {
        let su = source.searchUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if su.isEmpty || su.hasPrefix("@js:") || su.hasPrefix("<js>") { return nil }
        var method = "GET"
        var bodyTpl: String? = nil
        var urlTpl = su

        let parts = HTMLLite.splitTopLevel(su, by: ",")
        if parts.count >= 2 {
            let after = parts[1...].joined(separator: ",").trimmingCharacters(in: .whitespacesAndNewlines)
            if after.hasPrefix("{") {
                urlTpl = parts[0]
                let jsonStr = after.replacingOccurrences(of: "'", with: "\"")
                if let raw = try? JSONSerialization.jsonObject(with: Data(jsonStr.utf8), options: []),
                   let d = raw as? [String: Any] {
                    if let m = d["method"] as? String { method = m.uppercased() }
                    if let b = d["body"] as? String { bodyTpl = b }
                }
            }
        }

        let encodedKey = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
        let urlStr = fillTemplate(urlTpl, key: encodedKey, pageNo: pageNo, json: nil)
        guard let full = absoluteURL(urlStr, base: source.url), URL(string: full) != nil else { return nil }
        var body: String? = nil
        if let bt = bodyTpl {
            body = fillTemplate(bt, key: encodedKey, pageNo: pageNo, json: nil)
        }
        return LegadoSearchRequest(url: full, method: method, body: body, headers: requestHeaders(source))
    }

    static func fillTemplate(_ tpl: String, key: String, pageNo: Int, json: Any?) -> String {
        var s = tpl
        if s.contains("{{key}}") { s = s.replacingOccurrences(of: "{{key}}", with: key) }
        if s.contains("{{page}}") { s = s.replacingOccurrences(of: "{{page}}", with: "\(pageNo)") }
        if s.contains("{{") {
            if let re = try? NSRegularExpression(pattern: "\\{\\{([^{}]+)\\}\\}") {
                let ns = s as NSString
                var result = ""
                var last = 0
                for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                    result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                    let inner = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                    if inner.hasPrefix("$") {
                        result += JP.string(JP.eval(inner, json))
                    } else if inner == "key" {
                        result += key
                    } else if inner == "page" {
                        result += "\(pageNo)"
                    }
                    last = m.range.location + m.range.length
                }
                result += ns.substring(from: last)
                s = result
            }
        }
        return s
    }

    static func absoluteURL(_ s: String, base: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return nil }
        if t.hasPrefix("http://") || t.hasPrefix("https://") { return t }
        if t.hasPrefix("//") { return "https:" + t }
        guard let baseURL = URL(string: base) else { return t }
        if let u = URL(string: t, relativeTo: baseURL) { return u.absoluteURL.absoluteString }
        return nil
    }

    // MARK: 规则求值

    static func evalValueToString(_ v: Any?) -> String {
        guard let v = v else { return "" }
        if let s = v as? String { return s }
        if let nodes = v as? [HNode] {
            for n in nodes {
                let t = n.text
                if !t.isEmpty { return t }
            }
            return ""
        }
        if let arr = v as? [Any] {
            return arr.map { evalValueToString($0) }.filter { !$0.isEmpty }.joined(separator: ",")
        }
        return JP.string(v)
    }

    static func evalString(_ rule: String, ctx: EvalContext) -> String {
        let v = evalValue(rule, ctx: ctx)
        return evalValueToString(v).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func evalList(_ rule: String, ctx: EvalContext) -> [Any] {
        let v = evalValue(rule, ctx: ctx)
        if let nodes = v as? [HNode] { return nodes }
        if let arr = v as? [Any] { return arr }
        if let dict = v as? [String: Any] { return [dict] }
        if let s = v as? String, !s.isEmpty { return [s] }
        return []
    }

    static func evalValue(_ rawRule: String, ctx: EvalContext) -> Any? {
        var rule = rawRule.trimmingCharacters(in: .whitespacesAndNewlines)
        if rule.isEmpty { return nil }

        // 模板替换
        if rule.contains("{{") {
            rule = fillTemplate(rule, key: ctx.key, pageNo: ctx.pageNo, json: ctx.json)
            rule = rule.trimmingCharacters(in: .whitespacesAndNewlines)
            if rule.isEmpty { return nil }
        }

        // && 组合
        let andParts = HTMLLite.splitTopLevel(rule, by: "&&")
        if andParts.count > 1 {
            var out: [Any] = []
            for part in andParts {
                if let v = evalValue(part, ctx: ctx) {
                    if let s = v as? String {
                        if !s.isEmpty { out.append(s) }
                    } else if let arr = v as? [Any] {
                        out.append(contentsOf: arr)
                    } else if let nodes = v as? [HNode] {
                        out.append(contentsOf: nodes)
                    } else {
                        out.append(v)
                    }
                }
            }
            return out.isEmpty ? nil : out
        }

        // || 回退
        let orParts = HTMLLite.splitTopLevel(rule, by: "||")
        if orParts.count > 1 {
            for part in orParts {
                if let v = evalValue(part, ctx: ctx) {
                    let s = evalValueToString(v).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !s.isEmpty { return v }
                }
            }
            return nil
        }

        // ## 正则后处理
        let regexParts = HTMLLite.splitTopLevel(rule, by: "##")
        if regexParts.count >= 2 {
            let base = regexParts[0]
            let pattern = regexParts[1]
            let replacement = regexParts.count > 2 ? regexParts[2] : ""
            let v = evalValue(base, ctx: ctx)
            let s = evalValueToString(v)
            return applyRegex(s, pattern: pattern, replacement: replacement)
        }

        // JS 规则不支持
        if rule.hasPrefix("@js:") || rule.hasPrefix("<js>") || rule.contains("<js>") {
            return nil
        }

        // JSONPath
        if rule.hasPrefix("$") {
            return JP.eval(rule, ctx.json ?? ctx.page.json)
        }
        if rule.hasPrefix("@json:") {
            return JP.eval(String(rule.dropFirst(6)), ctx.json ?? ctx.page.json)
        }

        // JSON 页面里，非 $ 规则视为字面量
        if ctx.page.json != nil && ctx.page.doc == nil {
            return rule
        }

        // XPath
        if rule.hasPrefix("//") || rule.hasPrefix("@xpath:") {
            let xp = rule.hasPrefix("@xpath:") ? String(rule.dropFirst(7)) : rule
            return evalXPath(xp, ctx: ctx)
        }

        guard let root = ctx.node ?? ctx.page.doc else { return nil }

        // 显式 CSS
        if rule.hasPrefix("@css:") {
            let sel = String(rule.dropFirst(5))
            let nodes = HTMLLite.select(root, sel)
            if nodes.isEmpty {
                // 上下文节点自身匹配的情况
                if let comp = HTMLLite.parseCompound(sel), HTMLLite.matchesCompound(root, comp) { return [root] }
                return nil
            }
            return nodes
        }

        // 老式 Jsoup 链
        if rule.contains("@") {
            return evalLegacy(rule, root: root)
        }

        // 默认 CSS 选择器
        let nodes = HTMLLite.select(root, rule)
        if nodes.isEmpty {
            if let comp = HTMLLite.parseCompound(rule), HTMLLite.matchesCompound(root, comp) { return [root] }
            return nil
        }
        return nodes
    }

    static func applyRegex(_ s: String, pattern: String, replacement: String) -> String {
        if pattern.isEmpty { return s }
        guard let re = try? NSRegularExpression(pattern: pattern, options: []) else { return s }
        let range = NSRange(location: 0, length: (s as NSString).length)
        if replacement.isEmpty {
            return re.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: "")
        }
        return re.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: replacement)
    }

    /// ruleContent.replaceRegex：格式 ##pattern##replacement
    static func applyReplaceRegex(_ content: String, rule: String) -> String {
        let t = rule.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return content }
        let parts = HTMLLite.splitTopLevel(t, by: "##")
        if parts.count >= 2 {
            let pat = parts[0].isEmpty ? parts[1] : parts[0]
            let rep = parts.count > 2 ? parts[2] : (parts[0].isEmpty ? "" : parts[1])
            return applyRegex(content, pattern: pat, replacement: rep)
        }
        return content
    }

    // MARK: 老式 Jsoup 链

    static func hasClass(_ node: HNode, _ name: String) -> Bool {
        let cls = (node.attrs["class"] ?? "")
            .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
            .map(String.init)
        return cls.contains(name)
    }

    static func applyIndex(_ arr: [HNode], _ spec: String?) -> [HNode] {
        guard let spec = spec, !spec.isEmpty else { return arr }
        if spec.hasPrefix("!") {
            let skip = Int(spec.dropFirst()) ?? -1
            return arr.enumerated().filter { $0.offset != skip }.map { $0.element }
        }
        if spec.contains(":") {
            let comps = spec.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            let startRaw = comps.first ?? ""
            let endRaw = comps.count > 1 ? comps[1] : ""
            let start = Int(startRaw) ?? 0
            let end = Int(endRaw) ?? arr.count
            let s = max(0, min(arr.count, start < 0 ? arr.count + start : start))
            let e = max(s, min(arr.count, end < 0 ? arr.count + end : end))
            return Array(arr[s..<e])
        }
        var idx = Int(spec) ?? 0
        if idx < 0 { idx = arr.count + idx }
        if idx >= 0 && idx < arr.count { return [arr[idx]] }
        return []
    }

    static func applyNodeStep(_ step: String, nodes: [HNode]) -> [HNode] {
        var s = step
        var indexSpec: String? = nil
        if s.hasSuffix("]"), let lb = s.lastIndex(of: "[") {
            indexSpec = String(s[s.index(after: lb)..<s.index(before: s.endIndex)])
            s = String(s[..<lb])
        }
        var tokens = s.split(separator: ".").map(String.init)
        if indexSpec == nil, tokens.count >= 3, let last = tokens.last, Int(last) != nil {
            indexSpec = last
            tokens.removeLast()
        }
        let kind = tokens.first ?? ""
        let value = tokens.count > 1 ? tokens[1] : ""
        var result: [HNode] = []
        switch kind {
        case "class":
            for n in nodes {
                result.append(contentsOf: n.allDescendants.filter { hasClass($0, value) })
            }
        case "tag":
            for n in nodes {
                result.append(contentsOf: n.allDescendants.filter { $0.tag == value.lowercased() })
            }
        case "id":
            for n in nodes {
                result.append(contentsOf: n.allDescendants.filter { $0.attrs["id"] == value })
            }
        case "children":
            for n in nodes {
                result.append(contentsOf: n.elementChildren)
            }
        case "text":
            if !value.isEmpty {
                result = nodes.filter { $0.text.contains(value) }
            } else {
                result = nodes
            }
        default:
            return nodes
        }
        return applyIndex(result, indexSpec)
    }

    static func evalLegacy(_ rule: String, root: HNode) -> Any? {
        let steps = HTMLLite.splitTopLevel(rule, by: "@")
        var nodes: [HNode] = [root]
        for rawStep in steps {
            let step = rawStep.trimmingCharacters(in: .whitespacesAndNewlines)
            if step.isEmpty { continue }
            if step.hasPrefix("js:") { return nil }
            if step.hasPrefix("css:") {
                let sel = String(step.dropFirst(4))
                var next: [HNode] = []
                for n in nodes {
                    let found = HTMLLite.select(n, sel)
                    if found.isEmpty {
                        if let comp = HTMLLite.parseCompound(sel), HTMLLite.matchesCompound(n, comp) {
                            next.append(n)
                        }
                    } else {
                        next.append(contentsOf: found)
                    }
                }
                nodes = next
                continue
            }
            if step == "text" {
                for n in nodes {
                    let t = n.text
                    if !t.isEmpty { return t }
                }
                return ""
            }
            if step == "ownText" {
                for n in nodes {
                    let t = n.ownText
                    if !t.isEmpty { return t }
                }
                return ""
            }
            if step == "html" { return nodes.first?.innerHTML ?? "" }
            if step == "outerHtml" || step == "all" { return nodes.first?.outerHTML ?? "" }
            if step == "textNodes" {
                return nodes.map { $0.text }.joined()
            }

            let kind = step.split(separator: ".").first.map(String.init) ?? step
            if kind == "class" || kind == "tag" || kind == "id" || kind == "children" || kind == "text" {
                nodes = applyNodeStep(step, nodes: nodes)
                continue
            }

            // 属性提取
            for n in nodes {
                let v = n.attrs[step.lowercased()] ?? ""
                if !v.isEmpty { return v }
            }
            return ""
        }
        if nodes.count == 1 { return nodes[0] }
        return nodes.isEmpty ? nil : nodes
    }

    // MARK: XPath 子集

    static func trimQuotes(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.count >= 2 {
            if (t.hasPrefix("'") && t.hasSuffix("'")) || (t.hasPrefix("\"") && t.hasSuffix("\"")) {
                t = String(t.dropFirst().dropLast())
            }
        }
        return t
    }

    static func matchXPathPreds(_ node: HNode, _ preds: [String]) -> Bool {
        for p in preds {
            let t = p.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { continue }
            if Int(t) != nil { continue }
            if t.hasPrefix("@") {
                if let eq = t.firstIndex(of: "=") {
                    let name = String(t[t.index(after: t.startIndex)..<eq]).trimmingCharacters(in: .whitespaces).lowercased()
                    let val = trimQuotes(String(t[t.index(after: eq)...]))
                    if node.attr(name) != val { return false }
                } else {
                    let name = String(t.dropFirst()).lowercased()
                    if node.attr(name).isEmpty { return false }
                }
            } else if t.hasPrefix("text()") {
                if let eq = t.firstIndex(of: "=") {
                    let val = trimQuotes(String(t[t.index(after: eq)...]))
                    if node.text != val { return false }
                }
            } else if t.hasPrefix("contains(") {
                var inner = String(t.dropFirst("contains(".count))
                if inner.hasSuffix(")") { inner = String(inner.dropLast()) }
                let parts = inner.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false).map { String($0).trimmingCharacters(in: .whitespaces) }
                if parts.count == 2 {
                    let lhs = parts[0]
                    let rhs = trimQuotes(parts[1])
                    if lhs.hasPrefix("@") {
                        if !node.attr(String(lhs.dropFirst()).lowercased()).contains(rhs) { return false }
                    } else if lhs.hasPrefix("text()") {
                        if !node.text.contains(rhs) { return false }
                    }
                }
            }
        }
        return true
    }

    static func evalXPath(_ xp: String, ctx: EvalContext) -> Any? {
        guard let root = ctx.node ?? ctx.page.doc else { return nil }
        var s = xp.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("@xpath:") { s = String(s.dropFirst(7)) }
        let rawSegs = s.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        var descendantsFlag = true
        var current: [HNode] = [root]

        for seg in rawSegs {
            if seg.isEmpty {
                descendantsFlag = true
                continue
            }
            if seg == "text()" {
                let texts = current.map { $0.text }.filter { !$0.isEmpty }
                if texts.isEmpty { return nil }
                return texts.count == 1 ? texts[0] : texts
            }
            if seg.hasPrefix("@") {
                let attrName = String(seg.dropFirst()).lowercased()
                let values = current.map { $0.attr(attrName) }.filter { !$0.isEmpty }
                if values.isEmpty { return nil }
                return values.count == 1 ? values[0] : values
            }
            var tag = seg
            var preds: [String] = []
            if let lb = seg.firstIndex(of: "[") {
                tag = String(seg[..<lb])
                var rest = String(seg[lb...])
                var guardCount = 0
                while guardCount < 20, let l = rest.firstIndex(of: "["), let r = rest.firstIndex(of: "]") {
                    guardCount += 1
                    preds.append(String(rest[rest.index(after: l)..<r]))
                    rest = String(rest[rest.index(after: r)...])
                }
            }
            let tagName = tag.lowercased()
            var collected: [HNode] = []
            for n in current {
                let pool: [HNode] = descendantsFlag ? n.allDescendants : n.elementChildren
                for c in pool where (tagName == "*" || c.tag == tagName) {
                    if matchXPathPreds(c, preds) { collected.append(c) }
                }
            }
            // 位置谓词
            for p in preds {
                let t = p.trimmingCharacters(in: .whitespaces)
                if let k = Int(t) {
                    if k >= 1 && k <= collected.count { collected = [collected[k - 1]] }
                    else { collected = [] }
                }
            }
            current = collected
            descendantsFlag = false
        }
        if current.isEmpty { return nil }
        return current.count == 1 ? current[0] : current
    }
}