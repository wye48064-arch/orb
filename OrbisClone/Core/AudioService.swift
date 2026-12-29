import Foundation
import AVFoundation
import MediaPlayer
import UIKit
import Combine
import AudioStreaming

enum AudioService {

    // MARK: - 搜索

    static func searchAll(sources: [AudioSource], key: String) async -> [Song] {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.isEmpty { return [] }
        let enabled = sources.filter { $0.enabled }
        return await withTaskGroup(of: [Song].self) { group in
            for s in enabled {
                group.addTask { await search(source: s, key: k) }
            }
            var out: [Song] = []
            for await arr in group { out.append(contentsOf: arr) }
            return out
        }
    }

    static func search(source: AudioSource, key: String) async -> [Song] {
        switch source.kind {
        case "netease": return await searchNetease(source: source, key: key)
        case "itunes": return await searchItunes(source: source, key: key)
        case "gd": return await searchGD(source: source, key: key)
        case "custom": return await searchCustom(source: source, key: key)
        default: return []
        }
    }

    static func searchNetease(source: AudioSource, key: String) async -> [Song] {
        let enc = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
        let url = "https://music.163.com/api/cloudsearch/pc?s=\(enc)&type=1&limit=20&offset=0"
        guard let res = try? await Net.get(url, headers: ["Referer": "https://music.163.com/"], timeout: 20),
              let raw = try? JSONSerialization.jsonObject(with: res.data, options: []),
              let root = raw as? [String: Any],
              let result = root["result"] as? [String: Any],
              let songs = result["songs"] as? [[String: Any]] else { return [] }
        var out: [Song] = []
        for s in songs {
            let tid = Legado.str(s["id"])
            if tid.isEmpty { continue }
            var song = Song()
            song.id = source.id + "|" + tid
            song.trackId = tid
            song.sourceId = source.id
            song.kind = "netease"
            song.name = Legado.str(s["name"])
            if let ar = s["ar"] as? [[String: Any]] {
                song.artist = ar.map { Legado.str($0["name"]) }.filter { !$0.isEmpty }.joined(separator: " / ")
            }
            if let al = s["al"] as? [String: Any] {
                song.album = Legado.str(al["name"])
                var pic = Legado.str(al["picUrl"])
                if pic.hasPrefix("http://") { pic = "https://" + String(pic.dropFirst(7)) }
                song.cover = pic
            }
            if let dt = s["dt"] as? NSNumber { song.duration = dt.doubleValue / 1000.0 }
            out.append(song)
        }
        return out
    }

    static func searchItunes(source: AudioSource, key: String) async -> [Song] {
        let enc = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
        let url = "https://itunes.apple.com/search?term=\(enc)&entity=song&limit=20&country=cn"
        guard let res = try? await Net.get(url, timeout: 20),
              let raw = try? JSONSerialization.jsonObject(with: res.data, options: []),
              let root = raw as? [String: Any],
              let results = root["results"] as? [[String: Any]] else { return [] }
        var out: [Song] = []
        for it in results {
            let tid = Legado.str(it["trackId"])
            if tid.isEmpty { continue }
            var song = Song()
            song.id = source.id + "|itunes|" + tid
            song.trackId = tid
            song.sourceId = source.id
            song.kind = "itunes"
            song.name = Legado.str(it["trackName"])
            song.artist = Legado.str(it["artistName"])
            song.album = Legado.str(it["collectionName"])
            var art = Legado.str(it["artworkUrl100"])
            art = art.replacingOccurrences(of: "100x100", with: "600x600")
            song.cover = art
            song.previewURL = Legado.str(it["previewUrl"])
            if let ms = it["trackTimeMillis"] as? NSNumber { song.duration = ms.doubleValue / 1000.0 }
            if !song.name.isEmpty { out.append(song) }
        }
        return out
    }

    static func gdBase(_ source: AudioSource) -> String {
        return source.api.isEmpty ? "https://music-api.gdstudio.xyz/api.php" : source.api
    }

    static func searchGD(source: AudioSource, key: String) async -> [Song] {
        let enc = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
        let base = gdBase(source)
        let ms = source.musicSource.isEmpty ? "netease" : source.musicSource
        let url = base + "?types=search&source=\(ms)&name=\(enc)&count=20&pages=1"
        guard let res = try? await Net.get(url, timeout: 25),
              let raw = try? JSONSerialization.jsonObject(with: res.data, options: []),
              let arr = raw as? [[String: Any]] else { return [] }
        var out: [Song] = []
        for s in arr {
            let tid = Legado.str(s["id"])
            if tid.isEmpty { continue }
            var song = Song()
            song.id = source.id + "|gd|" + tid
            song.trackId = tid
            song.sourceId = source.id
            song.kind = "gd"
            song.name = Legado.str(s["name"])
            if let artists = s["artist"] as? [Any] {
                song.artist = artists.map { JP.string($0) }.filter { !$0.isEmpty }.joined(separator: " / ")
            }
            song.album = Legado.str(s["album"])
            let picId = Legado.str(s["pic_id"])
            song.albumId = picId
            if !picId.isEmpty {
                song.cover = base + "?types=pic&source=\(ms)&id=\(picId)&size=500"
            }
            out.append(song)
        }
        return out
    }

    static func searchCustom(source: AudioSource, key: String) async -> [Song] {
        if source.searchUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
        let enc = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
        let urlStr = source.searchUrl
            .replacingOccurrences(of: "{{key}}", with: enc)
            .replacingOccurrences(of: "{{page}}", with: "1")
        guard let res = try? await Net.get(urlStr, timeout: 20),
              let raw = try? JSONSerialization.jsonObject(with: res.data, options: [.fragmentsAllowed]) else { return [] }
        let listRaw: Any? = source.listPath.isEmpty ? raw : JP.eval(source.listPath, raw)
        var items: [Any] = []
        if let arr = listRaw as? [Any] { items = arr }
        else if let one = listRaw { items = [one] }
        var out: [Song] = []
        for item in items {
            let tid = JP.string(JP.eval(source.idPath, item))
            if tid.isEmpty { continue }
            var song = Song()
            song.id = source.id + "|custom|" + tid
            song.trackId = tid
            song.sourceId = source.id
            song.kind = "custom"
            song.name = JP.string(JP.eval(source.namePath, item))
            song.artist = JP.string(JP.eval(source.artistPath, item))
            song.album = JP.string(JP.eval(source.albumPath, item))
            song.cover = JP.string(JP.eval(source.coverPath, item))
            song.previewURL = renderCustom(source.playUrl, song: song)
            if !song.name.isEmpty { out.append(song) }
        }
        return out
    }

    static func renderCustom(_ tpl: String, song: Song) -> String {
        var s = tpl
        s = s.replacingOccurrences(of: "{{id}}", with: song.trackId)
        s = s.replacingOccurrences(of: "{{trackId}}", with: song.trackId)
        s = s.replacingOccurrences(of: "{{name}}", with: song.name)
        return s
    }

