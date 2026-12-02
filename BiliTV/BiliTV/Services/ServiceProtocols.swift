import Foundation

// App-side seams. The real implementations live in ../BiliKit (auth, play URLs) and
// ../BTRCore (multi-connection downloader + local HLS proxy). Until those packages are
// wired in (see README "Wiring the real packages"), the app runs on the mocks in MockServices.swift.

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
    func logout() async
}

// MARK: - Play URL

/// Bilibili `qn` quality codes the debug screen cares about.
enum VideoQuality: Int, CaseIterable, Identifiable, Sendable {
    case p1080_60 = 116
    case uhd4K = 120
    case hdr = 125
    case dolbyVision = 126

    var id: Int { rawValue }
    var label: String {
        switch self {
        case .p1080_60: "1080P60 (116)"
        case .uhd4K: "4K (120)"
        case .hdr: "HDR (125)"
        case .dolbyVision: "Dolby Vision (126)"
        }
    }
}

/// One DASH representation as returned by `x/player/wbi/playurl` (fnval=4048).
struct MediaStream: Equatable, Sendable {
    enum Kind: Sendable { case video, audio }
    let kind: Kind
    let qualityID: Int
    let codecs: String          // e.g. "hvc1.2.4.L153.90", "dvh1.08.07", "mp4a.40.2", "ec-3"
    let bandwidth: Int
    let width: Int?
    let height: Int?
    let frameRate: String?
    let baseURL: URL
    let backupURLs: [URL]
}

struct PlayInfo: Equatable, Sendable {
    let bvid: String
    let cid: Int
    let quality: VideoQuality
    let durationSeconds: Double
    let streams: [MediaStream]
    /// Only used by mocks / debugging: an HLS URL AVPlayer can play directly, bypassing the proxy.
    let directHLSURL: URL?
}

protocol PlayURLService: Sendable {
    func playInfo(bvid: String, quality: VideoQuality) async throws -> PlayInfo
}

// MARK: - Playback proxy

enum CDNMode: String, CaseIterable, Identifiable, Sendable {
    case mainlandMultiThread
    case overseas
    case custom

    var id: String { rawValue }
    var label: String {
        switch self {
        case .mainlandMultiThread: "Mainland CDN, multi-thread"
        case .overseas: "Overseas CDN"
        case .custom: "Custom host"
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

protocol PlaybackProxy: Sendable {
    /// Starts the local proxy (idempotent) and returns a `http://127.0.0.1:<port>/…m3u8`
    /// master playlist that AVPlayer can open.
    func prepare(_ info: PlayInfo, configuration: ProxyConfiguration) async throws -> URL
    /// Playhead feed so the proxy can prefetch `bufferAheadSeconds` past it.
    func updatePlayback(position: Double, rate: Double) async
    func stop() async
}

extension PlaybackProxy {
    func updatePlayback(position: Double, rate: Double) async {}
}
