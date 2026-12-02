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
                    proxy: BiliPlaybackProxy(client: client))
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

    func currentCredentials() async -> BiliCredentials? {
        if let cached { return cached }
        guard await client.cookies.isLoggedIn, let nav = try? await client.nav(), nav.isLogin else { return nil }
        let c = BiliCredentials(mid: nav.mid ?? 0, displayName: nav.uname ?? "")
        cached = c
        return c
    }

    func logout() async {
        try? await client.logout()
        cached = nil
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

    func prepare(_ info: PlayInfo, configuration: ProxyConfiguration) async throws -> URL {
        await player.apply(Self.settings(configuration))
        print("[Player] BTR acceleration \(configuration.btrEnabled ? "on" : "off")")
        let prepared = try await player.prepare(bvid: info.bvid, selection: StreamSelection(quality: info.quality.rawValue))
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
        return prepared.masterURL
    }

    func updatePlayback(position: Double, rate: Double) async {
        await player.updatePlayback(position: position, rate: rate)
    }

    func stop() async {
        statsTask?.cancel()
        player.stop()
    }
}
