import Foundation
import AVFoundation
import MediaPlayer
import UIKit
import Combine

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

    /// 网易云翻译歌词（tlyric），其他音源没有译文
    static func lyricTranslation(song: Song, source: AudioSource) async -> String {
        if source.kind == "netease" {
            let url = "https://music.163.com/api/song/lyric?id=\(song.trackId)&lv=-1&tv=-1"
            if let res = try? await Net.get(url, headers: ["Referer": "https://music.163.com/"], timeout: 15),
               let raw = try? JSONSerialization.jsonObject(with: res.data, options: []),
               let root = raw as? [String: Any],
               let tl = root["tlyric"] as? [String: Any] {
                return Legado.str(tl["lyric"])
            }
        }
        return ""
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
            if textOut.isEmpty || times.isEmpty || isCreditLine(textOut) { continue }
            for t in times { lines.append(LyricLine(time: t, text: textOut)) }
        }
        return lines
    }

    /// 过滤歌词文件里的词曲编曲等制作名单，避免没有正文歌词时仍展示名单
    static func isCreditLine(_ text: String) -> Bool {
        let compact = text.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\t", with: "")
        let labels = ["作词", "作曲", "编曲", "制作人", "混音", "母带", "录音", "和声", "监制", "出品", "发行", "词", "曲", "OP", "SP"]
        for label in labels {
            if compact.hasPrefix(label + ":") || compact.hasPrefix(label + "：") {
                return true
            }
        }
        return false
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

/// 仅承载播放进度的轻量模型：周期定时器只更新它，不触发 AudioPlayer.objectWillChange，
/// 因此迷你播放器、歌曲列表等不关心进度的视图不会每 0.5 秒重绘。
final class PlaybackClock: ObservableObject {
    @Published var time: Double = 0
}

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

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    /// 新 item 的状态观察：加载失败时用它兜底跳歌，避免静默停在 0:00
    private var itemStatusObservation: NSKeyValueObservation?
    private weak var store: AppStore?
    private var loadToken: Int = 0
    private var pendingSeekTarget: Double?
    /// 连续失败计数：防止整队列都播不了时无限跳歌
    private var failureStreak: Int = 0
    private var autoSkipWork: DispatchWorkItem?
    private var lastArtworkKey: String = ""
    private var lastElapsedPushed: Double = -1
    /// 锁屏 / 控制中心封面
    private var artworkImage: UIImage?
    private var artworkTask: Task<Void, Never>?
    private var didConfigureRemote = false

    init() {
        // 先声明为 playback 类别：否则锁屏、控制中心拿不到播放权，也收不到远程控制事件
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.handlePlaybackEnded()
            }
        }
        configureRemoteCommands()
    }

    deinit {
        autoSkipWork?.cancel()
        artworkTask?.cancel()
        itemStatusObservation?.invalidate()
        if let o = timeObserver, let p = player { p.removeTimeObserver(o) }
        if let e = endObserver { NotificationCenter.default.removeObserver(e) }
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.removeTarget(nil)
        center.nextTrackCommand.removeTarget(nil)
        center.previousTrackCommand.removeTarget(nil)
        center.changePlaybackPositionCommand.removeTarget(nil)
    }

    /// 当前实际播放时间（AVPlayer 为准，进度条读它）
    var currentPlaybackTime: Double {
        if let pending = pendingSeekTarget { return pending }
        guard let p = player else { return clock.time }
        let sec = CMTimeGetSeconds(p.currentTime())
        if sec.isFinite && sec >= 0 { return sec }
        return clock.time
    }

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
        lastElapsedPushed = -1
        teardownPlayer()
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
            setupPlayer(url: url, song: song, token: token)
            loading = false
            player?.play()
            isPlaying = true
            refreshNowPlayingInfo()
            let lrc = await AudioService.lyric(song: song, source: src)
            let tlrc = await AudioService.lyricTranslation(song: song, source: src)
            guard token == loadToken, self.current?.id == song.id else { return }
            // 歌词为空 / 解析失败都只是「没有歌词」，绝不影响播放
            self.lyrics = Self.safeLyrics(lrc, translations: tlrc)
            store.addRecentSong(song)
        } catch {
            guard token == loadToken else { return }
            handleTrackFailure(error.localizedDescription)
        }
    }

    /// 只接受 http/https 且带域名的地址，避免 URL(string:) 造出空地址后 AVPlayer 直接失败
    private static func playableURL(_ raw: String) -> URL? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let url = URL(string: text) else { return nil }
        let scheme = (url.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https" else { return nil }
        guard let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    private static func safeLyrics(_ text: String, translations: String) -> [LyricLine] {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let lines = AudioService.parseLRC(text, translations: translations)
        return lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    @MainActor
    private func setupPlayer(url: URL, song: Song, token: Int) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        teardownPlayer()

        let item = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: item)
        p.automaticallyWaitsToMinimizeStalling = true
        player = p
        duration = song.duration > 0 ? song.duration : 0
        progress = 0
        clock.time = 0

        // 切歌后进度 observer 必须绑定到新的 AVPlayer / 新 item 上
        timeObserver = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self, weak p] t in
            guard let self = self, let p = p, self.player === p else { return }
            let sec = CMTimeGetSeconds(t)
            // 只更新独立进度模型，绝不改动 AudioPlayer 的 @Published 属性
            if sec.isFinite && sec >= 0 && abs(sec - self.clock.time) > 0.001 {
                self.clock.time = sec
            }
            if sec.isFinite && sec > 1 {
                self.failureStreak = 0
            }
            if let it = p.currentItem {
                let d = CMTimeGetSeconds(it.duration)
                if d.isFinite && d > 0 && abs(d - self.duration) > 0.2 {
                    self.duration = d
                    self.refreshNowPlayingInfo()
                }
            }
            self.pushElapsedToSystem(sec)
        }

        // 地址失效 / 解码失败：状态观察兜底，自动跳下一首而不是停在 0:00
        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            guard observed.status == .failed else { return }
            let reason = observed.error?.localizedDescription
            Task { @MainActor in
                guard let self = self, self.loadToken == token else { return }
                self.handleTrackFailure(reason)
            }
        }
    }

    /// 拆掉旧播放器与旧 observer，任何一处都允许为空，不做强解包
    @MainActor
    private func teardownPlayer() {
        if let o = timeObserver, let p = player {
            p.removeTimeObserver(o)
        }
        timeObserver = nil
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        player?.pause()
        player = nil
    }

    @MainActor
    func toggle() {
        guard !loading else { return }
        setPlaying(!isPlaying)
    }

    /// 统一的播放 / 暂停入口：播放器可能还没建好，此时点播放就重新走一次加载
    @MainActor
    func setPlaying(_ on: Bool) {
        guard let p = player else {
            if on, let song = current, let st = store {
                Task { await self.start(song, store: st) }
            }
            return
        }
        if on {
            p.play()
            isPlaying = true
        } else {
            p.pause()
            isPlaying = false
        }
        refreshNowPlayingInfo()
    }

    @MainActor
    func seek(_ t: Double, resume: Bool? = nil) {
        guard t.isFinite else { return }
        let upper = duration > 0 ? duration : max(0, t)
        let target = min(max(0, t), upper)
        progress = target
        clock.time = target
        pendingSeekTarget = target
        guard let p = player else {
            pendingSeekTarget = nil
            return
        }
        let shouldResume = resume ?? isPlaying
        let token = loadToken
        let time = CMTime(seconds: target, preferredTimescale: 600)
        p.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self, self.loadToken == token, self.player === p else { return }
                self.pendingSeekTarget = nil
                self.progress = target
                self.clock.time = target
                if shouldResume && self.isPlaying {
                    p.play()
                }
                self.refreshNowPlayingInfo()
            }
        }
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

    @MainActor
    private func restartCurrent() {
        guard current != nil, player != nil else { return }
        progress = 0
        seek(0, resume: isPlaying)
    }

    @MainActor
    private func handlePlaybackEnded() {
        if playMode == 1 {
            isPlaying = true
            seek(0, resume: true)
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
                isPlaying = true
                seek(0, resume: true)
            }
        } else if idx + 1 < count {
            switchToQueueItem(at: idx + 1)
        } else {
            // 顺序播放到队列末尾：停止，不越界
            isPlaying = false
            player?.pause()
            progress = duration
            clock.time = duration
            refreshNowPlayingInfo()
        }
    }

    // MARK: - 失败兜底：不崩、不静默停在 0:00

    /// 单曲加载 / 播放失败：提示 + 自动跳下一首（整队都失败则停下）
    @MainActor
    private func handleTrackFailure(_ reason: String?) {
        loading = false
        isPlaying = false
        player?.pause()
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
}