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
    /// 横版背景图（TMDB backdrop）；影视源为空时使用 poster
    var backdrop: String = ""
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
            categoryId: Legado.str(d["type_id"]),
            backdrop: ""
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

// MARK: - TMDB（影库首页默认数据源）
// 无 API Key 时使用随包内置的「TMDB 本周趋势」精选（真实 TMDB 元数据与图片路径，海报走 image.tmdb.org）；
// 在设置里填写 API Key / Read Access Token 后实时请求 TMDB v3 API。
// This product uses the TMDB API but is not endorsed or certified by TMDB.

enum TMDBService {
    static let sourceId = "tmdb"
    static let sourceName = "TMDB"
    static let apiBase = "https://api.tmdb.org/3"
    static let imageBase = "https://image.tmdb.org/t/p/"

    static var source: VideoSource {
        var s = VideoSource()
        s.id = sourceId
        s.name = sourceName
        s.api = "tmdb://trending"
        s.enabled = true
        s.group = "内置"
        return s
    }

    private static func enc(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    private static func auth(key: String, url: inout String, headers: inout [String: String]) {
        if key.hasPrefix("eyJ") {
            headers["Authorization"] = "Bearer \(key)"
        } else {
            url += (url.contains("?") ? "&" : "?") + "api_key=" + enc(key)
        }
    }

    /// 本周趋势：无 Key 返回内置 20 条 TMDB 趋势；有 Key 实时拉取，失败时首页回退到内置数据
    static func fetchTrending(page: Int, key: String) async -> [VideoBrief] {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.isEmpty { return page <= 1 ? seedBriefs() : [] }
        var url = "\(apiBase)/trending/all/week?language=zh-CN&page=\(page)"
        var headers = ["Accept": "application/json"]
        auth(key: k, url: &url, headers: &headers)
        guard let res = try? await Net.get(url, headers: headers, timeout: 20),
              let raw = try? JSONSerialization.jsonObject(with: res.data, options: []),
              let root = raw as? [String: Any],
              let results = root["results"] as? [[String: Any]] else {
            return page <= 1 ? seedBriefs() : []
        }
        let list = results.compactMap { parse($0) }
        if list.isEmpty && page <= 1 { return seedBriefs() }
        return list
    }

    /// 首页分区：一组标题 + 条目，顺序即首页展示顺序
    struct SectionData: Identifiable {
        let id: String
        let title: String
        let items: [VideoBrief]
    }

    /// 分区定义：接口路径与默认媒体类型（trending 自带 media_type，其余靠默认值）
    private static let sectionDefs: [(id: String, title: String, path: String, mediaType: String)] = [
        ("trending", "今日趋势", "/trending/all/day", ""),
        ("moviePopular", "热门电影", "/movie/popular", "movie"),
        ("tvPopular", "人气剧集", "/tv/popular", "tv"),
        ("movieTopRated", "高分电影", "/movie/top_rated", "movie"),
        ("chineseMovie", "华语电影", "/discover/movie?with_original_language=zh&sort_by=popularity.desc", "movie")
    ]

    /// 首页全部分区：有 Key 并行实时请求，单分区失败回退 seed 切分；
    /// 无 Key 直接用 seed 按类型/评分切分（内置精选，不假装实时）。空分区不返回，UI 自动隐藏。
    static func fetchSections(key: String) async -> [SectionData] {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.isEmpty { return seedSections() }
        let fetched = await withTaskGroup(of: (Int, [VideoBrief]).self) { group in
            for (i, def) in sectionDefs.enumerated() {
                group.addTask { (i, await fetchSectionList(path: def.path, mediaType: def.mediaType, key: k)) }
            }
            var byIndex: [Int: [VideoBrief]] = [:]
            for await (i, list) in group { byIndex[i] = list }
            return byIndex
        }
        let fallback = Dictionary(uniqueKeysWithValues: seedSections().map { ($0.id, $0.items) })
        return sectionDefs.enumerated().compactMap { i, def in
            let live = fetched[i] ?? []
            let items = live.isEmpty ? (fallback[def.id] ?? []) : live
            return items.isEmpty ? nil : SectionData(id: def.id, title: def.title, items: items)
        }
    }

    private static func fetchSectionList(path: String, mediaType: String, key: String) async -> [VideoBrief] {
        var url = "\(apiBase)\(path)" + (path.contains("?") ? "&" : "?") + "language=zh-CN&page=1"
        var headers = ["Accept": "application/json"]
        auth(key: key, url: &url, headers: &headers)
        guard let res = try? await Net.get(url, headers: headers, timeout: 20),
              let raw = try? JSONSerialization.jsonObject(with: res.data, options: []),
              let root = raw as? [String: Any],
              let results = root["results"] as? [[String: Any]] else { return [] }
        return results.compactMap { parse($0, defaultMediaType: mediaType) }
    }

    /// seed 切分：趋势=全部，热门=电影，人气=剧集，高分=电影按评分降序。
    /// seed 无语言字段，华语电影无法可靠切分，无 Key 时该分区隐藏，不拿其他电影冒充。
    private static func seedSections() -> [SectionData] {
        let seed = seedBriefs()
        let movies = seed.filter { $0.typeName == "电影" }
        let shows = seed.filter { $0.typeName == "剧集" }
        let topRated = movies.sorted { (Double($0.score) ?? 0) > (Double($1.score) ?? 0) }
        let all: [(String, String, [VideoBrief])] = [
            ("trending", "今日趋势", seed),
            ("moviePopular", "热门电影", movies),
            ("tvPopular", "人气剧集", shows),
            ("movieTopRated", "高分电影", topRated)
        ]
        return all.compactMap { $0.2.isEmpty ? nil : SectionData(id: $0.0, title: $0.1, items: $0.2) }
    }

    /// 搜索：无 Key 只过滤内置趋势；有 Key 实时调用 /search/multi
    static func search(key: String, query: String) async -> [VideoBrief] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.isEmpty {
            return seedBriefs().filter {
                $0.title.localizedCaseInsensitiveContains(q) || $0.brief.localizedCaseInsensitiveContains(q)
            }
        }
        var url = "\(apiBase)/search/multi?language=zh-CN&include_adult=false&page=1&query=\(enc(q))"
        var headers = ["Accept": "application/json"]
        auth(key: k, url: &url, headers: &headers)
        guard let res = try? await Net.get(url, headers: headers, timeout: 20),
              let raw = try? JSONSerialization.jsonObject(with: res.data, options: []),
              let root = raw as? [String: Any],
              let results = root["results"] as? [[String: Any]] else { return [] }
        return results.compactMap { parse($0) }
    }