    // MARK: - 播放地址

    static func playURL(song: Song, source: AudioSource) async throws -> String {
        switch source.kind {
        case "netease":
            return "https://music.163.com/song/media/outer/url?id=\(song.trackId).mp3"
        case "itunes":
            if !song.previewURL.isEmpty { return song.previewURL }
            throw NetError.message("该歌曲没有试听片段")
        case "gd":
            let base = gdBase(source)
            let ms = source.musicSource.isEmpty ? "netease" : source.musicSource
            let url = base + "?types=url&source=\(ms)&id=\(song.trackId)&br=320"
            let res = try await Net.get(url, timeout: 25)
            guard let raw = try? JSONSerialization.jsonObject(with: res.data, options: []),
                  let dict = raw as? [String: Any] else { throw NetError.message("音源返回异常") }
            let u = Legado.str(dict["url"])
            if u.isEmpty { throw NetError.message("无法获取播放地址（可能无版权）") }
            return u
        case "custom":
            let u = renderCustom(source.playUrl, song: song)
            if u.isEmpty { throw NetError.message("该音源未配置播放地址模板") }
            return u
        default:
            if !song.previewURL.isEmpty { return song.previewURL }
            throw NetError.message("未知音源类型")
        }
    }

    // MARK: - 歌词

    /// 音源自带歌词：网易云带 `yv=1&ytv=-1` 拿逐字 YRC 与对齐译文；GD / 自定义音源仍是普通 LRC。
    /// 拿不到就返回空数组（调用方还有 AMLL TTML DB 可兜底）。
    static func ownLyrics(song: Song, source: AudioSource) async -> [LyricLine] {
        if source.kind == "netease" {
            let url = "https://music.163.com/api/song/lyric?id=\(song.trackId)&lv=1&kv=1&tv=-1&yv=1&ytv=-1"
            guard let res = try? await Net.get(url, headers: ["Referer": "https://music.163.com/"], timeout: 15),
                  let raw = try? JSONSerialization.jsonObject(with: res.data, options: []),
                  let root = raw as? [String: Any] else { return [] }
            let lrc = lyricField(root, "lrc")
            let tlrc = lyricField(root, "tlyric")
            let yrc = lyricField(root, "yrc")
            let ytlrc = lyricField(root, "ytlrc")
            if !yrc.isEmpty {
                let wordLines = parseYRC(yrc, translations: ytlrc.isEmpty ? tlrc : ytlrc)
                if !wordLines.isEmpty { return wordLines }
            }
            return lrc.isEmpty ? [] : cleanLines(parseLRC(lrc, translations: tlrc))
        }
        if source.kind == "gd" {
            let base = gdBase(source)
            let ms = source.musicSource.isEmpty ? "netease" : source.musicSource
            let url = base + "?types=lyric&source=\(ms)&id=\(song.trackId)"
            guard let res = try? await Net.get(url, timeout: 15),
                  let raw = try? JSONSerialization.jsonObject(with: res.data, options: []),
                  let dict = raw as? [String: Any] else { return [] }
            let lrc = Legado.str(dict["lyric"])
            let tr = Legado.str(dict["tlyric"])
            return lrc.isEmpty ? [] : cleanLines(parseLRC(lrc, translations: tr))
        }
        if source.kind == "custom" && !source.lyricUrl.isEmpty {
            let url = renderCustom(source.lyricUrl, song: song)
            if let res = try? await Net.get(url, timeout: 15), !res.text.isEmpty {
                return cleanLines(parseLRC(res.text))
            }
        }
        return []
    }

    private static func lyricField(_ root: [String: Any], _ key: String) -> String {
        guard let box = root[key] as? [String: Any] else { return "" }
        return Legado.str(box["lyric"])
    }

    /// 最后一道兜底：任何来源的歌词都不允许空文本行进播放页
    private static func cleanLines(_ lines: [LyricLine]) -> [LyricLine] {
        lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// 歌曲在网易云侧的 ID：网易云音源直接取 trackId；GD 聚合音源上游是网易云时也是同一个 ID
    private static func neteaseID(song: Song, source: AudioSource) -> String? {
        let ms = source.musicSource.isEmpty ? "netease" : source.musicSource
        guard source.kind == "netease" || (source.kind == "gd" && ms == "netease") else { return nil }
        let id = song.trackId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, id.allSatisfy({ $0.isNumber }) else { return nil }
        return id
    }

    // MARK: AMLL TTML DB 逐字歌词源（https://github.com/amll-dev/amll-ttml-db）

    /// AMLL TTML DB 是社区维护的 Apple Music 风格 TTML 逐字歌词库。
    /// 有网易云 ID 就按 ID 直取；没有（iTunes / 自定义 / 非网易云上游的 GD）按「歌名 + 歌手」搜一次。
    /// 任何失败都返回 nil，歌词只是增强项绝不影响播放；总耗时用 withTimeout 封顶。
    static func amllLyrics(song: Song, source: AudioSource) async -> [LyricLine]? {
        await withTimeout(seconds: 10) {
            if let ncm = neteaseID(song: song, source: source) {
                return await amllLyricsByNCM(ncm)
            }
            return await amllLyricsBySearch(song: song)
        }
    }

    /// 给异步查询加总超时：超时按「没有结果」处理，避免慢网络拖住歌词升级
    private static func withTimeout<T: Sendable>(seconds: Double, _ op: @escaping @Sendable () async -> T?) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await op() }
            group.addTask {
                _ = try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                return nil
            }
            let first: T? = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// 按网易云 ID 取 TTML：官方 API → 国内镜像 → jsDelivr → GitHub raw。
    /// 任一源明确返回 404 就说明曲库没有这首歌，立即停止；只有网络错误 / 超时才换下一个源。
    private static func amllLyricsByNCM(_ ncmId: String) async -> [LyricLine]? {
        guard !ncmId.isEmpty, ncmId.allSatisfy({ $0.isNumber }) else { return nil }
        do {
            let res = try await Net.get("https://api.amll.dev/v1/lyrics/get?ncmMusicId=\(ncmId)", timeout: 5)
            if let raw = try? JSONSerialization.jsonObject(with: res.data, options: []) as? [String: Any],
               let data = raw["data"] as? [String: Any],
               let ttml = data["lyrics"] as? String, !ttml.isEmpty {
                let lines = cleanLines(parseTTML(ttml))
                if !lines.isEmpty { return lines }
            }
        } catch NetError.http(404) {
            return nil
        } catch {
            // 官方 API 不通（网络 / 超时）：继续走镜像
        }
        let mirrors = [
            "https://amll-ttml-db.gbclstudio.cn/ncm-lyrics/\(ncmId).ttml",
            "https://amll-ttml-db.stevexmh.net/ncm/\(ncmId)",
            "https://amll.mirror.dimeta.top/api/db/ncm-lyrics/\(ncmId).ttml",
            "https://cdn.jsdelivr.net/gh/amll-dev/amll-ttml-db@main/ncm-lyrics/\(ncmId).ttml",
            "https://raw.githubusercontent.com/amll-dev/amll-ttml-db/main/ncm-lyrics/\(ncmId).ttml"
        ]
        guard let text = await fetchAMLLText(mirrors) else { return nil }
        let lines = cleanLines(parseTTML(text))
        return lines.isEmpty ? nil : lines
    }

