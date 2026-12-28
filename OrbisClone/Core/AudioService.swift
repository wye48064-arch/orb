import Foundation
import AVFoundation
import MediaPlayer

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

    static func lyric(song: Song, source: AudioSource) async -> String {
        if source.kind == "netease" {
            let url = "https://music.163.com/api/song/lyric?id=\(song.trackId)&lv=1&kv=1&tv=-1"
            if let res = try? await Net.get(url, headers: ["Referer": "https://music.163.com/"], timeout: 15),
               let raw = try? JSONSerialization.jsonObject(with: res.data, options: []),
               let root = raw as? [String: Any],
               let lrc = root["lrc"] as? [String: Any] {
                return Legado.str(lrc["lyric"])
            }
            return ""
        }
        if source.kind == "gd" {
            let base = gdBase(source)
            let ms = source.musicSource.isEmpty ? "netease" : source.musicSource
            let url = base + "?types=lyric&source=\(ms)&id=\(song.trackId)"
            if let res = try? await Net.get(url, timeout: 15),
               let raw = try? JSONSerialization.jsonObject(with: res.data, options: []),
               let dict = raw as? [String: Any] {
                return Legado.str(dict["lyric"])
            }
            return ""
        }
        if source.kind == "custom" && !source.lyricUrl.isEmpty {
            let url = renderCustom(source.lyricUrl, song: song)
            if let res = try? await Net.get(url, timeout: 15) { return res.text }
        }
        return ""
    }

    static func parseLRC(_ text: String) -> [LyricLine] {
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
            for t in times { lines.append(LyricLine(time: t, text: textOut)) }
        }
        lines.sort { $0.time < $1.time }
        return lines
    }

    static func parseTimeTag(_ tag: String) -> Double? {
        let parts = tag.split(separator: ":")
        if parts.count < 2 { return nil }
        guard let minutes = Double(parts[0]) else { return nil }
        guard let seconds = Double(parts[1]) else { return nil }
        return minutes * 60 + seconds
    }
}

// MARK: - 全局音频播放器

final class AudioPlayer: ObservableObject {
    @Published var current: Song?
    @Published var isPlaying = false
    @Published var progress: Double = 0
    @Published var duration: Double = 0
    @Published var loading = false
    @Published var errorText: String?
    @Published var lyrics: [LyricLine] = []
    @Published var queue: [Song] = []
    @Published var queueIndex: Int = 0
    /// 0 顺序 / 1 单曲 / 2 随机
    @Published var playMode: Int = 0

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private weak var store: AppStore?

    init() {
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            if self.playMode == 1 {
                self.seek(0)
                self.player?.play()
                self.isPlaying = true
            } else {
                self.next()
            }
        }
    }

    deinit {
        if let o = timeObserver { player?.removeTimeObserver(o) }
        if let e = endObserver { NotificationCenter.default.removeObserver(e) }
    }

    func play(_ song: Song, store: AppStore) async {
        queue = [song]
        queueIndex = 0
        await start(song, store: store)
    }

    func playList(_ songs: [Song], at index: Int, store: AppStore) async {
        guard songs.indices.contains(index) else { return }
        queue = songs
        queueIndex = index
        await start(songs[index], store: store)
    }

    func start(_ song: Song, store: AppStore) async {
        self.store = store
        loading = true
        errorText = nil
        lyrics = []
        isPlaying = false
        do {
            guard let src = store.state.audioSources.first(where: { $0.id == song.sourceId }) else {
                throw NetError.message("找不到该歌曲对应的音源")
            }
            let urlString = try await AudioService.playURL(song: song, source: src)
            guard let url = URL(string: urlString) else { throw NetError.message("播放地址无效") }
            setupPlayer(url: url, song: song)
            current = song
            loading = false
            player?.play()
            isPlaying = true
            let lrc = await AudioService.lyric(song: song, source: src)
            if !lrc.isEmpty, self.current?.id == song.id {
                self.lyrics = AudioService.parseLRC(lrc)
            }
            store.addRecentSong(song)
        } catch {
            loading = false
            isPlaying = false
            errorText = error.localizedDescription
            current = song
        }
    }

    private func setupPlayer(url: URL, song: Song) {
        try? AVAudioSession.sharedInstance().setActive(true)
        if let o = timeObserver {
            player?.removeTimeObserver(o)
            timeObserver = nil
        }
        let item = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: item)
        p.automaticallyWaitsToMinimizeStalling = true
        player = p
        duration = song.duration > 0 ? song.duration : 0
        progress = 0
        timeObserver = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            guard let self = self else { return }
            let sec = CMTimeGetSeconds(t)
            if sec.isFinite && sec >= 0 { self.progress = sec }
            if let it = p.currentItem {
                let d = CMTimeGetSeconds(it.duration)
                if d.isFinite && d > 0 { self.duration = d }
            }
        }
        var info: [String: Any] = [:]
        info[MPMediaItemPropertyTitle] = song.name
        info[MPMediaItemPropertyArtist] = song.artist
        if song.duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = song.duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func toggle() {
        guard let p = player else { return }
        if isPlaying {
            p.pause()
            isPlaying = false
        } else {
            p.play()
            isPlaying = true
        }
    }

    func seek(_ t: Double) {
        let time = CMTime(seconds: max(0, t), preferredTimescale: 600)
        player?.seek(to: time)
        progress = max(0, t)
    }

    func toggleMode() {
        playMode = (playMode + 1) % 3
    }

    func next() {
        guard !queue.isEmpty else { return }
        if playMode == 2 {
            queueIndex = Int.random(in: 0..<queue.count)
        } else {
            queueIndex = (queueIndex + 1) % queue.count
        }
        guard let st = store else { return }
        let song = queue[queueIndex]
        Task { await self.start(song, store: st) }
    }

    func prev() {
        guard !queue.isEmpty else { return }
        queueIndex = (queueIndex - 1 + queue.count) % queue.count
        guard let st = store else { return }
        let song = queue[queueIndex]
        Task { await self.start(song, store: st) }
    }
}