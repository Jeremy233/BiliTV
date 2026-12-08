import Foundation
import BiliKit

// App-side seams. The real implementations live in ../BiliKit (auth, play URLs) and
// ../BTRCore (multi-connection downloader + local HLS proxy); `-useMocks` swaps in the mocks.

// MARK: - Auth

struct QRLoginTicket: Equatable, Sendable {
    /// URL to encode into the QR code (Bilibili: `https://passport.bilibili.com/h5-app/passport/login/scan?...`).
    let url: String
    /// Key used to poll the login status (Bilibili: `qrcode_key`).
    let key: String
}

struct BiliCredentials: Equatable, Sendable {
    let mid: Int
    let displayName: String
}

enum QRPollStatus: Equatable, Sendable {
    case waitingForScan
    case scannedWaitingForConfirm
    case expired
    case success(BiliCredentials)
}

protocol AuthService: Sendable {
    func createQRLogin() async throws -> QRLoginTicket
    func poll(key: String) async throws -> QRPollStatus
    func currentCredentials() async -> BiliCredentials?
    /// Whether a login is stored on this device, without asking the server: enough to start loading
    /// a signed-in page at launch. `currentCredentials()` says whether the server still accepts it.
    func hasStoredLogin() async -> Bool
    /// Avatar, level, membership, coins and counts of the signed-in account; nil when signed out
    /// or when the request fails.
    func accountProfile() async -> AccountProfile?
    func logout() async
}

// MARK: - Play URL

/// Bilibili `qn` quality codes, best first. The best available ≤ the requested one is played.
enum VideoQuality: Int, CaseIterable, Identifiable, Sendable {
    case dolbyVision = 126
    case hdr = 125
    case uhd4K = 120
    case p1080_60 = 116
    case p1080plus = 112
    case p1080 = 80
    case p720 = 64
    case p480 = 32
    // No 8K (127): the Apple TV can't decode it ("Cannot Open"); 126 and below never pick it.

    var id: Int { rawValue }
    var label: String {
        switch self {
        case .dolbyVision: "杜比视界"
        case .hdr: "HDR 真彩"
        case .uhd4K: "4K"
        case .p1080_60: "1080P 60帧"
        case .p1080plus: "1080P 高码率"
        case .p1080: "1080P"
        case .p720: "720P"
        case .p480: "480P"
        }
    }
}

/// What to play. The real proxy fetches the streams itself (it needs the full DASH data).
struct PlayInfo: Equatable, Sendable {
    let bvid: String
    /// 1-based part of a multi-part video.
    var page: Int = 1
    let quality: VideoQuality
    /// Mocks only: an HLS URL AVPlayer can play directly, bypassing the proxy.
    let directHLSURL: URL?
}

protocol PlayURLService: Sendable {
    func playInfo(bvid: String, quality: VideoQuality) async throws -> PlayInfo
}

// MARK: - Player data

/// A CC or AI subtitle track of one part. (BiliKit's `SubtitleTrack` has no public initialiser, so
/// the services hand out this one and the mocks can build it.)
struct PlayerSubtitleOption: Hashable, Identifiable, Sendable {
    /// "zh-CN", "ai-zh", "en-US".
    let lan: String
    /// "中文（自动生成）".
    let name: String
    let url: URL
    let isAI: Bool
    var id: String { lan + url.absoluteString }
}

/// One subtitle line, in seconds.
struct PlayerCaptionLine: Hashable, Sendable {
    let from: Double
    let to: Double
    let text: String
}

/// What the player shows around the stream of one part: chapters, 高能 moments, subtitles and where
/// the account stopped last time.
struct PlayerInfo: Sendable {
    var chapters: [VideoChapter] = []
    var highlights: [VideoChapter] = []
    var subtitles: [PlayerSubtitleOption] = []
    /// Subtitles exist but are only listed after login.
    var subtitlesNeedLogin = false
    var resumeCID: Int?
    var resumeSeconds: Int?
}