    /// 依次尝试若干镜像地址；404 立刻判「曲库没有」，网络错误 / 超时换下一个；被取消时立刻停
    private static func fetchAMLLText(_ urls: [String]) async -> String? {
        for url in urls {
            if Task.isCancelled { return nil }
            do {
                let res = try await Net.get(url, timeout: 5)
                if !res.text.isEmpty { return res.text }
            } catch NetError.http(404) {
                return nil
            } catch {
                continue
            }
        }
        return nil
    }

    /// 没有平台 ID 时按「歌名 + 歌手」在 AMLL 库里搜一次。
    /// 只有歌名归一化后完全一致、歌手也对得上才采用，避免抓到同名不同歌。
    private static func amllLyricsBySearch(song: Song) async -> [LyricLine]? {
        let name = song.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let artist = song.artist.components(separatedBy: " / ").first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = "api.amll.dev"
        comps.path = "/v1/lyrics/search"
        // 注意：该接口带上 artistName 会直接返回空列表，所以只传歌名，歌手在本地过滤
        comps.queryItems = [URLQueryItem(name: "musicName", value: name), URLQueryItem(name: "pageSize", value: "8")]
        guard let url = comps.url?.absoluteString else { return nil }
        do {
            let res = try await Net.get(url, timeout: 5)
            guard let raw = try? JSONSerialization.jsonObject(with: res.data, options: []) as? [String: Any],
                  let data = raw["data"] as? [String: Any],
                  let list = data["items"] as? [[String: Any]] else { return nil }
            let wantTitle = normKey(name)
            let wantArtist = normKey(song.artist)
            var picked: [String: Any]?
            for item in list {
                let titles = (item["musicNames"] as? [String]) ?? []
                guard titles.contains(where: { normKey($0) == wantTitle }) else { continue }
                let artists = (item["artistNames"] as? [String]) ?? []
                let artistOK = artist.isEmpty || artists.contains(where: { a in
                    let na = normKey(a)
                    return !na.isEmpty && (wantArtist.contains(na) || na.contains(wantArtist))
                })
                if artistOK { picked = item; break }
            }
            guard let item = picked else { return nil }
            if let ttml = item["lyrics"] as? String, !ttml.isEmpty {
                let lines = cleanLines(parseTTML(ttml))
                if !lines.isEmpty { return lines }
            }
            guard let file = item["filename"] as? String, !file.isEmpty else { return nil }
            let q = file.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? file
            if let r = try? await Net.get("https://api.amll.dev/v1/lyrics/get?filename=\(q)", timeout: 5),
               let raw = try? JSONSerialization.jsonObject(with: r.data, options: []) as? [String: Any],
               let data = raw["data"] as? [String: Any],
               let ttml = data["lyrics"] as? String, !ttml.isEmpty {
                let lines = cleanLines(parseTTML(ttml))
                if !lines.isEmpty { return lines }
            }
            let mirrors = [
                "https://cdn.jsdelivr.net/gh/amll-dev/amll-ttml-db@main/raw-lyrics/\(file)",
                "https://raw.githubusercontent.com/amll-dev/amll-ttml-db/main/raw-lyrics/\(file)"
            ]
            guard let text = await fetchAMLLText(mirrors) else { return nil }
            let lines = cleanLines(parseTTML(text))
            return lines.isEmpty ? nil : lines
        } catch {
            return nil
        }
    }

    /// 归一化歌名 / 歌手用于比对：小写 + 只保留字母数字（含中日韩文字，去掉空格与标点）
    private static func normKey(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in s.lowercased().unicodeScalars where CharacterSet.alphanumerics.contains(u) {
            out.append(u)
        }
        return String(out)
    }

    // MARK: 逐字歌词解析

