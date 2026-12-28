import Foundation

/// 轻量 HTML DOM 节点
final class HNode {
    var tag: String
    var attrs: [String: String]
    var children: [HNode]
    weak var parent: HNode?
    var textValue: String?

    init(tag: String, attrs: [String: String] = [:], text: String? = nil) {
        self.tag = tag
        self.attrs = attrs
        self.children = []
        self.textValue = text
    }

    var isText: Bool { tag == "#text" }

    /// 所有后代文本，折叠空白
    var text: String {
        if isText { return textValue ?? "" }
        let raw = collectText()
        return raw.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func collectText() -> String {
        var out = ""
        for c in children {
            if c.isText { out += c.textValue ?? "" }
            else { out += c.collectText() }
        }
        return out
    }

    var ownText: String {
        if isText { return (textValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        var out = ""
        for c in children where c.isText {
            out += (c.textValue ?? "") + " "
        }
        return out.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var outerHTML: String {
        if isText { return textValue ?? "" }
        var s = "<" + tag
        for (k, v) in attrs { s += " " + k + "=\"" + v + "\"" }
        if HTMLLite.voidTags.contains(tag) { return s + ">" }
        s += ">"
        for c in children { s += c.outerHTML }
        s += "</" + tag + ">"
        return s
    }

    var html: String { outerHTML }
    var innerHTML: String { children.map { $0.outerHTML }.joined() }

    func attr(_ name: String) -> String {
        attrs[name.lowercased()] ?? ""
    }

    var elementChildren: [HNode] { children.filter { !$0.isText } }

    var allDescendants: [HNode] {
        var out: [HNode] = []
        for c in children {
            if c.isText { continue }
            out.append(c)
            out.append(contentsOf: c.allDescendants)
        }
        return out
    }

    var previousElementSibling: HNode? {
        guard let p = parent, let i = p.children.firstIndex(where: { $0 === self }) else { return nil }
        var j = i - 1
        while j >= 0 {
            if !p.children[j].isText { return p.children[j] }
            j -= 1
        }
        return nil
    }

    var childIndexAmongElements: Int? {
        guard let p = parent else { return nil }
        var idx = 0
        for c in p.children {
            if c === self { return idx }
            if !c.isText { idx += 1 }
        }
        return nil
    }
}

/// HTML 解析 + CSS 选择器（供 Legado 书源规则使用）
enum HTMLLite {
    static let voidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"
    ]

    // MARK: - 解析

    static func parse(_ html: String) -> HNode {
        let root = HNode(tag: "#root")
        var stack: [HNode] = [root]
        let chars = Array(html)
        let n = chars.count
        var i = 0
        var textBuf = ""

        func flushText() {
            if textBuf.isEmpty { return }
            let decoded = decodeEntities(textBuf)
            let node = HNode(tag: "#text", text: decoded)
            node.parent = stack.last
            stack.last?.children.append(node)
            textBuf.removeAll()
        }

        func matchesCI(_ start: Int, _ target: String) -> Bool {
            return HTMLLite.matchesCIFrom(chars, start, target)
        }

        while i < n {
            let c = chars[i]
            if c != "<" {
                textBuf.append(c)
                i += 1
                continue
            }
            if matchesCI(i, "<!--") {
                flushText()
                var j = i + 4
                while j + 2 < n {
                    if chars[j] == "-" && chars[j + 1] == "-" && chars[j + 2] == ">" { break }
                    j += 1
                }
                i = min(j + 3, n)
                continue
            }
            if matchesCI(i, "<!") || matchesCI(i, "<?") {
                flushText()
                var j = i + 2
                while j < n && chars[j] != ">" { j += 1 }
                i = min(j + 1, n)
                continue
            }
            if i + 1 < n && chars[i + 1] == "/" {
                flushText()
                var j = i + 2
                var name = ""
                while j < n && (chars[j].isLetter || chars[j].isNumber || chars[j] == "-" || chars[j] == ":" || chars[j] == "_") {
                    name.append(chars[j])
                    j += 1
                }
                while j < n && chars[j] != ">" { j += 1 }
                let lname = name.lowercased()
                if let idx = stack.lastIndex(where: { $0.tag == lname }), idx > 0 {
                    stack.removeSubrange(idx..<stack.count)
                }
                i = min(j + 1, n)
                continue
            }
            if i + 1 < n && chars[i + 1].isLetter {
                flushText()
                var j = i + 1
                var name = ""
                while j < n && !chars[j].isWhitespace && chars[j] != ">" && chars[j] != "/" {
                    name.append(chars[j])
                    j += 1
                }
                let lname = name.lowercased()
                var attrs: [String: String] = [:]
                var selfClose = false
                var guardCount = 0
                while j < n && guardCount < 6000 {
                    guardCount += 1
                    while j < n && chars[j].isWhitespace { j += 1 }
                    if j >= n { break }
                    if chars[j] == ">" { j += 1; break }
                    if chars[j] == "/" {
                        selfClose = true
                        j += 1
                        continue
                    }
                    var aname = ""
                    while j < n && !chars[j].isWhitespace && chars[j] != "=" && chars[j] != ">" && chars[j] != "/" {
                        aname.append(chars[j])
                        j += 1
                    }
                    if aname.isEmpty { j += 1; continue }
                    var aval = ""
                    var k = j
                    while k < n && chars[k].isWhitespace { k += 1 }
                    if k < n && chars[k] == "=" {
                        k += 1
                        while k < n && chars[k].isWhitespace { k += 1 }
                        if k < n && (chars[k] == "\"" || chars[k] == "'") {
                            let quote = chars[k]
                            k += 1
                            var vbuf = ""
                            while k < n && chars[k] != quote {
                                vbuf.append(chars[k])
                                k += 1
                            }
                            if k < n { k += 1 }
                            aval = vbuf
                        } else {
                            var vbuf = ""
                            while k < n && !chars[k].isWhitespace && chars[k] != ">" {
                                vbuf.append(chars[k])
                                k += 1
                            }
                            aval = vbuf
                        }
                        j = k
                    }
                    attrs[aname.lowercased()] = decodeEntities(aval)
                }
                let node = HNode(tag: lname, attrs: attrs)
                node.parent = stack.last
                stack.last?.children.append(node)
                if lname == "script" || lname == "style" {
                    var k = j
                    let closeTarget = "</" + lname
                    while k < n {
                        if chars[k] == "<" && HTMLLite.matchesCIFrom(chars, k, closeTarget) { break }
                        k += 1
                    }
                    j = k
                } else if !selfClose && !voidTags.contains(lname) {
                    stack.append(node)
                }
                i = j
                continue
            }
            textBuf.append(c)
            i += 1
        }
        flushText()
        return root
    }

    private static func matchesCIFrom(_ chars: [Character], _ start: Int, _ target: String) -> Bool {
        let t = Array(target)
        if start + t.count > chars.count { return false }
        for k in 0..<t.count {
            if String(chars[start + k]).lowercased() != String(t[k]).lowercased() { return false }
        }
        return true
    }

    // MARK: - 实体解码

    static func decodeEntities(_ s: String) -> String {
        if !s.contains("&") { return s }
        var out = s
        if let re = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);") {
            let ns = out as NSString
            var result = ""
            var last = 0
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let hexFlag = ns.substring(with: m.range(at: 1))
                let numStr = ns.substring(with: m.range(at: 2))
                var code: UInt32 = 0
                if hexFlag == "x" { code = UInt32(numStr, radix: 16) ?? 0 }
                else { code = UInt32(numStr) ?? 0 }
                if let scalar = UnicodeScalar(code) { result.unicodeScalars.append(scalar) }
                last = m.range.location + m.range.length
            }
            result += ns.substring(from: last)
            out = result
        }
        let named: [(String, String)] = [
            ("&nbsp;", " "), ("&ensp;", " "), ("&emsp;", " "), ("&thinsp;", " "),
            ("&mdash;", "—"), ("&ndash;", "–"), ("&hellip;", "…"), ("&middot;", "·"),
            ("&ldquo;", "“"), ("&rdquo;", "”"), ("&lsquo;", "‘"), ("&rsquo;", "’"),
            ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&copy;", "©"),
            ("&amp;", "&")
        ]
        for (k, v) in named { out = out.replacingOccurrences(of: k, with: v) }
        return out
    }

