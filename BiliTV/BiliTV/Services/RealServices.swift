import Foundation
import BiliKit
import BiliPlayback
import BTRCore

/// The real implementations: BiliKit for login / play URLs, BTRCore (via BiliPlayback) for the
/// multi-connection downloader and local HLS proxy. One `BiliClient` is shared so the login
/// cookies (Keychain only) are visible to both.
enum RealServices {
    static let client = BiliClient()
    /// One proxy for the app: every `make()` shares it, so what one part of the app prewarms or
    /// renews is what plays.
    static let proxy = BiliPlaybackProxy(client: client)

    static func make() -> AppServices {
        AppServices(auth: BiliAuthService(client: client),
                    playURL: BiliPlayURLService(),
                    proxy: proxy,
                    browse: BiliBrowseService(client: client),
                    danmaku: BiliDanmakuService(client: client),
                    interact: BiliInteractService(client: client),
                    home: RealHomeService(client: client),
                    following: RealFollowingService(client: client),
                    popular: RealPopularService(client: client),
                    zones: RealZoneService(client: client),
                    search: RealSearchService(client: client),
                    uploader: RealUploaderService(client: client),
                    library: RealLibraryService(client: client),
                    pgc: RealPGCService(client: client),
                    live: RealLiveService(client: client))
    }
}

// MARK: - Auth

actor BiliAuthService: AuthService {
    let client: BiliClient
    private var cached: BiliCredentials?

    init(client: BiliClient) { self.client = client }

    func createQRLogin() async throws -> QRLoginTicket {
        let (url, key) = try await QRLogin(client: client).generate()
        // The API returns the URL HTML-escaped.
        return QRLoginTicket(url: url.replacingOccurrences(of: "&amp;", with: "&"), key: key)
    }

    func poll(key: String) async throws -> QRPollStatus {
        switch try await QRLogin(client: client).poll(key: key) {
        case .waitingForScan, .generated: return .waitingForScan
        case .scannedAwaitingConfirm: return .scannedWaitingForConfirm
        case .expired: return .expired
        case .success:
            guard let creds = await currentCredentials() else { return .expired }
            return .success(creds)
        }
    }

    private var refreshChecked = false
    /// The check under way, shared by everyone who asks meanwhile: at launch the shell and the home
    /// screen both ask, and each used to send its own request.
    private var checking: Task<BiliCredentials?, Never>?

    func hasStoredLogin() async -> Bool { await client.cookies.isLoggedIn }

    func currentCredentials() async -> BiliCredentials? {
        if let cached { return cached }
        if let checking { return await checking.value }
        let check = Task { await self.check() }
        checking = check
        let result = await check.value
        checking = nil
        return result
    }

    private func check() async -> BiliCredentials? {
        if !refreshChecked {
            // Once per launch: renew the web cookies if Bilibili asks for it (needs the QR login's refresh_token).
            refreshChecked = true
            if let r = try? await client.refreshLoginIfNeeded() { print("[Auth] cookie refresh: \(r)") }
        }
        guard await client.cookies.isLoggedIn, let nav = try? await client.nav(), nav.isLogin else { return nil }
        let c = BiliCredentials(mid: nav.mid ?? 0, displayName: nav.uname ?? "")
        cached = c
        return c
    }

    func accountProfile() async -> AccountProfile? { try? await client.accountProfile() }

    func logout() async {
        try? await client.logout()
        cached = nil
    }
}

// MARK: - Browse

struct BiliBrowseService: BrowseService {
    let client: BiliClient
    func detail(bvid: String) async throws -> VideoView { try await client.view(bvid: bvid) }

    func videoDetail(bvid: String) async throws -> VideoDetail { try await client.videoDetail(bvid: bvid) }

    func playerInfo(aid: Int, cid: Int) async throws -> PlayerInfo {
        let x = try await client.playerExtras(aid: aid, cid: cid)
        return PlayerInfo(chapters: x.chapters, highlights: x.highlights,
                          subtitles: x.subtitles.map { PlayerSubtitleOption(lan: $0.lan, name: $0.name, url: $0.url, isAI: $0.isAI) },
                          subtitlesNeedLogin: x.subtitlesNeedLogin, resumeCID: x.resumeCID, resumeSeconds: x.resumeSeconds)
    }