    static func parse(_ d: [String: Any], defaultMediaType: String = "") -> VideoBrief? {
        let id = Legado.str(d["id"])
        // movie/popular 等接口不返回 media_type，用调用方给的默认类型兜底
        let rawType = Legado.str(d["media_type"])
        let mt = rawType.isEmpty ? defaultMediaType : rawType
        guard !id.isEmpty, mt == "movie" || mt == "tv" else { return nil }
        let title = BookService.firstNonEmpty([
            Legado.str(d["title"]), Legado.str(d["name"]),
            Legado.str(d["original_title"]), Legado.str(d["original_name"])
        ])
        guard !title.isEmpty else { return nil }
        let date = BookService.firstNonEmpty([Legado.str(d["release_date"]), Legado.str(d["first_air_date"])])
        let year = date.count >= 4 ? String(date.prefix(4)) : ""
        var score = ""
        if let n = d["vote_average"] as? NSNumber, n.doubleValue > 0 {
            score = String(format: "%.1f", n.doubleValue)
        } else if let v = Double(Legado.str(d["vote_average"])), v > 0 {
            score = String(format: "%.1f", v)
        }
        let pp = Legado.str(d["poster_path"])
        let bp = Legado.str(d["backdrop_path"])
        let typeName = mt == "tv" ? "剧集" : "电影"
        return VideoBrief(
            sourceId: sourceId,
            sourceName: sourceName,
            vodId: "tmdb-\(mt)-\(id)",
            title: title,
            poster: imageURL(pp, size: "w780"),
            remark: "",
            year: year,
            area: "",
            typeName: typeName,
            actor: "",
            director: "",
            brief: Legado.str(d["overview"]),
            score: score,
            categoryId: "",
            backdrop: imageURL(bp.isEmpty ? pp : bp, size: "w1280")
        )
    }

