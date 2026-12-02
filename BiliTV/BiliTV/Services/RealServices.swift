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

    init(client: BiliClient) { player = BiliPlayer(client: client) }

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
        return s.normalized()
    }

    func prepare(_ info: PlayInfo, configuration: ProxyConfiguration) async throws -> URL {
        await player.apply(Self.settings(configuration))
        let prepared = try await player.prepare(bvid: info.bvid, selection: StreamSelection(quality: info.quality.rawValue))
        return prepared.masterURL
    }

    func updatePlayback(position: Double, rate: Double) async {
        await player.updatePlayback(position: position, rate: rate)
    }

    func stop() async { player.stop() }
}