/// The playhead of an episode, for the 追番 progress (`reportEpisodeProgress`).
struct PlayerEpisodeProgress: Sendable {
    let aid: Int
    let cid: Int
    let episodeID: Int
    let seasonID: Int
    let seasonType: Int
    let seconds: Int
}

// MARK: - Interaction (needs login)

/// Likes, coins, favourites, follows, watch later, progress, comments.
protocol InteractService: Sendable {
    func relation(bvid: String) async throws -> VideoRelation
    func setLike(bvid: String, _ on: Bool) async throws
    func addCoins(aid: Int, bvid: String, count: Int) async throws
    func setFollow(mid: Int, _ on: Bool) async throws
    /// The user's folders, with `favState` for this video.
    func favFolders(aid: Int?) async throws -> [FavFolder]
    func setFavourite(aid: Int, add: [Int], remove: [Int]) async throws
    func addToWatchLater(bvid: String) async throws
    func reportProgress(aid: Int, cid: Int, seconds: Int) async throws
    /// b23.tv short link for a page URL.
    func shortLink(_ url: String) async throws -> String
    /// mids of all uploaders the user follows.
    func followedMIDs() async throws -> Set<Int>

    // The player and the detail page.

    /// Comments sorted 最热 or 最新. Logged out, Bilibili sends three plus the pinned one and no more.
    func videoComments(aid: Int, sort: CommentSort, after cursor: CommentCursor?) async throws -> CommentFeed
    /// The replies under one comment, oldest first; `page` is 1-based.
    func commentReplies(aid: Int, root: Int, page: Int) async throws -> CommentReplyPage
    /// The AI summary of a part; nil when the video has none. Needs login.
    func aiSummary(bvid: String, cid: Int, uploaderMID: Int) async throws -> AISummary?
    /// 一键三连: like, one coin and the default folder at once.
    func triple(bvid: String) async throws
    /// 追番 / 取消追番.
    func setSeasonFollow(seasonID: Int, _ on: Bool) async throws
    func reportEpisodeProgress(_ progress: PlayerEpisodeProgress) async throws
    func captions(_ track: PlayerSubtitleOption) async throws -> [PlayerCaptionLine]
    /// The account's danmaku block list (同步账号屏蔽词). Needs login.
    func danmakuBlocklist() async throws -> DanmakuBlocklist
}

// MARK: - Browsing

/// What the player and the detail page show about a video or an episode.
protocol BrowseService: Sendable {
    func detail(bvid: String) async throws -> VideoView
    /// View data, uploader, tags, related videos and the whole 合集, in one request.
    func videoDetail(bvid: String) async throws -> VideoDetail
    func playerInfo(aid: Int, cid: Int) async throws -> PlayerInfo
    /// "1000+" people watching now; nil when the site hides the count.
    func watchingNow(bvid: String, cid: Int) async throws -> String?
    /// The season an episode belongs to, with every episode.
    func season(episodeID: Int) async throws -> PGCSeason
}

// MARK: - Danmaku

/// 弹幕: cid lookup and 6-minute protobuf segments (BiliKit `Danmaku`).
protocol DanmakuService: Sendable {
    /// cid of 1-based part `page`.
    func cid(bvid: String, page: Int) async throws -> Int
    /// 1-based 6-minute segment, sorted by time.
    func segment(cid: Int, index: Int) async throws -> [Danmaku]
}

// MARK: - Playback proxy

enum CDNMode: String, CaseIterable, Identifiable, Sendable {
    case mainlandMultiThread
    case overseas
    case custom

    var id: String { rawValue }
    var label: String {
        switch self {
        case .mainlandMultiThread: "大陆 CDN 多线程"
        case .overseas: "海外 CDN"
        case .custom: "自定义节点"
        }
    }
}

