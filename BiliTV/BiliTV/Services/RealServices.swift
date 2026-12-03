import Foundation
import BiliKit
import BiliPlayback
import BTRCore

/// The real implementations: BiliKit for login / play URLs, BTRCore (via BiliPlayback) for the
/// multi-connection downloader and local HLS proxy. One `BiliClient` is shared so the login
/// cookies (Keychain only) are visible to both.
enum RealServices {
    static let client = BiliClient()

    static func make() -> AppServices {
        AppServices(auth: BiliAuthService(client: client),
                    playURL: BiliPlayURLService(),
                    proxy: BiliPlaybackProxy(client: client),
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
    func qualities(bvid: String, page: Int) async throws -> [VideoQuality] {
        let (_, play) = try await client.fetchPlayURL(bvid: bvid, page: page)
        // Same rule as playback: >60 fps streams can't play on the Apple TV.
        let streams = play.dash?.video ?? []
        let playable = streams.filter { ($0.frameRateValue ?? 0) <= 61 }
        let ids = Set((playable.isEmpty ? streams : playable).map(\.id))
        return VideoQuality.allCases.filter { ids.contains($0.rawValue) }
    }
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
    private var player: BiliPlayer
    private var statsTask: Task<Void, Never>?

    init(client: BiliClient) { player = BiliPlayer(client: client) }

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

    func prepare(_ info: PlayInfo, configuration: ProxyConfiguration) async throws -> PreparedPlayback {
        await player.apply(Self.settings(configuration))
        print("[Player] BTR acceleration \(configuration.btrEnabled ? "on" : "off")")
        var selection = StreamSelection(quality: info.quality.rawValue)
        let audio = AudioMode.current
        selection.includeDolbyAudio = audio == .dolby
        selection.includeHiResAudio = audio == .hiRes
        let prepared = try await player.prepare(bvid: info.bvid, page: info.page, selection: selection)
        #if DEBUG
        startStatsLog()
        // `-masterPatch "from=>to;from2=>to2"`: rewrite the master playlist (HLS bisecting).
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-masterPatch"), i + 1 < args.count,
           let (data, _) = try? await URLSession.shared.data(from: prepared.masterURL), var body = String(data: data, encoding: .utf8) {
            for rule in args[i + 1].split(separator: ";") {
                let parts = rule.components(separatedBy: "=>")
                if parts.count == 2 { body = body.replacingOccurrences(of: parts[0], with: parts[1]) }
            }
            await player.session.proxy.setPlaylist(path: prepared.masterURL.path, body: body)
            print("[Debug] patched master:\n\(body)")
        }
        #endif
        return PreparedPlayback(url: prepared.masterURL, aid: prepared.aid, cid: prepared.cid, pageCount: prepared.pageCount,
                                quality: prepared.video.id, availableQualities: prepared.availableQualities)
    }

    func updatePlayback(position: Double, rate: Double) async {
        await player.updatePlayback(position: position, rate: rate)
    }

    func stop() async {
        statsTask?.cancel()
        player.stop()
    }
}