    func watchingNow(bvid: String, cid: Int) async throws -> String? { try await client.watchingNow(bvid: bvid, cid: cid) }

    func season(episodeID: Int) async throws -> PGCSeason { try await client.pgcSeason(episodeID: episodeID) }
}

// MARK: - Danmaku

struct BiliDanmakuService: DanmakuService {
    let client: BiliClient
    func cid(bvid: String, page: Int) async throws -> Int { try await client.cid(bvid: bvid, page: page) }
    func segment(cid: Int, index: Int) async throws -> [Danmaku] { try await client.danmakuSegment(cid: cid, segmentIndex: index) }
}

// MARK: - Interaction

actor BiliInteractService: InteractService {
    let client: BiliClient

    init(client: BiliClient) { self.client = client }

    /// From the login cookie: no request, and never another account's id after signing in again.
    private func myMID() async throws -> Int {
        guard let mid = await client.storedMID() else { throw BiliError.api(code: -101, message: "not logged in") }
        return mid
    }

    func relation(bvid: String) async throws -> VideoRelation { try await client.relation(bvid: bvid) }
    func setLike(bvid: String, _ on: Bool) async throws { try await client.setLike(bvid: bvid, on) }
    func addCoins(aid: Int, bvid: String, count: Int) async throws { try await client.addCoins(aid: aid, bvid: bvid, count: count, alsoLike: false) }
    func setFollow(mid: Int, _ on: Bool) async throws { try await client.setFollow(mid: mid, on) }
    func favFolders(aid: Int?) async throws -> [FavFolder] { try await client.favFolders(mid: try await myMID(), aid: aid) }
    func setFavourite(aid: Int, add: [Int], remove: [Int]) async throws { try await client.setFavourite(aid: aid, add: add, remove: remove) }
    func addToWatchLater(bvid: String) async throws { try await client.addToWatchLater(bvid: bvid) }
    func reportProgress(aid: Int, cid: Int, seconds: Int) async throws { try await client.reportProgress(aid: aid, cid: cid, seconds: seconds) }
    func shortLink(_ url: String) async throws -> String { try await client.shortLink(for: url) }
    func followedMIDs() async throws -> Set<Int> { try await client.followedMIDs(mid: try await myMID()) }

    func videoComments(aid: Int, sort: CommentSort, after cursor: CommentCursor?) async throws -> CommentFeed {
        try await client.videoComments(aid: aid, sort: sort, after: cursor)
    }

    func commentReplies(aid: Int, root: Int, page: Int) async throws -> CommentReplyPage {
        try await client.commentReplies(aid: aid, root: root, page: page)
    }

    func aiSummary(bvid: String, cid: Int, uploaderMID: Int) async throws -> AISummary? {
        try await client.aiSummary(bvid: bvid, cid: cid, uploaderMID: uploaderMID)
    }

    func triple(bvid: String) async throws { try await client.triple(bvid: bvid) }

    func setSeasonFollow(seasonID: Int, _ on: Bool) async throws { try await client.pgcSetFollow(seasonID: seasonID, on) }

    func reportEpisodeProgress(_ p: PlayerEpisodeProgress) async throws {
        try await client.reportPGCProgress(aid: p.aid, cid: p.cid, episodeID: p.episodeID, seasonID: p.seasonID,
                                           seasonType: p.seasonType, seconds: p.seconds)
    }

    func danmakuBlocklist() async throws -> DanmakuBlocklist { try await client.danmakuBlocklist() }

    /// The track's JSON (`{body:[{from,to,content}]}`) sits on Bilibili's subtitle CDN.
    func captions(_ track: PlayerSubtitleOption) async throws -> [PlayerCaptionLine] {
        struct Body: Decodable { struct Line: Decodable { let from: Double; let to: Double; let content: String }; let body: [Line]? }
        var request = URLRequest(url: track.url)
        BiliClient.mediaHeaders.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        let (data, _) = try await URLSession.shared.data(for: request)
        return (try JSONDecoder().decode(Body.self, from: data).body ?? []).map { PlayerCaptionLine(from: $0.from, to: $0.to, text: $0.content) }
    }
}

