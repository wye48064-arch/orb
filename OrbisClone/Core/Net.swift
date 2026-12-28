import Foundation

struct HTTPResult {
    let data: Data
    let text: String
    let contentType: String
    let finalURL: URL?
}

enum NetError: LocalizedError {
    case badURL(String)
    case http(Int)
    case empty
    case message(String)

    var errorDescription: String? {
        switch self {
        case .badURL(let s): return "地址无效：\(s)"
        case .http(let c): return "服务器返回 HTTP \(c)"
        case .empty: return "返回内容为空"
        case .message(let m): return m
        }
    }
}

enum Net {
    static let ua = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    static func get(_ urlString: String, headers: [String: String] = [:], timeout: TimeInterval = 20) async throws -> HTTPResult {
        try await request(urlString, method: "GET", body: nil, headers: headers, timeout: timeout)
    }

    static func request(_ urlString: String,
                        method: String,
                        body: String?,
                        headers: [String: String],
                        timeout: TimeInterval = 20) async throws -> HTTPResult {
        guard let url = URL(string: urlString) else { throw NetError.badURL(urlString) }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        if req.value(forHTTPHeaderField: "User-Agent") == nil {
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
        }
        if let body = body { req.httpBody = body.data(using: .utf8) }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 10
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }

        let (data, resp) = try await session.data(for: req)
        let http = resp as? HTTPURLResponse
        if let code = http?.statusCode, code >= 400 { throw NetError.http(code) }
        let ct = http?.value(forHTTPHeaderField: "Content-Type") ?? ""
        let text = decode(data: data, contentType: ct)
        return HTTPResult(data: data, text: text, contentType: ct, finalURL: resp.url)
    }

    // MARK: - 文本解码（UTF-8 / GB18030）

    static func decode(data: Data, contentType: String = "") -> String {
        let lower = contentType.lowercased()
        if lower.contains("gbk") || lower.contains("gb2312") || lower.contains("gb18030") {
            if let s = gbDecode(data) { return s }
        }
        if let s = String(data: data, encoding: .utf8), !s.contains("\u{FFFD}") { return s }
        if let s = gbDecode(data) { return s }
        return String(decoding: data, as: UTF8.self)
    }

    static func gbDecode(_ data: Data) -> String? {
        let cfEnc = CFStringEncodings.GB_18030_2000
        let enc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cfEnc.rawValue))
        return String(data: data, encoding: String.Encoding(rawValue: enc))
    }

    // MARK: - HTML → 纯文本

    static func stripTags(_ html: String) -> String {
        var s = html
        s = s.replacingOccurrences(of: "(?is)<(script|style)[^>]*>.*?</\\1>", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)<br\\s*/?>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)</p\\s*>", with: "\n\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)</div\\s*>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        s = HTMLLite.decodeEntities(s)
        s = s.replacingOccurrences(of: "\u{00A0}", with: " ")
        s = s.replacingOccurrences(of: "[ \\t]+\\n", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 把纯文本整理成段落文本（保留换行，去掉每行首尾空白）
    static func cleanParagraphs(_ text: String) -> String {
        let lines = text.components(separatedBy: .newlines)
        var out: [String] = []
        for line in lines {
            let t = line.replacingOccurrences(of: "\u{3000}", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append(t) }
        }
        return out.joined(separator: "\n")
    }

    static func escapeHTML(_ s: String) -> String {
        var t = s
        t = t.replacingOccurrences(of: "&", with: "&amp;")
        t = t.replacingOccurrences(of: "<", with: "&lt;")
        t = t.replacingOccurrences(of: ">", with: "&gt;")
        return t
    }
}