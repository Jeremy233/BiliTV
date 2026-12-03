import Foundation

/// Simulates the Bilibili TV QR flow: waiting → scanned (after ~6 s) → success (after ~12 s).
actor MockAuthService: AuthService {
    private var issuedAt: Date?
    /// Mocks start signed in so account screens can be checked; `-loggedOut` starts signed out.
    private var credentials: BiliCredentials? = LaunchOptions.flag("-loggedOut") ? nil : BiliCredentials(mid: 1, displayName: "阿澄")

    func createQRLogin() async throws -> QRLoginTicket {
        issuedAt = Date()
        let key = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        return QRLoginTicket(
            url: "https://passport.bilibili.com/h5-app/passport/login/scan?navhide=1&qrcode_key=\(key)&from=",
            key: key
        )
    }

    func poll(key: String) async throws -> QRPollStatus {
        guard let issuedAt else { return .expired }
        let elapsed = Date().timeIntervalSince(issuedAt)
        switch elapsed {
        case ..<6: return .waitingForScan
        case ..<12: return .scannedWaitingForConfirm
        case ..<180:
            let creds = BiliCredentials(mid: 1, displayName: "Mock User")
            credentials = creds
            return .success(creds)
        default: return .expired
        }
    }

    func currentCredentials() async -> BiliCredentials? { credentials }
    func logout() async { credentials = nil; issuedAt = nil }
}

/// Returns Apple's public HLS sample streams so the player / overlay / Match Content path can be
/// exercised before BiliKit + BTRCore exist.
struct MockPlayURLService: PlayURLService {
    static let sdrHEVC = URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_adv_example_hevc/master.m3u8")!
    static let dolbyVision = URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/adv_dv_atmos/main.m3u8")!

    func playInfo(bvid: String, quality: VideoQuality) async throws -> PlayInfo {
        try await Task.sleep(for: .milliseconds(300))
        let url: URL = switch quality {
        case .p1080_60, .uhd4K, .p1080plus, .p1080, .p720, .p480: Self.sdrHEVC
        case .hdr, .dolbyVision: Self.dolbyVision   // contains HDR10 + DV variants
        }
        return PlayInfo(bvid: bvid, cid: 0, quality: quality, durationSeconds: 0, streams: [], directHLSURL: url)
    }
}

/// Pass-through: no local proxy, just hands AVPlayer the direct HLS URL.
struct MockPlaybackProxy: PlaybackProxy {
    struct NoDirectURL: LocalizedError {
        var errorDescription: String? { "Mock proxy needs PlayInfo.directHLSURL (DASH → HLS requires BTRCore)." }
    }

    func prepare(_ info: PlayInfo, configuration: ProxyConfiguration) async throws -> PreparedPlayback {
        guard let url = info.directHLSURL else { throw NoDirectURL() }
        return PreparedPlayback(url: url, quality: info.quality.rawValue, availableQualities: [info.quality.rawValue])
    }

    func stop() async {}
}
