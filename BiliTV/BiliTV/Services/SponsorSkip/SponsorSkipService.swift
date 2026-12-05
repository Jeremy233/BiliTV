import Foundation
import BiliKit

/// Where 空降助手 gets the segments viewers marked in a part of a video (SPEC 6.20). The player asks
/// only while 空降助手 is on. Nothing found, a failed request and an unreadable answer are all no
/// segments: the service never stops or interrupts playback.
///
/// `AppServices` has no slot for it, so `SponsorSkipPlayback` picks the real one or, with
/// `-useMocks`, the mock.
protocol SponsorSkipService: Sendable {
    func segments(bvid: String, cid: Int) async -> [SponsorSkipSegment]
}

/// The BilibiliSponsorBlock database (`docs/api/sponsor-skip.md`), a third-party service. The
/// lookup names a 4-digit hash prefix of the BV id and goes out on a session of its own: no cookies,
/// no cache, nothing of the Bilibili session.
struct SponsorSkipRealService: SponsorSkipService {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 10
        return URLSession(configuration: configuration)
    }()

    func segments(bvid: String, cid: Int) async -> [SponsorSkipSegment] {
        guard let (data, response) = try? await Self.session.data(from: SponsorSkipAPI.url(bvid: bvid)),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        return SponsorSkipAPI.segments(in: data, bvid: bvid, cid: cid)
    }
}

/// `MockCatalog.sponsorSkipSegments`, offline.
struct SponsorSkipMockService: SponsorSkipService {
    func segments(bvid: String, cid: Int) async -> [SponsorSkipSegment] {
        guard (try? await MockState.gate()) != nil, !MockState.isEmpty else { return [] }
        return MockCatalog.sponsorSkipSegments[cid] ?? []
    }
}
