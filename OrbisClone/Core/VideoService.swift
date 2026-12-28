import Foundation

struct VideoBrief: Identifiable, Hashable {
    var id: String { sourceId + "|" + vodId }
    let sourceId: String
    let sourceName: String
    let vodId: String
    let title: String
    let poster: String
    let remark: String
    let year: String
    let area: String
    let typeName: String
    let actor: String
    let director: String
    let brief: String
    let score: String
    let categoryId: String
}

struct VideoEpisode: Identifiable, Hashable {
    let id: Int
    let title: String
    let url: String
}

struct VideoLine: Identifiable, Hashable {
    var id: Int
    let name: String
    let episodes: [VideoEpisode]
}

struct VideoDetail {
    let vodId: String
    let title: String
    let poster: String
    let intro: String
    let typeName: String
    let year: String
    let area: String
    let remark: String
    let actor: String
    let director: String
    let lines: [VideoLine]
}

struct VideoCategory: Identifiable, Hashable {
    let id: String
    let name: String
}

struct PlayContext: Identifiable, Hashable {
    var id: String { "\(sourceId)|\(vodId)|\(lineIndex)|\(episodeIndex)" }
    let sourceId: String
    let sourceName: String
    let vodId: String
    let title: String
    let poster: String
    let lines: [VideoLine]
    var lineIndex: Int
    var episodeIndex: Int
}

enum VideoService {

    // MARK: - URL 构造

    static func buildURL(_ api: String, extra: [String: String]) -> String {
        let trimmed = api.trimmingCharacters(in: .whitespacesAndNewlines)
        var base = trimmed
        var query = ""
        if let qi = trimmed.firstIndex(of: "?") {
            base = String(trimmed[..<qi])
            query = String(trimmed[trimmed.index(after: qi)...])
        }
        var pairs: [(String, String)] = []
        for part in query.split(separator: "&") {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 {
                pairs.append((kv[0], kv[1]))
            } else if kv.count == 1 && !kv[0].isEmpty {
                pairs.append((kv[0], ""))
            }
        }
        let overrideKeys: Set<String> = ["ac", "pg", "wd", "t", "ids", "pagesize", "p"]
        pairs.removeAll { overrideKeys.contains($0.0) }
        for (k, v) in extra.sorted(by: { $0.key < $1.key }) {
            let enc = v.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? v
            pairs.append((k, enc))
        }
        let q = pairs.map { $0.1.isEmpty ? $0.0 : "\($0.0)=\($0.1)" }.joined(separator: "&")
        if q.isEmpty { return base }
        return base + "?" + q
    }

    // MARK: - 分类

    static func fetchCategories(source: VideoSource) async -> [VideoCategory] {
        let url = buildURL(source.api, extra: ["ac": "list"])
        guard let res = try? await Net.get(url, timeout: 20),
              let raw = try? JSONSerialization.jsonObject(with: res.data, options: []),
              let root = raw as? [String: Any] else { return [] }
        var out: [VideoCategory] = []
        if let cls = root["class"] as? [[String: Any]] {
            for c in cls {
                let id = Legado.str(c["type_id"])
                let name = Legado.str(c["type_name"])
                if !id.isEmpty && !name.isEmpty {
                    out.append(VideoCategory(id: id, name: name))
                }
            }
        }
        return out
    }

    // MARK: - 列表 / 搜索

    static func fetchList(source: VideoSource, key: String = "", categoryId: String = "", page: Int = 1) async -> [VideoBrief] {
        var params: [String: String] = ["ac": "detail", "pg": String(page)]
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !k.isEmpty { params["wd"] = k }
        if !categoryId.isEmpty { params["t"] = categoryId }
        let url = buildURL(source.api, extra: params)
        guard let res = try? await Net.get(url, timeout: 20),
              let raw = try? JSONSerialization.jsonObject(with: res.data, options: []),
              let root = raw as? [String: Any],
              let list = root["list"] as? [[String: Any]] else { return [] }
        return list.map { parseBrief($0, source: source) }.filter { !$0.title.isEmpty && !$0.vodId.isEmpty }
    }

    static func searchAll(sources: [VideoSource], key: String) async -> [VideoBrief] {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.isEmpty { return [] }
        let enabled = sources.filter { $0.enabled }
        return await withTaskGroup(of: [VideoBrief].self) { group in
            for s in enabled {
                group.addTask { await fetchList(source: s, key: k, page: 1) }
            }
            var out: [VideoBrief] = []
            for await arr in group { out.append(contentsOf: arr) }
            return out
        }
    }