struct ProxyConfiguration: Equatable, Sendable {
    var cdnMode: CDNMode = .mainlandMultiThread
    var customHost: String = ""
    /// 0 = automatic (BTR default: 8 → 64 on demand).
    var threadCount: Int = 0
    /// BTR 全接管预缓冲时长.
    var bufferAheadSeconds: Double = 45
    /// BTR 音频加速.
    var audioAcceleration = true
    /// BTR acceleration. Off = plain pass-through baseline (one request per player range to
    /// Bilibili's own URL), for A/B comparison.
    var btrEnabled = true
}

/// What the proxy hands the player: the local master playlist plus what the player UI needs.
struct PreparedPlayback: Sendable {
    let url: URL
    var aid = 0
    var cid = 0
    var pageCount = 1
    /// qn of the stream actually picked.
    var quality: Int?
    /// All qn values the video offers, best first.
    var availableQualities: [Int] = []
    /// When the stream addresses stop working; `PlaybackProxy.renew()` before then.
    var expires: Date?
    /// The picked video stream, for the format tag ("杜比视界 · 4K · 60 帧").
    var videoHeight: Int?
    var videoWidth: Int?
    var frameRate: Double?
}

protocol PlaybackProxy: Sendable {
    /// Starts the local proxy (idempotent) and returns a `http://127.0.0.1:<port>/…m3u8`
    /// master playlist that AVPlayer can open. `startPosition` is where playback will begin (0 for
    /// the beginning): the engine starts fetching that part before the player asks for it.
    func prepare(_ info: PlayInfo, startPosition: Double, configuration: ProxyConfiguration) async throws -> PreparedPlayback
    /// The same for an episode of a season. Throws `PGCPlaybackError` when the episode cannot be
    /// played here (region, membership, purchase, DRM); pass the season when it is already loaded.
    func prepareEpisode(epID: Int, season: PGCSeason?, quality: VideoQuality, startPosition: Double,
                        configuration: ProxyConfiguration) async throws -> PreparedPlayback
    /// Fetches new addresses for the streams that are playing and swaps them in without a break,
    /// before the old ones expire. Returns the new expiry.
    func renew() async throws -> Date?
    /// Fetches a video's play URL ahead of time (focus resting on its lockup); `prepare` uses it
    /// while it is fresh. Downloads no media.
    func prewarm(bvid: String, page: Int) async
    /// Asks for an episode's streams ahead of `prepareEpisode`, which then uses the answer: the
    /// player calls this before it loads the season, so the two requests run side by side.
    func prewarmEpisode(epID: Int) async
    /// Makes a video ready to play before anyone asks (its detail page is open): the play URL, the
    /// streams' indexes and playlists, and the first piece of video from `startPosition`. `prepare`
    /// with the same video, quality and start takes it as it is. Downloads that one piece of media.
    /// Call it only while nothing plays: the engine plays one video at a time.
    func preload(_ info: PlayInfo, startPosition: Double, configuration: ProxyConfiguration) async
    /// The page that preloaded `bvid` went away without playing it: what was loaded goes.
    func discardPreload(bvid: String) async
    /// Playhead feed, twice a second: where playback is, how fast, and how many seconds are
    /// buffered ahead of it. The proxy prefetches past the playhead and sizes its connections by
    /// how full the buffer is.
    func updatePlayback(position: Double, rate: Double, bufferedAhead: Double) async
    /// The player ran dry and is waiting for data.
    func reportStall() async
    /// Memory warning: gives back most of the bytes kept for seeking back.
    func releaseMemory() async
    func stop() async
}

extension PlaybackProxy {
    func releaseMemory() async {}
    func updatePlayback(position: Double, rate: Double, bufferedAhead: Double) async {}
    func reportStall() async {}
    func renew() async throws -> Date? { nil }
    func prewarm(bvid: String, page: Int) async {}
    func prewarmEpisode(epID: Int) async {}
    func preload(_ info: PlayInfo, startPosition: Double, configuration: ProxyConfiguration) async {}
    func discardPreload(bvid: String) async {}
}