    /// TTML 时间：`hh:mm:ss.SSS` / `mm:ss.SSS` / 纯秒数（可带 s 后缀）
    static func parseTTMLTime(_ raw: String) -> Double? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasSuffix("s") { s.removeLast() }
        if s.isEmpty { return nil }
        var total = 0.0
        for part in s.split(separator: ":") {
            guard let v = Double(part) else { return nil }
            total = total * 60 + v
        }
        return total
    }

    /// 解析 AMLL TTML DB 的 TTML 歌词文本
    static func parseTTML(_ xml: String) -> [LyricLine] {
        guard let data = xml.data(using: .utf8), !data.isEmpty else { return [] }
        let delegate = TTMLParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.lines.sorted { $0.time < $1.time }
    }

    /// 网易云逐字歌词 YRC（QQ 音乐 QRC 同构）：`[行开始ms,行时长ms](音节开始ms,时长ms,0)文本...`
    /// 时间戳是绝对毫秒；音节文本跟在对应时间戳之后（QRC 少末尾那个 0，这里统一按「元组 + 其后文本」拆）。
    /// 译文（ytlrc）是普通 LRC，按行时间就近贴到对应行。
    static func parseYRC(_ text: String, translations: String = "") -> [LyricLine] {
        struct YRCTuple {
            let lo: String.Index
            let hi: String.Index
            let start: Double
            let dur: Double
        }
        var lines: [LyricLine] = []
        for rawLine in text.components(separatedBy: .newlines) {
            let row = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard row.hasPrefix("["), let close = row.firstIndex(of: "]") else { continue }
            let head = row[row.index(after: row.startIndex)..<close].split(separator: ",")
            guard let startRaw = head.first.flatMap({ Double($0) }) else { continue }
            let lineStart = startRaw / 1000.0
            let lineDur = head.count > 1 ? (Double(head[1]) ?? 0) / 1000.0 : 0
            let body = row[row.index(after: close)...]
            var tuples: [YRCTuple] = []
            var i = body.startIndex
            while i < body.endIndex {
                if body[i] == "(" {
                    var j = body.index(after: i)
                    var nums: [Double] = []
                    var cur = ""
                    var ok = true
                    while j < body.endIndex, body[j] != ")" {
                        let ch = body[j]
                        if ch == "," {
                            if let v = Double(cur) { nums.append(v) } else { ok = false; break }
                            cur = ""
                        } else if ch.isNumber {
                            cur.append(ch)
                        } else {
                            ok = false
                            break
                        }
                        j = body.index(after: j)
                    }
                    if ok, j < body.endIndex, body[j] == ")", !cur.isEmpty, let last = Double(cur), nums.count == 1 || nums.count == 2 {
                        nums.append(last)
                        let hi = body.index(after: j)
                        tuples.append(YRCTuple(lo: i, hi: hi, start: nums[0] / 1000.0, dur: nums[1] / 1000.0))
                        i = hi
                        continue
                    }
                }
                i = body.index(after: i)
            }
            guard !tuples.isEmpty else { continue }
            var words: [LyricWord] = []
            for (k, tp) in tuples.enumerated() {
                let textEnd = k + 1 < tuples.count ? tuples[k + 1].lo : body.endIndex
                let seg = String(body[tp.hi..<textEnd])
                words.append(LyricWord(text: seg, start: tp.start, end: tp.start + max(0, tp.dur)))
            }
            while let last = words.last, last.text.trimmingCharacters(in: .whitespaces).isEmpty { words.removeLast() }
            guard !words.isEmpty else { continue }
            let tailTrim = words[words.count - 1].text.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            words[words.count - 1].text = tailTrim
            let joined = words.map { $0.text }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !joined.isEmpty else { continue }
            let timed = words.contains { $0.end > $0.start + 0.001 }
            if !timed && lineDur <= 0.001 { continue }
            let lastEnd = words.last?.end ?? lineStart
            let end = max(lineStart + max(0, lineDur), lastEnd)
            // 制作名单不删：打上 isCredit 标记留在时间轴里，播放页只隐藏显示
            lines.append(LyricLine(time: lineStart, text: joined, words: words, endTime: end, isCredit: isCreditLine(joined)))
        }
        lines.sort { $0.time < $1.time }
        if !translations.isEmpty { attachTranslations(&lines, from: translations) }
        return lines
    }

    /// 把译文 LRC 按时间就近（±80ms）贴到行上（网易云 ytlrc 与 YRC 行头同源对齐）
    private static func attachTranslations(_ lines: inout [LyricLine], from raw: String) {
        var rows: [(time: Double, text: String)] = []
        for rawLine in raw.components(separatedBy: .newlines) {
            let row = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard row.hasPrefix("[") else { continue }
            var rest = row
            var time: Double?
            while rest.hasPrefix("[") {
                guard let close = rest.firstIndex(of: "]") else { break }
                let tag = String(rest[rest.index(after: rest.startIndex)..<close])
                rest = String(rest[rest.index(after: close)...])
                if time == nil, let t = parseTimeTag(tag) { time = t }
            }
            let text = rest.trimmingCharacters(in: .whitespaces)
            guard let t = time, !text.isEmpty else { continue }
            rows.append((t, text))
        }
        guard !rows.isEmpty else { return }
        rows.sort { $0.time < $1.time }
        var j = 0
        for i in lines.indices {
            let t = lines[i].time
            while j + 1 < rows.count && rows[j + 1].time <= t { j += 1 }
            var best: (time: Double, text: String)?
            if j < rows.count, abs(rows[j].time - t) <= 0.08 { best = rows[j] }
            if j + 1 < rows.count {
                let d = abs(rows[j + 1].time - t)
                if d <= 0.08, best == nil || d < abs((best?.time ?? 0) - t) { best = rows[j + 1] }
            }
            if let b = best { lines[i].translation = b.text }
        }
    }

    static func parseLRC(_ text: String, translations: String = "") -> [LyricLine] {
        var lines = parseRawLines(text)
        if !translations.isEmpty && !lines.isEmpty {
            let tr = parseRawLines(translations)
            var map: [Int: String] = [:]
            for item in tr { map[timeKey(item.time)] = item.text }
            for i in lines.indices {
                if let s = map[timeKey(lines[i].time)] { lines[i].translation = s }
            }
        }
        lines.sort { $0.time < $1.time }
        return lines
    }

    private static func timeKey(_ t: Double) -> Int {
        return Int((t * 100).rounded())
    }

    private static func parseRawLines(_ text: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            var times: [Double] = []
            var rest = line
            while rest.hasPrefix("[") {
                guard let close = rest.firstIndex(of: "]") else { break }
                let tag = String(rest[rest.index(after: rest.startIndex)..<close])
                rest = String(rest[rest.index(after: close)...])
                if let t = parseTimeTag(tag) { times.append(t) }
            }
            let textOut = rest.trimmingCharacters(in: .whitespaces)
            if textOut.isEmpty || times.isEmpty { continue }
            // 制作名单不删：打上 isCredit 标记留在时间轴里，播放页只隐藏显示
            let credit = isCreditLine(textOut)
            for t in times { lines.append(LyricLine(time: t, text: textOut, isCredit: credit)) }
        }
        return lines
    }

    /// 判断一行是不是制作名单（作词 / 作曲 / 编曲 / 制作人 / 混音工程师 / 母带工程师 / Producer 等）。
    /// 只识别「角色：内容」结构：取第一个冒号前的角色名，长度短且含制作相关关键词才算；
    /// 歌词正文里偶尔出现的冒号不受影响。命中后由解析层打 isCredit 标记，不丢时间轴，只在播放页隐藏。
    static func isCreditLine(_ text: String) -> Bool {
        let compact = text.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\t", with: "")
            .replacingOccurrences(of: "\u{3000}", with: "")
        guard let colonIdx = compact.firstIndex(where: { $0 == ":" || $0 == "：" }) else { return false }
        let role = String(compact[..<colonIdx])
        guard !role.isEmpty, role.count <= 20 else { return false }
        // 单字只做整词匹配，避免误伤正文
        if role == "词" || role == "曲" { return true }
        let zhKeys = ["作词", "填词", "词曲", "作曲", "谱曲", "编曲", "制作", "监制", "出品", "发行",
                      "混音", "母带", "录音", "和声", "吉他", "贝斯", "鼓", "键盘", "弦乐", "钢琴",
                      "人声", "后期", "企划", "统筹", "策划", "音乐", "伴奏", "演唱", "原唱", "翻唱",
                      "混缩", "工程师", "设计", "封面"]
        if zhKeys.contains(where: { role.contains($0) }) { return true }
        let en = role.lowercased()
        if en == "op" || en == "sp" || en == "isrc" { return true }
        let enKeys = ["producer", "produced", "composer", "lyricist", "lyrics", "arranger", "arranged",
                      "mixing", "mix", "mastering", "master", "recording", "engineer", "vocal",
                      "guitar", "bass", "drum", "keyboard", "piano", "string", "studio", "artwork",
                      "design", "publisher", "publishing", "a&r"]
        return enKeys.contains(where: { en.contains($0) })
    }

    static func parseTimeTag(_ tag: String) -> Double? {
        let parts = tag.split(separator: ":")
        if parts.count < 2 { return nil }
        guard let minutes = Double(parts[0]) else { return nil }
        guard let seconds = Double(parts[1]) else { return nil }
        return minutes * 60 + seconds
    }
}