    static func parseBrief(_ d: [String: Any], source: VideoSource) -> VideoBrief {
        let blurb = Legado.str(d["vod_blurb"])
        let full = Net.stripTags(Legado.str(d["vod_content"]))
        let brief = blurb.isEmpty ? full : blurb
        return VideoBrief(
            sourceId: source.id,
            sourceName: source.name,
            vodId: Legado.str(d["vod_id"]),
            title: Legado.str(d["vod_name"]),
            poster: normalizeImage(Legado.str(d["vod_pic"])),
            remark: Legado.str(d["vod_remarks"]),
            year: Legado.str(d["vod_year"]),
            area: Legado.str(d["vod_area"]),
            typeName: Legado.str(d["type_name"]),
            actor: Legado.str(d["vod_actor"]),
            director: Legado.str(d["vod_director"]),
            brief: brief,
            score: Legado.str(d["vod_score"]),
            categoryId: Legado.str(d["type_id"])
        )
    }

    static func normalizeImage(_ s: String) -> String {
        var u = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if u.hasPrefix("//") { u = "https:" + u }
        return u
    }

    // MARK: - 详情

    static func fetchDetail(source: VideoSource, vodId: String) async -> VideoDetail? {
        let url = buildURL(source.api, extra: ["ac": "detail", "ids": vodId])
        guard let res = try? await Net.get(url, timeout: 20),
              let raw = try? JSONSerialization.jsonObject(with: res.data, options: []),
              let root = raw as? [String: Any],
              let list = root["list"] as? [[String: Any]],
              let d = list.first else { return nil }
        let playFrom = Legado.str(d["vod_play_from"])
        let playUrl = Legado.str(d["vod_play_url"])
        let froms = playFrom.components(separatedBy: "$$$")
        let groups = playUrl.components(separatedBy: "$$$")
        var rawLines: [VideoLine] = []
        for (i, g) in groups.enumerated() {
            let eps = parseEpisodes(g)
            if eps.isEmpty { continue }
            let rawName = i < froms.count ? froms[i] : ""
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "线路 \(rawLines.count + 1)" : rawName
            rawLines.append(VideoLine(id: rawLines.count, name: name, episodes: eps))
        }
        // m3u8 线路优先
        let sorted = rawLines.enumerated().sorted { a, b in
            lineWeight(a.element) < lineWeight(b.element) || (lineWeight(a.element) == lineWeight(b.element) && a.offset < b.offset)
        }.map { $0.element }
        var lines: [VideoLine] = []
        for (i, l) in sorted.enumerated() {
            lines.append(VideoLine(id: i, name: l.name, episodes: l.episodes))
        }
        return VideoDetail(
            vodId: vodId,
            title: Legado.str(d["vod_name"]),
            poster: normalizeImage(Legado.str(d["vod_pic"])),
            intro: Net.stripTags(Legado.str(d["vod_content"])),
            typeName: Legado.str(d["type_name"]),
            year: Legado.str(d["vod_year"]),
            area: Legado.str(d["vod_area"]),
            remark: Legado.str(d["vod_remarks"]),
            actor: Legado.str(d["vod_actor"]),
            director: Legado.str(d["vod_director"]),
            lines: lines
        )
    }

    static func lineWeight(_ line: VideoLine) -> Int {
        if let f = line.episodes.first?.url.lowercased(), f.contains("m3u8") { return 0 }
        let n = line.name.lowercased()
        if n.contains("m3u8") { return 1 }
        return 2
    }

    static func parseEpisodes(_ group: String) -> [VideoEpisode] {
        var out: [VideoEpisode] = []
        for raw in group.components(separatedBy: "#") {
            let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty { continue }
            let parts = s.components(separatedBy: "$")
            if parts.count >= 2 {
                let title = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                let url = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                if !url.isEmpty {
                    out.append(VideoEpisode(id: out.count, title: title.isEmpty ? "第\(out.count + 1)集" : title, url: url))
                }
            } else if s.lowercased().contains("http") {
                out.append(VideoEpisode(id: out.count, title: "第\(out.count + 1)集", url: s))
            }
        }
        return out
    }