    static func imageURL(_ path: String, size: String) -> String {
        let p = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.isEmpty { return "" }
        if p.hasPrefix("http") { return p }
        return imageBase + size + (p.hasPrefix("/") ? p : "/" + p)
    }

    static func seedBriefs() -> [VideoBrief] {
        guard let data = tmdbSeedJSON.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data, options: []),
              let arr = obj as? [[String: Any]] else { return [] }
        return arr.compactMap { parse($0) }
    }

    /// 随包内置的 TMDB 本周趋势（zh-CN，2026-12 快照，仅元数据，不含任何 API Key）
    private static let tmdbSeedJSON = #"""
[{"id":1003596,"media_type":"movie","vote_average":6.557,"poster_path":"/8vLatLOSrVS5nyljHw6lBWA5aBu.jpg","backdrop_path":"/tXNt66khUBZcusc22INKCeGRr4l.jpg","overview":"来自三个截然不同宇宙、深受喜爱的英雄们，被命运推向一场生死对决，并共同面对前所未见、足以威胁万物存亡的终极危机。漫威电影宇宙的多重宇宙传奇将由此翻开全新篇章。","title":"复仇者联盟5","release_date":"2026-12-16"},{"id":224377,"media_type":"tv","vote_average":7.921,"poster_path":"/6TQxezv7QO20SAjIam9eqFRs6Fs.jpg","backdrop_path":"/wqN3ZqCQfVYuLFowJ0vBFijcpQH.jpg","overview":"少年哈利·波特进入霍格沃茨魔法学校，在魔法世界结识伙伴、学习魔法，并逐渐发现自己的身世与黑魔王伏地魔之间的联系。成长过程中，他与朋友们共同面对接连而来的危险与挑战。","name":"哈利·波特","first_air_date":"2026-12-25"},{"id":1170608,"media_type":"movie","vote_average":7.43,"poster_path":"/KDlLzHTTE7vjplaXT5SfRZahwZ.jpg","backdrop_path":"/Ab0xvjvnZIbqKUItfX08jf1qH17.jpg","overview":"保罗·厄崔迪夺取帝国统治权近二十年后，成为冷酷的皇帝。面对旧盟友回归、新威胁浮现与暗中背叛，保罗深陷一场阴谋，并必须直面权力的代价与所爱之人的命运。改编自弗兰克·赫伯特的科幻小说《沙丘2：沙丘救世主》。","title":"沙丘3","release_date":"2026-12-15"},{"id":1368337,"media_type":"movie","vote_average":8.047,"poster_path":"/Aj0Uykxj0vhwVsyrRJka0aM3SP1.jpg","backdrop_path":"/iDiTY1wA35YWzTmXLTtqaxtN6tc.jpg","overview":"特洛伊战争结束后，伊萨卡国王奥德修斯率领部下踏上漫长的归乡之旅。一路上，他们历经重重磨难与恐怖威胁，奥德修斯也因自己的抉择而陷入挣扎，开始怀疑自己是否还能、又是否应该回到妻子和儿子身边。改编自古希腊诗人荷马的同名史诗。","title":"奥德赛","release_date":"2026-07-15"},{"id":1457866,"media_type":"movie","vote_average":7.373,"poster_path":"/9dKbvjMiNHVBCARsyk2r5JEmqCy.jpg","backdrop_path":"/mvq0BxiAkkoYo1lLJ5rS6rssqll.jpg","overview":"1977年的洛杉矶，昔日特技演员克里夫·布斯转行成为好莱坞掮客，专门替圈内名流解决棘手麻烦。一通来自经纪人的电话，将他卷入电视明星、昔日球星与神秘黑帮交织的犯罪风波。","title":"克里夫·布斯的惊险再冒险","release_date":"2026-11-24"},{"id":1145110,"media_type":"movie","vote_average":5.9,"poster_path":"/uRJAI0Lu8Yj225e9OyodzrHK6jw.jpg","backdrop_path":"/tInyP783MTHruydmJMSo7mfag1U.jpg","overview":"导师和弟子踏上了危险的旅程，在压倒性的困难和无情的环境中，将他们的生存技能推到了极限。","title":"国王","release_date":"2026-12-23"},{"id":1579433,"media_type":"movie","vote_average":7.1,"poster_path":"/peOB5VutUpyxp8PynTQZ2rd1i3w.jpg","backdrop_path":"/2L9USMyzeNsSNY3wjyBhrpYZOPS.jpg","overview":"生活看似恢复平静，谁料曾是特工的家庭主夫姜武与身为刑警的爱妻美善又接到一项秘密任务：找回失落的朝鲜王室宝藏。","title":"跨界任务2","release_date":"2026-12-25"},{"id":969681,"media_type":"movie","vote_average":8.396,"poster_path":"/9zFVOpQ0QSg0pOHQdFtNj7NDamp.jpg","backdrop_path":"/subj7knTn4DeS6KS7qI66EQKe9i.jpg","overview":"彼得·帕克以蜘蛛侠的身份全职打击犯罪，但在一个无人记得他的世界里，看着昔日好友各自开启新生活的压力，正引发他无法掌控的变化。而这场蜕变，或许也是阻止威胁城市及他所爱之人的强大隐形反派的唯一希望。改编自漫威漫画旗下角色蜘蛛侠及相关漫画。","title":"蜘蛛侠：崭新之日","release_date":"2026-07-29"},{"id":1562642,"media_type":"movie","vote_average":7.7,"poster_path":"/joSkX4O55b68q5gDRlHuQGtGVa2.jpg","backdrop_path":"/3yBbNsYEvhpC5IFTOie4muljvsI.jpg","overview":"亨利·“菲兹”·菲茨杰拉德独自隐居家乡，过着与世隔绝的生活。当一家实力雄厚的外国企业企图强占当地居民的土地时，他被迫挺身而出。身为前特种部队士兵和先进武器研发人员，他凭借精湛的军事技能展开反击。","title":"鬼影战士","release_date":"2026-11-04"},{"id":940009,"media_type":"movie","vote_average":7.872,"poster_path":"/ytFdjG6v1gytDfwIMPGcaDp5jJQ.jpg","backdrop_path":"/16Ofd22lSAlOxnKPffIuJiUrBm.jpg","overview":"在充满复古未来风格的大都会里，私家侦探雷·古恩被卷入一桩案件，牵涉到外星人、谋杀，以及全方位明星维纳斯·诺娃。","title":"雷·古恩：黑暗星城","release_date":"2026-12-02"},{"id":1117898,"media_type":"movie","vote_average":7.1,"poster_path":"/6qBLbcj7kM2pkrkGHAOwcleVVqy.jpg","backdrop_path":"/9QkFzfMS35nj21MMzqmLkfQq55a.jpg","overview":"改编自苏斯博士创作的同名儿童绘本。一只古灵精怪的猫接到最艰巨的任务：帮助一对因搬家而闷闷不乐的兄妹加比和塞巴斯蒂安重拾快乐。这场充满魔法与恶作剧的冒险，也可能成为他证明自己的最后机会，否则就将失去魔法帽。","title":"戴帽子的猫","release_date":"2026-10-31"},{"id":1567605,"media_type":"movie","vote_average":7.5,"poster_path":"/gphvlHoe0lAmVVK0lpyhlnFTZl4.jpg","backdrop_path":"/274ahmbkJSzdmcWrWSTu9DFv5rp.jpg","overview":"一位年迈的吝啬商人遭遇故友亡灵及圣诞过去、现在与未来的幽灵造访，被迫直面自己的过往，并踏上一段寻求幸福与救赎的超自然旅程。改编自查尔斯·狄更斯小说《圣诞颂歌》。","title":"寒夜怪谈","release_date":"2026-11-11"},{"id":256726,"media_type":"tv","vote_average":8.067,"poster_path":"/oZ9F9MB1zQFBIpJQ1CMm6G5filQ.jpg","backdrop_path":"/dyTzrmDkl2lcV7vd9YvP2CKvwKX.jpg","overview":"几个出身平凡的好友抓住机会，闯荡 20 世纪 70 年代韩国光鲜亮丽的演艺圈，凭借一股不服输的韧劲，力争闯出一番名堂。","name":"梦响年代","first_air_date":"2026-12-11"},{"id":1322273,"media_type":"movie","vote_average":8.0,"poster_path":"/tN7NLrqxwhDsAgXuJSMg3CPmtTj.jpg","backdrop_path":"/7lprnGJoCmYKaD0Bk5ujodb6YDB.jpg","overview":"一名来自偏远村庄的年轻女子怀揣着成为宇航员的梦想，不顾身边之人的反对。一次偶然的相遇，让她找到了一位意想不到的支持者，助她追逐梦想。","title":"逐星征途","release_date":"2026-11-20"},{"id":1300968,"media_type":"movie","vote_average":7.6,"poster_path":"/r47dh8cGfgJ7yCq07oBY7bS1sKs.jpg","backdrop_path":"/aqFZcr2dxSZ2UwWSo1WC6C0rwDf.jpg","overview":"故事设定在《饥饿游戏》事件发生前24年。第十二区少年海姆伊奇·阿伯纳西入选第50届饥饿游戏，亦称第二次四分区叛乱纪念赛。在这场参赛人数翻倍的残酷竞赛中，他与其他贡品结盟，试图挑战斯诺总统对国会区的统治。改编自苏珊·柯林斯的同名小说。","title":"饥饿游戏：收获日出","release_date":"2026-11-18"},{"id":1585239,"media_type":"movie","vote_average":7.804,"poster_path":"/qqyBaNdquQ7dZAngX50uYBtTElG.jpg","backdrop_path":"/4qs6r9Qg1OuwUcoapD1hsEx7MPz.jpg","overview":"一个事业失败的派对发起人被迫照顾一个他此前根本不知道自己有的儿子，人生面临大转折。","title":"夜店小子","release_date":"2026-11-04"},{"id":259909,"media_type":"tv","vote_average":8.573,"poster_path":"/7VEnzLC07bIlOtSxnNKrXd5vMWO.jpg","backdrop_path":"/vcpj6rRDS93ImHCLPY8bwBuFGjR.jpg","overview":"迈阿密血迹分析师德克斯特·摩根以连环杀手为目标，在隐藏真实身份的同时，继续遵循自己的杀戮准则，并面对儿子哈里森及过往带来的种种纠葛。","name":"嗜血法医：杀魔复生","first_air_date":"2025-07-13"},{"id":1421903,"media_type":"movie","vote_average":7.6,"poster_path":"/2rnCOUzwymilUMstsBOPsGCL1rR.jpg","backdrop_path":"/jmW9NkzbpI9vhyxJU2x644Nj7VU.jpg","overview":"1305年的英格兰，一名哑巴农民每逢月圆便会诅咒般地变成嗜血狼人。当国王派遣猎狼队清剿狼群，他被迫加入队伍，在竭力隐藏秘密的同时，挣扎于拯救家人与自身灵魂的命运之间。","title":"狼人魔咒","release_date":"2026-12-24"},{"id":1260649,"media_type":"movie","vote_average":6.796,"poster_path":"/50vd3yjoLEr9bI7ATAgdNzLD8sa.jpg","backdrop_path":"/a8xudyesPoFALJ7l56MY27MJivu.jpg","overview":"游戏程序崩盘破次元入侵，经典角色闯入现实，结果因卡在“试玩模式”疯狂出bug。大型野兽加各路NPC组团进城 “撒野团建”，都市秒变真人冒险副本！为拯救虚实两个世界的命运，斯宾塞率领小队重返游戏，这一次，他们将直面前所未有的致命危机。","title":"勇敢者游戏3：失控世界","release_date":"2026-12-23"},{"id":1248832,"media_type":"movie","vote_average":7.4,"poster_path":"/c8UJ50GM0jiVIk6YO9hEiqEe0dP.jpg","backdrop_path":"/pZAcSPLxpYN42kCHUD8rpyyotRC.jpg","overview":"世界上最有权势的男子极力证明自己其实是人类的救世主，结果等来了他酝酿的灾难要摧毁万物。","title":"挖掘者","release_date":"2026-09-28"}]
"""#
}