// MARK: - AMLL TTML 逐字歌词解析（XMLParser 委托）
//
// TTML 结构（AMLL TTML DB / Apple Music 歌词）：
//   <p begin="00:29.231" end="00:32.723" ttm:agent="v1">
//     <span begin="00:29.231" end="00:29.692">故</span><span begin="00:29.692" end="00:30.057">事</span> ...
//     <span ttm:role="x-translation" xml:lang="zh-CN">故事的小黄花</span>
//     <span ttm:role="x-bg" begin="..." end="..."><span begin="..">和声</span></span>
//   </p>
// 每个 <p> 是一行；没有 role 的 <span> 是逐字音节；x-translation 是译文；x-bg（和声）/ x-roman（音译）不进正文。
private final class TTMLParserDelegate: NSObject, XMLParserDelegate {
    struct Frame {
        let name: String
        let role: String?
        var text: String
    }

    private(set) var lines: [LyricLine] = []
    private var stack: [Frame] = []
    private var inP = false
    private var lineBegin: Double?
    private var lineEnd: Double?
    private var wordBegin: Double?
    private var wordEnd: Double?
    private var words: [LyricWord] = []
    private var translation: String = ""
    private var spacer: String = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let role = attributeDict["ttm:role"] ?? attributeDict["role"]
        if elementName == "p" {
            inP = true
            lineBegin = attributeDict["begin"].flatMap { AudioService.parseTTMLTime($0) }
            lineEnd = attributeDict["end"].flatMap { AudioService.parseTTMLTime($0) }
            words = []
            translation = ""
            spacer = ""
            stack = [Frame(name: "p", role: nil, text: "")]
            return
        }
        guard inP else {
            stack.append(Frame(name: elementName, role: role, text: ""))
            return
        }
        if elementName == "span" {
            let insideRole = stack.contains { $0.role != nil }
            // 上一个音节之后的空白（英文词间空格）归属到上一个音节，保证整行文本与逐字拼接一致
            if !spacer.isEmpty, !words.isEmpty, !insideRole {
                words[words.count - 1].text += spacer
            }
            spacer = ""
            if insideRole {
                stack.append(Frame(name: "span", role: "nested", text: ""))
                return
            }
            if role == nil {
                wordBegin = attributeDict["begin"].flatMap { AudioService.parseTTMLTime($0) }
                wordEnd = attributeDict["end"].flatMap { AudioService.parseTTMLTime($0) }
                stack.append(Frame(name: "span", role: nil, text: ""))
            } else {
                stack.append(Frame(name: "span", role: role, text: ""))
            }
            return
        }
        stack.append(Frame(name: elementName, role: role, text: ""))
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard let top = stack.last else { return }
        if top.name == "p" {
            spacer += string
        } else if top.name == "span" {
            stack[stack.count - 1].text += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard inP, let frame = stack.popLast() else { return }
        if elementName == "span" {
            if frame.role == nil {
                let text = frame.text
                if !text.isEmpty {
                    let s = wordBegin ?? lineBegin ?? 0
                    let e = wordEnd ?? s
                    words.append(LyricWord(text: text, start: s, end: e))
                }
            } else if frame.role == "x-translation" {
                let t = frame.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if translation.isEmpty, !t.isEmpty { translation = t }
            }
            return
        }
        if elementName == "p" {
            inP = false
            finishLine()
        }
    }

    private func finishLine() {
        let joined = words.map { $0.text }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        defer {
            words = []
            translation = ""
            spacer = ""
        }
        guard !joined.isEmpty, !words.isEmpty else { return }
        let first = words[0].start
        let last = words[words.count - 1].end
        let begin = lineBegin ?? first
        let end = max(max(lineEnd ?? 0, last), begin)
        // 制作名单不删：打上 isCredit 标记留在时间轴里，播放页只隐藏显示
        lines.append(LyricLine(time: begin, text: joined, translation: translation, words: words, endTime: end, isCredit: AudioService.isCreditLine(joined)))
    }
}

// MARK: - 全局音频播放器

/// 仅承载播放进度的轻量模型：周期定时器只更新它，不触发 AudioPlayer.objectWillChange，
/// 因此迷你播放器、歌曲列表等不关心进度的视图不会每 0.5 秒重绘。
final class PlaybackClock: ObservableObject {
    @Published var time: Double = 0
}

/// 播放内核已换成 AudioStreaming（https://github.com/dimitris-c/AudioStreaming ，MIT）：
/// 底层是 AVAudioEngine + 流式解码，不再使用 AVPlayer。
/// 对界面层暴露的属性与方法保持原样，界面层不需要改动。
final class AudioPlayer: ObservableObject {
    @Published var current: Song?
    @Published var isPlaying = false
    /// 仅保存切歌 / seek / 播放结束等离散进度快照；周期进度走 `clock`
    @Published var progress: Double = 0
    @Published var duration: Double = 0
    @Published var loading = false
    @Published var errorText: String?
    @Published var lyrics: [LyricLine] = []
    /// 当前解析到的播放地址（用于播放页音质徽章判断）
    @Published var streamURL: String = ""
    @Published var queue: [Song] = []
    @Published var queueIndex: Int = 0
    /// 0 顺序 / 1 单曲 / 2 随机
    @Published var playMode: Int = 0

    let clock = PlaybackClock()

    private let engine: AudioStreaming.AudioPlayer
    private weak var store: AppStore?
    private var loadToken: Int = 0
    /// seek 后短时间内把界面时间钉在目标值，等引擎进度追上来再交还
    private var pendingSeekTarget: Double?
    private var seekHoldUntil: Date = .distantPast
    /// 交给引擎的当前条目 key（AudioStreaming 用 url.absoluteString 作为 entryId）
    private var currentEntryKey: String = ""
    private var currentEngineURL: URL?
    private var trackStartedAt: Date = .distantPast
    private var errorReportedForTrack = false
    /// 连续失败计数：防止整队列都播不了时无限跳歌
    private var failureStreak: Int = 0
    private var autoSkipWork: DispatchWorkItem?
    private var lastArtworkKey: String = ""
    private var lastElapsedPushed: Double = -1
    /// 锁屏 / 控制中心封面
    private var artworkImage: UIImage?
    private var artworkTask: Task<Void, Never>?
    private var progressTask: Task<Void, Never>?
    private var mediaServicesObserver: NSObjectProtocol?
    private var didConfigureRemote = false