    /// 由详情/历史记录合成播放上下文
    static func makeContext(source: VideoSource, vodId: String, title: String, poster: String, detail: VideoDetail?, lineIndex: Int = 0, episodeIndex: Int = 0, preferURL: String = "") -> PlayContext? {
        let finalTitle = (detail?.title ?? "").isEmpty ? title : (detail?.title ?? title)
        let finalPoster = (detail?.poster ?? "").isEmpty ? poster : (detail?.poster ?? poster)
        if let detail = detail, !detail.lines.isEmpty {
            if !preferURL.isEmpty {
                for (i, line) in detail.lines.enumerated() {
                    if let ep = line.episodes.first(where: { $0.url == preferURL }) {
                        return PlayContext(sourceId: source.id, sourceName: source.name, vodId: vodId, title: finalTitle, poster: finalPoster, lines: detail.lines, lineIndex: i, episodeIndex: ep.id)
                    }
                }
            }
            let li = min(max(0, lineIndex), detail.lines.count - 1)
            let line = detail.lines[li]
            let ei = min(max(0, episodeIndex), max(0, line.episodes.count - 1))
            return PlayContext(sourceId: source.id, sourceName: source.name, vodId: vodId, title: finalTitle, poster: finalPoster, lines: detail.lines, lineIndex: li, episodeIndex: ei)
        }
        if !preferURL.isEmpty {
            let ep = VideoEpisode(id: 0, title: "续播", url: preferURL)
            return PlayContext(sourceId: source.id, sourceName: source.name, vodId: vodId, title: title, poster: poster, lines: [VideoLine(id: 0, name: source.name, episodes: [ep])], lineIndex: 0, episodeIndex: 0)
        }
        return nil
    }

    // MARK: - 影视源清单解析（LibreTV / TVBox / 检测列表 / 裸数组）

    static func parseSources(data: Data) -> [VideoSource] {
        guard let raw = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return [] }
        var entries: [(String, String)] = []

        func addFromArray(_ arr: [Any]) {
            for el in arr {
                guard let d = el as? [String: Any] else { continue }
                if let st = d["status"] {
                    let s = Legado.str(st).lowercased()
                    let bad: Set<String> = ["fail", "failed", "error", "dead", "invalid", "false", "0", "no", "timeout", "offline", "失效"]
                    if bad.contains(s) { continue }
                }
                if let t = d["type"] as? NSNumber, t.intValue != 1 { continue }
                if let ts = d["type"] as? String {
                    let low = ts.lowercased()
                    if low == "3" || low.contains("csp") { continue }
                }
                let name = BookService.firstNonEmpty([Legado.str(d["name"]), Legado.str(d["title"]), Legado.str(d["key"])])
                let api = BookService.firstNonEmpty([Legado.str(d["api"]), Legado.str(d["url"]), Legado.str(d["Url"]), Legado.str(d["api_url"])])
                if !api.isEmpty { entries.append((name, api)) }
            }
        }

        if let arr = raw as? [Any] {
            addFromArray(arr)
        } else if let dict = raw as? [String: Any] {
            if let s = dict["sources"] as? [Any] { addFromArray(s) }
            if let s = dict["results"] as? [Any] { addFromArray(s) }
            if let s = dict["sites"] as? [Any] { addFromArray(s) }
            if let s = dict["data"] as? [Any] { addFromArray(s) }
            if let apiSite = dict["api_site"] as? [String: Any] {
                let keys = apiSite.keys.sorted()
                for key in keys {
                    if let d = apiSite[key] as? [String: Any] {
                        let name = BookService.firstNonEmpty([Legado.str(d["name"]), key])
                        let api = Legado.str(d["api"])
                        if !api.isEmpty { entries.append((name, api)) }
                    }
                }
            }
            if entries.isEmpty, let api = dict["api"] as? String, !api.isEmpty {
                entries.append((Legado.str(dict["name"]), api))
            }
        }

        var seen = Set<String>()
        var out: [VideoSource] = []
        for (name, api) in entries {
            let a = api.trimmingCharacters(in: .whitespacesAndNewlines)
            if a.isEmpty || seen.contains(a) { continue }
            if !a.lowercased().hasPrefix("http") { continue }
            seen.insert(a)
            var src = VideoSource()
            src.name = name.isEmpty ? (URL(string: a)?.host ?? "影视源") : name
            src.api = a
            src.enabled = true
            src.group = "导入"
            out.append(src)
        }
        return out
    }
}