// MARK: - Play URL

/// The playurl is fetched by `BiliPlaybackProxy` (it needs the full DASH data, incl. sidx ranges),
/// so this only carries the request through.
struct BiliPlayURLService: PlayURLService {
    func playInfo(bvid: String, quality: VideoQuality) async throws -> PlayInfo {
        PlayInfo(bvid: bvid, quality: quality, directHLSURL: nil)
    }
}

// MARK: - Proxy

actor BiliPlaybackProxy: PlaybackProxy {
    /// What is playing, so `renew()` can fetch fresh addresses for the same streams.
    private struct Current {
        enum Source { case video(bvid: String, cid: Int), episode(Int) }
        let source: Source
        let selection: StreamSelection
        /// The picked streams, to check that a renewed answer offers the same ones.
        let streams: [String]

        init(source: Source, selection: StreamSelection, video: DashStream, audio: [DashStream]) {
            self.source = source
            self.selection = selection
            streams = Self.keys(video: video, audio: audio)
        }

        static func keys(video: DashStream, audio: [DashStream]) -> [String] {
            ["\(video.id) \(video.codecs)"] + audio.map { "\($0.id) \($0.codecs)" }
        }
    }

    /// A play URL fetched ahead of time by `prewarm`.
    private struct Warm {
        let view: VideoView
        let play: PlayURLData
        let fetched: Date
    }

    enum RenewError: Error { case streamsChanged }

    private let client: BiliClient
    private var player: BiliPlayer
    private var statsTask: Task<Void, Never>?
    private var current: Current?
    private var warm: [String: Warm] = [:]
    /// Most recent last; at most `warmLimit` entries are kept.
    private var warmOrder: [String] = []
    /// Prewarm requests on their way. `prepare` takes one over rather than ask again: Select pressed
    /// just after the dwell used to throw the answer away and start from the beginning.
    private var warming: [String: Task<(VideoView, PlayURLData)?, Never>] = [:]
    /// An episode's streams, asked for while the player still loads the season.
    private var episodeStreams: (epID: Int, asked: Date, fetch: Task<PlayURLData, Error>)?
    /// Counts `prepare` calls, so a `stop()` still finishing leaves the next video alone.
    private var prepares = 0
    /// A video made ready by `preload`, waiting for `prepare` to take it.
    private var preloaded: Preloaded?
    /// A `preload` under way. `prepare` and `discardPreload` wait for it: the engine is set up for
    /// one video at a time, and a preload that ended after 播放 had set it up again would undo that.
    private var preloading: Task<Void, Never>?
    /// `stop()` calls under way: a preload waits for them, or the end of the last video would
    /// sweep away what it loads.
    private var stopping = 0

    private struct Preloaded {
        let info: PlayInfo
        let startPosition: Double
        let playback: PreparedPlayback
        let current: Current?
        let made: Date

        func matches(_ other: PlayInfo, startPosition start: Double) -> Bool {
            info.bvid == other.bvid && info.page == other.page && info.quality == other.quality
                && abs(startPosition - start) < 1 && Date().timeIntervalSince(made) < BiliPlaybackProxy.warmLifetime
        }
    }
    private static let warmLimit = 2
    fileprivate static let warmLifetime: TimeInterval = 600
    /// The settings the engine was last set up with: a preload made with others is not taken.
    private var lastConfiguration: ProxyConfiguration?

    init(client: BiliClient) {
        self.client = client
        player = BiliPlayer(client: client)
    }

    /// Debug: one line every 5 s with speed and per-CDN status (hosts only, never signed URLs).
    private func startStatsLog() {
        statsTask?.cancel()
        let player = self.player
        statsTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                let p = await player.stats()
                guard let d = p.downloader else { continue }
                let nodes = d.nodes.sorted { $0.bytesPerSecond > $1.bytesPerSecond }
                    .map { "\($0.host.split(separator: ".").first ?? "?")=\(String(format: "%.1f", $0.bytesPerSecond / 1_048_576))\($0.state == .healthy ? "" : "(\($0.state))")" }
                    .joined(separator: " ")
                BTRLog.handler?(String(format: "stats %.1f MB/s conns=%d active=%d queued=%d limit=%d hedges=%d retries=%d | ",
                                       d.bytesPerSecond / 1_048_576, d.activeConnections, d.activeRequests, d.queuedRequests,
                                       d.concurrencyLimit, d.hedges, d.retries)
                    + String(format: "dl=%.0fMB wasted=%.0fMB served=%.0fMB | ", Double(d.totalBytes) / 1_048_576,
                             Double(d.wastedBytes) / 1_048_576, Double(p.bytesServed) / 1_048_576) + nodes)
            }
        }
    }

    static func settings(_ c: ProxyConfiguration) -> BTRSettings {
        var s = BTRSettings.defaults
        switch c.cdnMode {
        case .mainlandMultiThread: s.mode = BTRCore.CDNMode.mainland
        case .overseas: s.mode = BTRCore.CDNMode.overseas
        case .custom: s.mode = BTRCore.CDNMode.custom
        }
        s.customHosts = c.customHost.isEmpty ? [] : [c.customHost]
        if c.threadCount > 0 { s.concurrency = c.threadCount; s.autoConcurrency = false }
        s.bufferAheadSeconds = c.bufferAheadSeconds
        s.audioAcceleration = c.audioAcceleration
        s.acceleration = c.btrEnabled
        return s.normalized()
    }

    /// The streams to pick: quality, codec order and the extra audio track from the settings.
    private static func selection(quality: VideoQuality) -> StreamSelection {
        var selection = StreamSelection(quality: quality.rawValue)
        let audio = AudioMode.current
        selection.includeDolbyAudio = audio == .dolby
        selection.includeHiResAudio = audio == .hiRes
        if SettingsCodecPreference.current == .avc { selection.codecPreference = [.avc, .hevc, .av1] }
        return selection
    }

    func prepare(_ info: PlayInfo, startPosition: Double, configuration: ProxyConfiguration) async throws -> PreparedPlayback {
        // 播放 pressed while the page was still loading the video: wait for it, then take it.
        if let preloading { await preloading.value }
        if let ready = preloaded {
            preloaded = nil
            if ready.matches(info, startPosition: startPosition), configuration == lastConfiguration {
                // Everything is in place, and the first piece is on its way or here.
                PlayerStartLog.write("[Player] playing the preloaded video")
                current = ready.current
                return ready.playback
            }
        }
        return try await prepareNow(info, startPosition: startPosition, configuration: configuration)
    }

    private func prepareNow(_ info: PlayInfo, startPosition: Double, configuration: ProxyConfiguration) async throws -> PreparedPlayback {
        lastConfiguration = configuration
        prepares += 1
        await player.apply(Self.settings(configuration))
        print("[Player] BTR acceleration \(configuration.btrEnabled ? "on" : "off")")
        let selection = Self.selection(quality: info.quality)
        if let warm = await takeWarm(bvid: info.bvid, page: info.page) {
            // The same steps as `BiliPlayer.prepare(bvid:page:selection:)`, from the prewarmed answers.
            guard let dash = warm.play.dash else { throw StreamSelection.SelectionError.noDash }
            let picked = try selection.pick(from: dash)
            let url = try await player.session.prepare(tracks: StreamSelection.tracks(picked), startPosition: startPosition)
            let pages = warm.view.pages ?? []
            let cid = pages.first { $0.page == info.page }?.cid ?? warm.view.cid
            current = Current(source: .video(bvid: info.bvid, cid: cid), selection: selection, video: picked.video, audio: picked.audio)
            await debugPatch(url)
            return PreparedPlayback(url: url, aid: warm.view.aid, cid: cid, pageCount: max(pages.count, 1), quality: picked.video.id,
                                    availableQualities: Array(Set(dash.video.map(\.id))).sorted(by: >),
                                    expires: picked.video.deadline, videoHeight: picked.video.height,
                                    videoWidth: picked.video.width, frameRate: picked.video.frameRateValue)
        }
        let prepared = try await player.prepare(bvid: info.bvid, page: info.page, selection: selection, startPosition: startPosition)
        current = Current(source: .video(bvid: info.bvid, cid: prepared.cid), selection: selection, video: prepared.video, audio: prepared.audio)
        await debugPatch(prepared.masterURL)
        return Self.playback(prepared)
    }

    func prepareEpisode(epID: Int, season: PGCSeason?, quality: VideoQuality, startPosition: Double,
                        configuration: ProxyConfiguration) async throws -> PreparedPlayback {
        // The engine plays one thing at a time: a preloaded video does not survive this.
        preloaded = nil
        lastConfiguration = configuration
        prepares += 1
        await player.apply(Self.settings(configuration))
        let selection = Self.selection(quality: quality)
        let prepared = if let season {
            if let play = try await takeEpisodeStreams(epID) {
                try await player.prepare(epID: epID, play: play, season: season, selection: selection, startPosition: startPosition)
            } else {
                try await player.prepare(epID: epID, season: season, selection: selection, startPosition: startPosition)
            }
        } else {
            try await player.prepare(epID: epID, selection: selection, startPosition: startPosition)
        }
        current = Current(source: .episode(epID), selection: selection, video: prepared.video, audio: prepared.audio)
        await debugPatch(prepared.masterURL)
        return Self.playback(prepared)
    }

    private static func playback(_ p: BiliPlayer.Prepared) -> PreparedPlayback {
        PreparedPlayback(url: p.masterURL, aid: p.aid, cid: p.cid, pageCount: p.pageCount, quality: p.video.id,
                         availableQualities: p.availableQualities, expires: p.expires, videoHeight: p.video.height,
                         videoWidth: p.video.width, frameRate: p.video.frameRateValue)
    }

    /// Re-registers each playing stream under its id with fresh addresses: the playlists and the
    /// cached bytes stay as they are, so AVPlayer notices nothing. When the service now offers
    /// different streams, throws `RenewError.streamsChanged` and the player restarts in place.
    func renew() async throws -> Date? {
        guard let current else { return nil }
        let play: PlayURLData = switch current.source {
        case let .video(bvid, cid): try await client.fetchPlayURL(bvid: bvid, cid: cid)
        case let .episode(epID): try await client.pgcPlayURL(episodeID: epID)
        }
        guard let dash = play.dash else { throw StreamSelection.SelectionError.noDash }
        let picked = try current.selection.pick(from: dash)
        guard Current.keys(video: picked.video, audio: picked.audio) == current.streams else { throw RenewError.streamsChanged }
        // Same streams, so the same track ids: each is re-registered with its new addresses.
        for track in StreamSelection.tracks(picked) {
            await player.session.downloader.register(id: track.id, source: track.source, isAudio: track.kind == .audio)
        }
        print("[Player] stream addresses renewed")
        return picked.video.deadline
    }

    func prewarm(bvid: String, page: Int) async {
        let key = "\(bvid)#\(page)"
        if let w = warm[key], Date().timeIntervalSince(w.fetched) < Self.warmLifetime { return }
        guard warming[key] == nil else { return }
        // A task of its own: the caller leaving (focus moved on, Select pressed) does not stop a
        // request already sent, and `prepare` can wait for it.
        let client = self.client
        let fetch = Task { try? await client.fetchPlayURL(bvid: bvid, page: page) }
        warming[key] = fetch
        let result = await fetch.value
        // Taken over by `prepare` meanwhile: playback has the answer.
        guard warming[key] == fetch else { return }
        warming[key] = nil
        guard let (view, play) = result else { return }
        warm[key] = Warm(view: view, play: play, fetched: Date())
        warmOrder.removeAll { $0 == key }
        warmOrder.append(key)
        while warmOrder.count > Self.warmLimit { warm[warmOrder.removeFirst()] = nil }
    }

    private func takeWarm(bvid: String, page: Int) async -> Warm? {
        let key = "\(bvid)#\(page)"
        warmOrder.removeAll { $0 == key }
        if let w = warm.removeValue(forKey: key), Date().timeIntervalSince(w.fetched) < Self.warmLifetime { return w }
        guard let fetch = warming.removeValue(forKey: key), let (view, play) = await fetch.value else { return nil }
        return Warm(view: view, play: play, fetched: Date())
    }

    func prewarmEpisode(epID: Int) async {
        if let e = episodeStreams, e.epID == epID, Date().timeIntervalSince(e.asked) < Self.warmLifetime { return }
        episodeStreams?.fetch.cancel()
        let client = self.client
        episodeStreams = (epID, Date(), Task { try await client.pgcPlayURL(episodeID: epID) })
    }

    /// The streams `prewarmEpisode` asked for, or nil when it was not called for this episode. Throws
    /// what the request threw, as asking again would.
    private func takeEpisodeStreams(_ epID: Int) async throws -> PlayURLData? {
        guard let e = episodeStreams else { return nil }
        episodeStreams = nil
        guard e.epID == epID, Date().timeIntervalSince(e.asked) < Self.warmLifetime else { e.fetch.cancel(); return nil }
        return try await e.fetch.value
    }

    /// Debug: `-masterPatch "from=>to;from2=>to2"` rewrites the master playlist (HLS bisecting).
    private func debugPatch(_ masterURL: URL) async {
        #if DEBUG
        startStatsLog()
        if let rules = LaunchOptions.value("-masterPatch"),
           let (data, _) = try? await URLSession.shared.data(from: masterURL), var body = String(data: data, encoding: .utf8) {
            for rule in rules.split(separator: ";") {
                let parts = rule.components(separatedBy: "=>")
                if parts.count == 2 { body = body.replacingOccurrences(of: parts[0], with: parts[1]) }
            }
            await player.session.proxy.setPlaylist(path: masterURL.path, body: body)
            print("[Debug] patched master:\n\(body)")
        }
        #endif
    }

    func updatePlayback(position: Double, rate: Double, bufferedAhead: Double) async {
        await player.updatePlayback(position: position, rate: rate)
        await player.session.downloader.reportBuffer(ahead: bufferedAhead, playing: rate > 0)
    }

    func reportStall() async { await player.session.downloader.reportStall() }

    /// What is left is enough to step back a little without downloading again.
    func releaseMemory() async { await player.session.downloader.trimCache(toBytes: 32 << 20) }

    func preload(_ info: PlayInfo, startPosition: Double, configuration: ProxyConfiguration) async {
        if let ready = preloaded, ready.matches(info, startPosition: startPosition) { return }
        guard preloading == nil else { return }
        let task = Task { await runPreload(info, startPosition: startPosition, configuration: configuration) }
        preloading = task
        await task.value
        preloading = nil
    }

    private func runPreload(_ info: PlayInfo, startPosition: Double, configuration: ProxyConfiguration) async {
        while stopping > 0 { try? await Task.sleep(for: .milliseconds(100)) }
        guard let playback = try? await prepareNow(info, startPosition: startPosition, configuration: configuration) else { return }
        preloaded = Preloaded(info: info, startPosition: startPosition, playback: playback, current: current, made: Date())
    }

    func discardPreload(bvid: String) async {
        if let preloading { await preloading.value }
        guard preloaded?.info.bvid == bvid else { return }
        preloaded = nil
        await stop()
    }

    func stop() async {
        preloaded = nil
        stopping += 1
        defer { stopping -= 1 }
        statsTask?.cancel()
        current = nil
        episodeStreams?.fetch.cancel()
        episodeStreams = nil
        player.stop()
        // The video's bytes (up to 256 MB), its prefetches and its scrubbing thumbnails are of no use
        // once the player is closed.
        let seen = prepares
        await player.session.downloader.endVideo()
        // Another video started meanwhile: what is registered now is its own.
        guard prepares == seen else { return }
        await player.session.proxy.removeAll()
    }
}