    init() {
        let session = AVAudioSession.sharedInstance()
        // 先声明为 playback 类别：否则锁屏、控制中心拿不到播放权，也收不到远程控制事件
        try? session.setCategory(.playback, mode: .default, options: [])
        let hardwareRate = session.sampleRate
        let configuration = AudioPlayerConfiguration(
            flushQueueOnSeek: true,
            bufferSizeInSeconds: 10,
            secondsRequiredToStartPlaying: 1,
            gracePeriodAfterSeekInSeconds: 0.5,
            secondsRequiredToStartPlayingAfterBufferUnderrun: 1,
            outputSampleRate: hardwareRate > 0 ? hardwareRate : 44100,
            enableLogs: false,
            assumeEncoderDelay: false,
            outputMode: .remoteIO
        )
        engine = AudioStreaming.AudioPlayer(configuration: configuration)
        engine.delegate = self
        startProgressLoop()
        configureRemoteCommands()
        mediaServicesObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleMediaServicesReset() }
        }
    }

    deinit {
        autoSkipWork?.cancel()
        artworkTask?.cancel()
        progressTask?.cancel()
        if let o = mediaServicesObserver { NotificationCenter.default.removeObserver(o) }
        engine.delegate = nil
        engine.stop()
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.removeTarget(nil)
        center.nextTrackCommand.removeTarget(nil)
        center.previousTrackCommand.removeTarget(nil)
        center.changePlaybackPositionCommand.removeTarget(nil)
    }

    /// 当前实际播放时间（引擎进度为准，进度条读它）
    var currentPlaybackTime: Double {
        if let hold = pendingSeekTarget, Date() < seekHoldUntil { return hold }
        let sec = engine.progress
        if sec.isFinite && sec >= 0 { return sec }
        return clock.time
    }

    // MARK: 进度轮询

    /// 引擎没有 AVPlayer 的 periodicTimeObserver，这里用主线程任务每 0.25 秒读一次进度；
    /// 只写独立的 `clock`，不触碰 AudioPlayer 的 @Published 属性，进度刷新不触发整视图重绘。
    private func startProgressLoop() {
        guard progressTask == nil else { return }
        progressTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    @MainActor
    private func tick() {
        guard current != nil else { return }
        let state = engine.state
        switch state {
        case .playing:
            if loading { loading = false }
            if !isPlaying {
                isPlaying = true
                refreshNowPlayingInfo()
            }
        case .paused:
            if loading { loading = false }
            if isPlaying {
                isPlaying = false
                refreshNowPlayingInfo()
            }
        case .error:
            if loading { loading = false }
            if isPlaying { isPlaying = false }
        default:
            break
        }
        let raw = engine.progress
        var t = raw.isFinite && raw >= 0 ? raw : 0
        if let hold = pendingSeekTarget {
            if Date() < seekHoldUntil && abs(t - hold) > 1.0 {
                t = hold
            } else {
                pendingSeekTarget = nil
            }
        }
        // 引擎在「估算时长比实际进度短」时会把 duration 报成当前进度（每 0.25 秒都在涨）。
        // 这里只接受真正大于进度（真实时长）且变化明显的新时长：否则每 tick 写一次 @Published duration，
        // 会让所有监听 player 的视图（迷你播放条 / 列表 / TabView）每 0.25 秒整页重绘，封面跟着闪。
        let engineDuration = engine.duration
        if engineDuration.isFinite, engineDuration > 0, engineDuration > t + 1.0, abs(engineDuration - duration) > 0.5 {
            duration = engineDuration
            refreshNowPlayingInfo()
        }
        if state == .playing && t > 1 {
            failureStreak = 0
        }
        if abs(t - clock.time) > 0.001 {
            clock.time = t
        }
        pushElapsedToSystem(t)
        // 地址解析成功但流一直没有开始（网络层失败会被库内部无限重试）：超时兜底跳下一首
        if loading && Date().timeIntervalSince(trackStartedAt) > 12 {
            handleTrackFailure("加载超时")
        }
    }

    // MARK: 播放控制

    @MainActor
    func play(_ song: Song, store: AppStore) async {
        queue = [song]
        queueIndex = 0
        failureStreak = 0
        await start(song, store: store)
    }

    @MainActor
    func playList(_ songs: [Song], at index: Int, store: AppStore) async {
        guard songs.indices.contains(index) else { return }
        queue = songs
        queueIndex = index
        failureStreak = 0
        await start(songs[index], store: store)
    }

    @MainActor
    func start(_ song: Song, store: AppStore) async {
        self.store = store
        loadToken &+= 1
        let token = loadToken
        autoSkipWork?.cancel()
        loading = true
        errorText = nil
        lyrics = []
        isPlaying = false
        current = song
        duration = max(song.duration, 0)
        progress = 0
        clock.time = 0
        streamURL = ""
        pendingSeekTarget = nil
        seekHoldUntil = .distantPast
        lastElapsedPushed = -1
        trackStartedAt = Date()
        errorReportedForTrack = false
        currentEntryKey = ""
        currentEngineURL = nil
        // 先停掉旧流（旧条目的结束回调因 entryId 不匹配会被过滤），再解析新地址
        engine.stop()
        refreshNowPlayingInfo()
        loadArtwork(for: song, token: token)
        do {
            guard let src = store.state.audioSources.first(where: { $0.id == song.sourceId }) else {
                throw NetError.message("找不到该歌曲对应的音源")
            }
            let urlString = try await AudioService.playURL(song: song, source: src)
            guard token == loadToken else { return }
            guard let url = Self.playableURL(urlString) else {
                throw NetError.message("播放地址无效")
            }
            streamURL = urlString
            currentEngineURL = url
            currentEntryKey = url.absoluteString
            activateSession()
            // 引擎按 URL 新建条目并从头读流；进度轮询读的是引擎当前条目的进度，切歌后自动跟到新歌
            engine.play(url: url)
            refreshNowPlayingInfo()
            store.addRecentSong(song)
            // 歌词：先取音源自带歌词（网易云逐字 YRC / 普通 LRC）立即显示；
            // 同时并行查 AMLL TTML DB（逐字更准），拿到了逐字版本（或原本没歌词）就升级。
            // 任何一步为空 / 失败都只是「歌词少一点」，绝不影响播放
            async let amllTask = AudioService.amllLyrics(song: song, source: src)
            let own = await AudioService.ownLyrics(song: song, source: src)
            guard token == loadToken, self.current?.id == song.id else { return }
            if !own.isEmpty { self.lyrics = own }
            let amll = await amllTask
            guard token == loadToken, self.current?.id == song.id else { return }
            if let amll, !amll.isEmpty {
                if amll.contains(where: { !$0.words.isEmpty }) || own.isEmpty {
                    self.lyrics = amll
                }
            }
        } catch {
            guard token == loadToken else { return }
            handleTrackFailure(error.localizedDescription)
        }
    }

    /// 只接受 http/https 且带域名的地址，避免 URL(string:) 造出空地址后引擎直接失败
    private static func playableURL(_ raw: String) -> URL? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let url = URL(string: text) else { return nil }
        let scheme = (url.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https" else { return nil }
        guard let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
    }

    @MainActor
    func toggle() {
        guard !loading else { return }
        setPlaying(!isPlaying)
    }

    /// 统一的播放 / 暂停入口：引擎没在播（停止 / 出错 / 未开始）时点播放就重新走一次加载
    @MainActor
    func setPlaying(_ on: Bool) {
        if on {
            switch engine.state {
            case .playing, .bufferring, .running:
                return
            case .paused:
                activateSession()
                engine.resume()
                isPlaying = true
                refreshNowPlayingInfo()
            case .ready, .stopped, .error, .disposed:
                if let song = current, let st = store {
                    Task { await self.start(song, store: st) }
                }
            }
        } else {
            switch engine.state {
            case .playing, .running:
                engine.pause()
            case .bufferring:
                engine.pause()
                // 刚切歌还没真正出帧（pendingNext 不含 running 位）时引擎会忽略 pause，直接停流
                if engine.state != .paused { engine.stop() }
            default:
                break
            }
            if isPlaying {
                isPlaying = false
                refreshNowPlayingInfo()
            }
        }
    }

    @MainActor
    func seek(_ t: Double, resume: Bool? = nil) {
        guard t.isFinite else { return }
        let upper = duration > 0 ? duration : max(0, t)
        let target = min(max(0, t), upper)
        progress = target
        clock.time = target
        pendingSeekTarget = target
        seekHoldUntil = Date().addingTimeInterval(1.5)
        let state = engine.state
        guard state != .ready, state != .stopped, state != .error, state != .disposed else {
            pendingSeekTarget = nil
            return
        }
        engine.seek(to: target)
        refreshNowPlayingInfo()
    }

    func toggleMode() {
        playMode = (playMode + 1) % 3
    }

    /// 随机播放开关（顺序 ↔ 随机）
    func toggleShuffle() {
        playMode = playMode == 2 ? 0 : 2
    }

    /// 单曲循环开关（顺序 ↔ 单曲）
    func toggleRepeatOne() {
        playMode = playMode == 1 ? 0 : 1
    }

    /// 从播放列表点选某一首（带边界保护）
    @MainActor
    func playQueueItem(at index: Int) {
        guard !queue.isEmpty, queue.indices.contains(index) else { return }
        guard let st = store else { return }
        queueIndex = index
        let song = queue[index]
        Task { await self.start(song, store: st) }
    }

    /// 插入到当前歌曲之后，作为下一首播放
    @MainActor
    func playNext(_ song: Song) {
        guard !queue.isEmpty else {
            queue = [song]
            queueIndex = 0
            if let st = store {
                Task { await self.start(song, store: st) }
            }
            return
        }
        let idx = min(max(queueIndex, 0), queue.count - 1)
        let insertAt = min(idx + 1, queue.count)
        queue.insert(song, at: insertAt)
    }

    @MainActor
    func next() {
        guard !queue.isEmpty else {
            restartCurrent()
            return
        }
        let count = queue.count
        let idx = min(max(queueIndex, 0), count - 1)
        if playMode == 2 {
            guard count > 1 else {
                restartCurrent()
                return
            }
            var target = Int.random(in: 0..<count)
            if target == idx { target = (target + 1) % count }
            switchToQueueItem(at: target)
        } else {
            let target = idx + 1
            if target < count {
                switchToQueueItem(at: target)
            } else {
                // 已是最后一首：不越界，重播本曲
                restartCurrent()
            }
        }
    }

    @MainActor
    func prev() {
        guard !queue.isEmpty else {
            restartCurrent()
            return
        }
        let count = queue.count
        let idx = min(max(queueIndex, 0), count - 1)
        let target = idx - 1
        if target >= 0 {
            switchToQueueItem(at: target)
        } else {
            // 已是第一首：不越界，重播本曲
            restartCurrent()
        }
    }

    @MainActor
    private func switchToQueueItem(at index: Int) {
        guard !queue.isEmpty, queue.indices.contains(index) else { return }
        guard let st = store else { return }
        queueIndex = index
        let song = queue[index]
        Task { await self.start(song, store: st) }
    }

    /// 重播当前曲目：引擎还在播 / 暂停时直接 seek(0)；已停止 / 出错则按原地址重新起播
    @MainActor
    private func restartCurrent() {
        guard current != nil else { return }
        switch engine.state {
        case .playing, .paused, .bufferring, .running:
            progress = 0
            clock.time = 0
            pendingSeekTarget = 0
            seekHoldUntil = Date().addingTimeInterval(1.2)
            engine.seek(to: 0)
            refreshNowPlayingInfo()
        default:
            replayCurrent()
        }
    }

    /// 用上次解析到的地址从头重播当前曲目（单曲循环 / 队列首尾重播），不重新请求地址和歌词
    @MainActor
    private func replayCurrent() {
        guard let url = currentEngineURL else {
            if let song = current, let st = store {
                Task { await self.start(song, store: st) }
            }
            return
        }
        autoSkipWork?.cancel()
        loading = true
        errorText = nil
        isPlaying = false
        progress = 0
        clock.time = 0
        pendingSeekTarget = nil
        seekHoldUntil = .distantPast
        lastElapsedPushed = -1
        trackStartedAt = Date()
        errorReportedForTrack = false
        currentEntryKey = url.absoluteString
        activateSession()
        engine.play(url: url)
        refreshNowPlayingInfo()
    }

    @MainActor
    private func handleMediaServicesReset() {
        activateSession()
        guard current != nil else { return }
        replayCurrent()
    }

    @MainActor
    private func handlePlaybackEnded() {
        if playMode == 1 {
            replayCurrent()
            return
        }
        guard !queue.isEmpty else {
            isPlaying = false
            refreshNowPlayingInfo()
            return
        }
        let count = queue.count
        let idx = min(max(queueIndex, 0), count - 1)
        if playMode == 2 {
            if count > 1 {
                next()
            } else {
                replayCurrent()
            }
        } else if idx + 1 < count {
            switchToQueueItem(at: idx + 1)
        } else {
            // 顺序播放到队列末尾：停止，不越界
            isPlaying = false
            progress = duration
            clock.time = duration
            refreshNowPlayingInfo()
        }
    }

    // MARK: - 失败兜底：不崩、不静默停在 0:00

    /// 单曲加载 / 播放失败：提示 + 自动跳下一首（整队都失败则停下）
    @MainActor
    private func handleTrackFailure(_ reason: String?) {
        guard !errorReportedForTrack else { return }
        errorReportedForTrack = true
        loading = false
        isPlaying = false
        var message = "播放失败"
        if let r = reason?.trimmingCharacters(in: .whitespacesAndNewlines), !r.isEmpty {
            message = r
        }
        errorText = message
        let name = current?.name ?? "当前歌曲"
        store?.showToast("\(name)：\(message)，自动跳到下一首")
        refreshNowPlayingInfo()
        scheduleAutoSkip(after: 0.7)
    }

    @MainActor
    private func scheduleAutoSkip(after seconds: Double) {
        autoSkipWork?.cancel()
        failureStreak += 1
        // 整个队列都失败时不再无限跳歌，避免把用户甩进死循环
        let limit = max(queue.count, 1)
        guard failureStreak <= limit else {
            errorText = "当前列表的歌曲都无法播放"
            store?.showToast("当前列表的歌曲都无法播放")
            loading = false
            isPlaying = false
            return
        }
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self = self, !self.loading else { return }
                guard self.queue.count > 1 else {
                    self.isPlaying = false
                    return
                }
                self.next()
            }
        }
        autoSkipWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.2, seconds), execute: work)
    }

    // MARK: - 系统播放信息（锁屏 / 控制中心）

    /// 锁屏与控制中心的元信息：标题、歌手、时长、封面、进度、播放状态
    func refreshNowPlayingInfo() {
        var info: [String: Any] = [:]
        if let s = current {
            info[MPMediaItemPropertyTitle] = s.name.isEmpty ? "未知歌曲" : s.name
            info[MPMediaItemPropertyArtist] = s.artist.isEmpty ? "未知歌手" : s.artist
            if !s.album.isEmpty { info[MPMediaItemPropertyAlbumTitle] = s.album }
            if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0, currentPlaybackTime)
            info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
            info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
            info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
            if let img = artworkImage, img.size.width > 0 {
                info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
            }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info.isEmpty ? nil : info
        if current == nil {
            MPNowPlayingInfoCenter.default().playbackState = .stopped
        } else {
            MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        }
    }

    /// 定时器里低频（约 2 秒一次）推进锁屏进度，不触碰任何 @Published
    private func pushElapsedToSystem(_ sec: Double) {
        guard sec.isFinite, sec >= 0, abs(sec - lastElapsedPushed) >= 2 else { return }
        lastElapsedPushed = sec
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = sec
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// 封面：走全局 NSCache，同一 URL 不重复下载；空 URL 直接落到占位，不崩
    @MainActor
    private func loadArtwork(for song: Song, token: Int) {
        artworkTask?.cancel()
        let key = song.cover
        guard !key.isEmpty else {
            artworkImage = nil
            lastArtworkKey = ""
            refreshNowPlayingInfo()
            return
        }
        if key == lastArtworkKey, artworkImage != nil {
            refreshNowPlayingInfo()
            return
        }
        lastArtworkKey = key
        artworkImage = ImageMemoryCache.shared.image(for: key)
        refreshNowPlayingInfo()
        guard artworkImage == nil, let url = URL(string: key) else { return }
        artworkTask = Task { @MainActor [weak self] in
            var image: UIImage?
            if let (data, _) = try? await URLSession.shared.data(from: url) {
                image = UIImage(data: data)
            }
            guard let self = self, !Task.isCancelled, self.loadToken == token, self.lastArtworkKey == key else { return }
            if let img = image {
                ImageMemoryCache.shared.store(img, for: key)
            }
            self.artworkImage = image
            self.refreshNowPlayingInfo()
        }
    }

    // MARK: - 远程控制（锁屏 / 耳机 / 控制中心）

    private func configureRemoteCommands() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.didConfigureRemote else { return }
            self.didConfigureRemote = true
            let c = MPRemoteCommandCenter.shared()
            c.playCommand.isEnabled = true
            c.pauseCommand.isEnabled = true
            c.togglePlayPauseCommand.isEnabled = true
            c.nextTrackCommand.isEnabled = true
            c.previousTrackCommand.isEnabled = true
            c.changePlaybackPositionCommand.isEnabled = true

            c.playCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.setPlaying(true) }
                return .success
            }
            c.pauseCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.setPlaying(false) }
                return .success
            }
            c.togglePlayPauseCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.toggle() }
                return .success
            }
            c.nextTrackCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.next() }
                return .success
            }
            c.previousTrackCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.prev() }
                return .success
            }
            c.changePlaybackPositionCommand.addTarget { [weak self] event in
                guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
                let pos = e.positionTime
                Task { @MainActor in self?.seek(pos, resume: nil) }
                return .success
            }
        }
    }

    // MARK: - 引擎状态同步

    @MainActor
    private func applyEngineState(_ newState: AudioPlayerState) {
        guard current != nil else { return }
        switch newState {
        case .playing:
            if loading { loading = false }
            if !isPlaying {
                isPlaying = true
                refreshNowPlayingInfo()
            }
        case .paused:
            if loading { loading = false }
            if isPlaying {
                isPlaying = false
                refreshNowPlayingInfo()
            }
        case .error:
            if loading { loading = false }
            if isPlaying { isPlaying = false }
        case .stopped, .ready, .disposed:
            // 自然播完的 .stopped 由 audioPlayerDidFinishPlaying 统一推进队列，这里不抢改状态避免按钮闪一下
            break
        case .bufferring, .running:
            break
        }
    }
}