    // MARK: - 顶层分隔

    static func splitTopLevel(_ s: String, by sep: String) -> [String] {
        let chars = Array(s)
        let sepChars = Array(sep)
        var parts: [String] = []
        var buf = ""
        var depth = 0
        var quote: Character? = nil
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if let q = quote {
                buf.append(c)
                if c == q { quote = nil }
                i += 1
                continue
            }
            if c == "\"" || c == "'" {
                quote = c
                buf.append(c)
                i += 1
                continue
            }
            if c == "[" || c == "(" || c == "{" { depth += 1; buf.append(c); i += 1; continue }
            if c == "]" || c == ")" || c == "}" { depth = max(0, depth - 1); buf.append(c); i += 1; continue }
            if depth == 0 && matchesAt(chars, i, sepChars) {
                parts.append(buf)
                buf = ""
                i += sepChars.count
                continue
            }
            buf.append(c)
            i += 1
        }
        parts.append(buf)
        return parts
    }

    private static func matchesAt(_ chars: [Character], _ i: Int, _ target: [Character]) -> Bool {
        if target.isEmpty { return false }
        if i + target.count > chars.count { return false }
        for k in 0..<target.count {
            if chars[i + k] != target[k] { return false }
        }
        return true
    }

    // MARK: - CSS 选择器

    struct Compound {
        var tag: String?
        var id: String?
        var classes: [String] = []
        var attrs: [(name: String, op: String, value: String)] = []
        var pseudos: [(name: String, arg: String)] = []
    }

    static func select(_ root: HNode, _ selector: String) -> [HNode] {
        let groups = splitTopLevel(selector, by: ",")
        var out: [HNode] = []
        var seen = Set<ObjectIdentifier>()
        let all = root.allDescendants
        for g in groups {
            let parts = parseComplex(g)
            if parts.isEmpty { continue }
            for node in all {
                if matchesComplex(node, parts, parts.count - 1) {
                    let oid = ObjectIdentifier(node)
                    if !seen.contains(oid) {
                        seen.insert(oid)
                        out.append(node)
                    }
                }
            }
        }
        return out
    }

    static func parseComplex(_ group: String) -> [(comb: Character, comp: Compound)] {
        let chars = Array(group.trimmingCharacters(in: .whitespacesAndNewlines))
        var parts: [(Character, Compound)] = []
        var comb: Character = " "
        var buf = ""
        var bracket = 0
        var paren = 0
        let n = chars.count

        func flush() {
            if buf.isEmpty { return }
            if let comp = parseCompound(buf) { parts.append((comb, comp)) }
            buf = ""
        }

        var i = 0
        while i < n {
            let ch = chars[i]
            if ch == "[" { bracket += 1; buf.append(ch) }
            else if ch == "]" { bracket = max(0, bracket - 1); buf.append(ch) }
            else if ch == "(" { paren += 1; buf.append(ch) }
            else if ch == ")" { paren = max(0, paren - 1); buf.append(ch) }
            else if bracket == 0 && paren == 0 && (ch == ">" || ch == "+" || ch == "~") {
                flush()
                comb = ch
            } else if bracket == 0 && paren == 0 && ch.isWhitespace {
                if !buf.isEmpty {
                    flush()
                    comb = " "
                }
            } else {
                buf.append(ch)
            }
            i += 1
        }
        flush()
        return parts
    }

    static func parseCompound(_ s: String) -> Compound? {
        var comp = Compound()
        let chars = Array(s)
        let n = chars.count
        var i = 0

        func isSpecial(_ c: Character) -> Bool {
            return c == "." || c == "#" || c == "[" || c == ":" || c == "*"
        }

        while i < n {
            let c = chars[i]
            if c == "*" {
                comp.tag = "*"
                i += 1
            } else if c == "#" {
                i += 1
                var v = ""
                while i < n && !isSpecial(chars[i]) && !chars[i].isWhitespace { v.append(chars[i]); i += 1 }
                comp.id = v
            } else if c == "." {
                i += 1
                var v = ""
                while i < n && !isSpecial(chars[i]) && !chars[i].isWhitespace { v.append(chars[i]); i += 1 }
                if !v.isEmpty { comp.classes.append(v) }
            } else if c == "[" {
                i += 1
                var v = ""
                var q: Character? = nil
                while i < n {
                    let cc = chars[i]
                    if let qq = q {
                        if cc == qq { q = nil } else { v.append(cc) }
                        i += 1
                        continue
                    }
                    if cc == "\"" || cc == "'" { q = cc; i += 1; continue }
                    if cc == "]" { i += 1; break }
                    v.append(cc)
                    i += 1
                }
                let trimmed = v.trimmingCharacters(in: .whitespaces)
                var name = trimmed
                var op = ""
                var val = ""
                for candidate in ["^=", "$=", "*=", "~=", "|=", "!=", "="] {
                    if let r = trimmed.range(of: candidate) {
                        name = String(trimmed[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                        op = String(candidate)
                        val = String(trimmed[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                        if val.hasPrefix("\"") && val.hasSuffix("\"") && val.count >= 2 {
                            val = String(val.dropFirst().dropLast())
                        }
                        if val.hasPrefix("'") && val.hasSuffix("'") && val.count >= 2 {
                            val = String(val.dropFirst().dropLast())
                        }
                        break
                    }
                }
                if !name.isEmpty { comp.attrs.append((name.lowercased(), op, val)) }
            } else if c == ":" {
                i += 1
                if i < n && chars[i] == ":" {
                    i += 1
                    while i < n && !isSpecial(chars[i]) && !chars[i].isWhitespace { i += 1 }
                    continue
                }
                var pname = ""
                while i < n && chars[i].isLetter { pname.append(chars[i]); i += 1 }
                var arg = ""
                if i < n && chars[i] == "(" {
                    i += 1
                    var d = 1
                    while i < n {
                        if chars[i] == "(" { d += 1 }
                        else if chars[i] == ")" {
                            d -= 1
                            if d == 0 { i += 1; break }
                        }
                        arg.append(chars[i])
                        i += 1
                    }
                }
                comp.pseudos.append((pname.lowercased(), arg.trimmingCharacters(in: .whitespaces)))
            } else {
                var t = ""
                while i < n && !isSpecial(chars[i]) && !chars[i].isWhitespace { t.append(chars[i]); i += 1 }
                if t.isEmpty { i += 1 } else { comp.tag = t.lowercased() }
            }
        }
        return comp
    }

    private static func matchesComplex(_ node: HNode, _ parts: [(comb: Character, comp: Compound)], _ idx: Int) -> Bool {
        if idx < 0 { return false }
        if !matchesCompound(node, parts[idx].comp) { return false }
        if idx == 0 { return true }
        let comb = parts[idx].comb
        switch comb {
        case ">":
            if let p = node.parent { return matchesComplex(p, parts, idx - 1) }
            return false
        case "+":
            if let sib = node.previousElementSibling { return matchesComplex(sib, parts, idx - 1) }
            return false
        case "~":
            var s = node.previousElementSibling
            while let cur = s {
                if matchesComplex(cur, parts, idx - 1) { return true }
                s = cur.previousElementSibling
            }
            return false
        default:
            var p = node.parent
            while let cur = p {
                if matchesComplex(cur, parts, idx - 1) { return true }
                p = cur.parent
            }
            return false
        }
    }

    static func matchesCompound(_ node: HNode, _ c: Compound) -> Bool {
        if node.isText { return false }
        if let t = c.tag, t != "*" {
            if node.tag != t { return false }
        }
        if let id = c.id {
            if node.attrs["id"] != id { return false }
        }
        if !c.classes.isEmpty {
            let cls = (node.attrs["class"] ?? "")
                .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
                .map(String.init)
            for need in c.classes {
                if !cls.contains(need) { return false }
            }
        }
        for a in c.attrs {
            let v = node.attrs[a.name] ?? ""
            switch a.op {
            case "": break
            case "=": if v != a.value { return false }
            case "!=": if v == a.value { return false }
            case "^=": if !v.hasPrefix(a.value) { return false }
            case "$=": if !v.hasSuffix(a.value) { return false }
            case "*=": if !v.contains(a.value) { return false }
            case "~=":
                let words = v.split(whereSeparator: { $0 == " " }).map(String.init)
                if !words.contains(a.value) { return false }
            case "|=":
                if !(v == a.value || v.hasPrefix(a.value + "-")) { return false }
            default: break
            }
        }
        for p in c.pseudos {
            switch p.name {
            case "first-child":
                if node.childIndexAmongElements != 0 { return false }
            case "last-child":
                if let ci = node.childIndexAmongElements, let parent = node.parent {
                    if ci != parent.elementChildren.count - 1 { return false }
                }
            case "nth-child":
                guard let ci = node.childIndexAmongElements else { return false }
                let nth = ci + 1
                let arg = p.arg.lowercased()
                if arg == "odd" {
                    if nth % 2 == 0 { return false }
                } else if arg == "even" {
                    if nth % 2 != 0 { return false }
                } else if let k = Int(arg) {
                    if nth != k { return false }
                } else if arg.contains("n") {
                    let comps = arg.components(separatedBy: "n")
                    if comps.count == 2 {
                        let aStr = comps[0].isEmpty ? "1" : comps[0]
                        let a = Int(aStr) ?? 1
                        let b = Int(comps[1].replacingOccurrences(of: "+", with: "")) ?? 0
                        if a == 0 {
                            if nth != b { return false }
                        } else if nth < b || (nth - b) % a != 0 {
                            return false
                        }
                    }
                }
            case "not":
                if let inner = parseCompound(p.arg) {
                    if matchesCompound(node, inner) { return false }
                }
            case "contains":
                if !node.text.contains(p.arg) { return false }
            case "empty":
                if !node.children.isEmpty { return false }
            default:
                break
            }
        }
        return true
    }
}