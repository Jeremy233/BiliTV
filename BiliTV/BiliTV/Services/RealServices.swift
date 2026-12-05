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

    func currentCredentials() async -> BiliCredentials? {
        if let cached { return cached }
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
    func recommended(index: Int) async throws -> [VideoCard] { try await client.recommended(index: index) }
    func followed(offset: String?) async throws -> DynamicPage { try await client.followedVideos(offset: offset) }
    func search(_ keyword: String, page: Int) async throws -> SearchPage { try await client.searchVideos(keyword, page: page) }
    func history(after: HistoryCursor?) async throws -> HistoryPage { try await client.history(after: after) }
    func detail(bvid: String) async throws -> VideoView { try await client.view(bvid: bvid) }
    func popular(page: Int) async throws -> (cards: [VideoCard], hasMore: Bool) { try await client.popular(page: page) }
    func ranking(rid: Int) async throws -> [VideoCard] { try await client.ranking(rid: rid) }
    func hotWords() async throws -> [String] { try await client.hotWords() }
    func searchUsers(_ keyword: String, page: Int) async throws -> UserSearchPage { try await client.searchUsers(keyword, page: page) }
    func related(bvid: String) async throws -> [VideoCard] { try await client.related(bvid: bvid) }
    func qualities(bvid: String, page: Int) async throws -> [VideoQuality] {
        let (_, play) = try await client.fetchPlayURL(bvid: bvid, page: page)
        // Same rule as playback: >60 fps streams can't play on the Apple TV.
        let streams = play.dash?.video ?? []
        let playable = streams.filter { ($0.frameRateValue ?? 0) <= 61 }
        let ids = Set((playable.isEmpty ? streams : playable).map(\.id))
        return VideoQuality.allCases.filter { ids.contains($0.rawValue) }
    }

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
    func filterRules() async throws -> [DanmakuFilterRule] { try await client.danmakuFilterRules() }
}

// MARK: - Interaction

actor BiliInteractService: InteractService {
    let client: BiliClient
    private var mid: Int?

    init(client: BiliClient) { self.client = client }

    private func myMID() async throws -> Int {
        if let mid { return mid }
        let nav = try await client.nav()
        guard nav.isLogin, let m = nav.mid else { throw BiliError.api(code: -101, message: "not logged in") }
        mid = m
        return m
    }

    func relation(bvid: String) async throws -> VideoRelation { try await client.relation(bvid: bvid) }
    func setLike(bvid: String, _ on: Bool) async throws { try await client.setLike(bvid: bvid, on) }
    func addCoins(aid: Int, bvid: String, count: Int) async throws { try await client.addCoins(aid: aid, bvid: bvid, count: count, alsoLike: false) }
    func setFollow(mid: Int, _ on: Bool) async throws { try await client.setFollow(mid: mid, on) }
    func favFolders(aid: Int?) async throws -> [FavFolder] { try await client.favFolders(mid: try await myMID(), aid: aid) }
    func setFavourite(aid: Int, add: [Int], remove: [Int]) async throws { try await client.setFavourite(aid: aid, add: add, remove: remove) }
    func addToWatchLater(bvid: String) async throws { try await client.addToWatchLater(bvid: bvid) }
    func watchLater() async throws -> [VideoCard] { try await client.watchLater() }
    func folderContents(id: Int, page: Int) async throws -> SpacePage { try await client.favContents(folderID: id, page: page) }
    func reportProgress(aid: Int, cid: Int, seconds: Int) async throws { try await client.reportProgress(aid: aid, cid: cid, seconds: seconds) }
    func comments(aid: Int, page: Int) async throws -> CommentPage { try await client.comments(aid: aid, page: page) }
    func uploader(mid: Int) async throws -> UploaderCard { try await client.uploaderCard(mid: mid) }
    func uploaderVideos(mid: Int, page: Int) async throws -> SpacePage { try await client.uploaderVideos(mid: mid, page: page) }
    func shortLink(_ url: String) async throws -> String { try await client.shortLink(for: url) }
    func subtitleTracks(aid: Int, cid: Int) async throws -> [SubtitleTrack] { try await client.subtitleTracks(aid: aid, cid: cid) }
    func subtitleLines(_ track: SubtitleTrack) async throws -> [SubtitleLine] { try await client.subtitleLines(track) }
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
        PlayInfo(bvid: bvid, cid: 0, quality: quality, durationSeconds: 0, streams: [], directHLSURL: nil)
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
    private static let warmLimit = 2
    private static let warmLifetime: TimeInterval = 600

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
        await player.apply(Self.settings(configuration))
        print("[Player] BTR acceleration \(configuration.btrEnabled ? "on" : "off")")
        let selection = Self.selection(quality: info.quality)
        if let warm = takeWarm(bvid: info.bvid, page: info.page) {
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
        await player.apply(Self.settings(configuration))
        let selection = Self.selection(quality: quality)
        let prepared = if let season {
            try await player.prepare(epID: epID, season: season, selection: selection, startPosition: startPosition)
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
        guard let (view, play) = try? await client.fetchPlayURL(bvid: bvid, page: page), !Task.isCancelled else { return }
        warm[key] = Warm(view: view, play: play, fetched: Date())
        warmOrder.removeAll { $0 == key }
        warmOrder.append(key)
        while warmOrder.count > Self.warmLimit { warm[warmOrder.removeFirst()] = nil }
    }

    private func takeWarm(bvid: String, page: Int) -> Warm? {
        let key = "\(bvid)#\(page)"
        defer { warm[key] = nil; warmOrder.removeAll { $0 == key } }
        guard let w = warm[key], Date().timeIntervalSince(w.fetched) < Self.warmLifetime else { return nil }
        return w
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

    func stop() async {
        statsTask?.cancel()
        current = nil
        player.stop()
    }
}
