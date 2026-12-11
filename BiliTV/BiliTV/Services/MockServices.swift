import Foundation
import BiliKit

/// Returns Apple's public HLS sample streams, so the player can be exercised offline.
struct MockPlayURLService: PlayURLService {
    static let sdrHEVC = URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_adv_example_hevc/master.m3u8")!
    static let dolbyVision = URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/adv_dv_atmos/main.m3u8")!

    /// `-playerFail` makes the first play URL fail, so the error state and 重试 can be seen.
    @MainActor private static var failuresLeft = LaunchOptions.flag("-playerFail") ? 1 : 0

    func playInfo(bvid: String, quality: VideoQuality) async throws -> PlayInfo {
        try await Task.sleep(for: .milliseconds(300))
        if await Self.takeFailure() { throw URLError(.notConnectedToInternet) }
        var url: URL = switch quality {
        case .p1080_60, .uhd4K, .p1080plus, .p1080, .p720, .p480: Self.sdrHEVC
        case .hdr, .dolbyVision: Self.dolbyVision   // contains HDR10 + DV variants
        }
        // `-mockHLS <url>`: another stream instead, for instance one served from this Mac.
        if let other = LaunchOptions.value("-mockHLS").flatMap(URL.init(string:)) { url = other }
        return PlayInfo(bvid: bvid, quality: quality, directHLSURL: url)
    }

    @MainActor private static func takeFailure() -> Bool {
        guard failuresLeft > 0 else { return false }
        failuresLeft -= 1
        return true
    }
}

/// Pass-through: no local proxy, just hands AVPlayer the direct HLS URL.
struct MockPlaybackProxy: PlaybackProxy {
    struct NoDirectURL: LocalizedError {
        var errorDescription: String? { "Mock proxy needs PlayInfo.directHLSURL (DASH → HLS requires BTRCore)." }
    }

    /// Qualities the mock videos offer; the two best stream the Dolby Vision sample.
    static let qualities: [VideoQuality] = [.dolbyVision, .hdr, .uhd4K, .p1080_60, .p1080, .p720]

    func prepare(_ info: PlayInfo, startPosition: Double, configuration: ProxyConfiguration) async throws -> PreparedPlayback {
        guard let url = info.directHLSURL else { throw NoDirectURL() }
        let detail = try? MockCatalog.playerVideoDetail(bvid: info.bvid)
        let part = detail?.parts.first { $0.page == info.page } ?? detail?.parts.first
        return playback(url, quality: info.quality, aid: detail?.aid ?? 0, cid: part?.cid ?? 0, pageCount: detail?.parts.count ?? 1)
    }

    func prepareEpisode(epID: Int, season: PGCSeason?, quality: VideoQuality, startPosition: Double,
                        configuration: ProxyConfiguration) async throws -> PreparedPlayback {
        let season = season ?? MockCatalog.playbackSeason(episodeID: epID)
        guard let episode = season.episode(id: epID) else { throw BiliError.api(code: -404, message: "啥都木有") }
        if episode.isRegionLimited { throw PGCPlaybackError.regionLocked }
        if episode.access == .paid { throw PGCPlaybackError.paymentRequired }
        let info = try await MockPlayURLService().playInfo(bvid: episode.bvid, quality: quality)
        return playback(info.directHLSURL!, quality: quality, aid: episode.aid, cid: episode.cid, pageCount: 1)
    }

    private func playback(_ url: URL, quality: VideoQuality, aid: Int, cid: Int, pageCount: Int) -> PreparedPlayback {
        let picked = Self.qualities.first { $0.rawValue <= quality.rawValue } ?? .p720
        return PreparedPlayback(url: url, aid: aid, cid: cid, pageCount: pageCount, quality: picked.rawValue,
                                availableQualities: Self.qualities.map(\.rawValue),
                                expires: Date().addingTimeInterval(7200),
                                videoHeight: picked.rawValue >= VideoQuality.uhd4K.rawValue ? 2160 : 1080,
                                frameRate: picked == .p1080 || picked == .p720 ? 30 : 60)
    }

    func stop() async {}
}