// MARK: - AudioStreaming 引擎回调

extension AudioPlayer: AudioStreaming.AudioPlayerDelegate {
    func audioPlayerDidStartPlaying(player: AudioStreaming.AudioPlayer, with entryId: AudioEntryId) {
        let key = entryId.id
        Task { @MainActor [weak self] in
            guard let self = self, key == self.currentEntryKey else { return }
            if self.loading { self.loading = false }
            if !self.isPlaying {
                self.isPlaying = true
                self.refreshNowPlayingInfo()
            }
        }
    }

    func audioPlayerDidFinishBuffering(player: AudioStreaming.AudioPlayer, with entryId: AudioEntryId) {}

    func audioPlayerStateChanged(player: AudioStreaming.AudioPlayer, with newState: AudioPlayerState, previous: AudioPlayerState) {
        Task { @MainActor [weak self] in
            self?.applyEngineState(newState)
        }
    }

    func audioPlayerDidFinishPlaying(player: AudioStreaming.AudioPlayer, entryId: AudioEntryId, stopReason: AudioPlayerStopReason, progress: Double, duration: Double) {
        let key = entryId.id
        let endedAt = progress
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            // 只有「当前条目自然播完」才推进队列；切歌 / 手动 stop 带的是 userAction / none，直接忽略
            guard key == self.currentEntryKey, stopReason == .eof else { return }
            // 刚切歌时旧条目可能带着 eof 回调过来，进度还在开头的忽略
            guard endedAt > 0.3 else { return }
            self.handlePlaybackEnded()
        }
    }

    func audioPlayerUnexpectedError(player: AudioStreaming.AudioPlayer, error: AudioPlayerError) {
        let message = error.errorDescription ?? error.localizedDescription
        Task { @MainActor [weak self] in
            self?.handleTrackFailure(message)
        }
    }

    func audioPlayerDidCancel(player: AudioStreaming.AudioPlayer, queuedItems: [AudioEntryId]) {}

    func audioPlayerDidReadMetadata(player: AudioStreaming.AudioPlayer, metadata: [String: String]) {}
}
