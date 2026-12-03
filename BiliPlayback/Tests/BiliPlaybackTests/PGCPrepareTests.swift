import BiliKit
import BTRCore
import Foundation
import Testing
@testable import BiliPlayback

@Suite struct PGCPrepareTests {
    /// A playurl without DASH (an MP4-only answer) is refused before any media request.
    @Test func noDashIsRefused() async throws {
        let json = #"{"quality":32,"timelength":1000,"accept_quality":[32],"accept_description":["480P"],"durl":[]}"#
        let play = try JSONDecoder().decode(PlayURLData.self, from: Data(json.utf8))
        let season = PGCSeason(seasonID: 1, mediaID: 1, seasonType: 1, title: "T", originalTitle: nil, cover: nil,
                               horizontalCover: nil, synopsis: "", rating: nil, ratingCount: nil,
                               stats: PGCSeasonStats(views: 0, danmakus: 0, followers: 0, coins: 0, likes: 0, replies: 0,
                                                     shares: 0, followText: nil),
                               publishText: nil, updateText: nil, isFinished: true, isStarted: true, areas: [], styles: [],
                               staff: "", cast: "", episodes: [], sections: [], siblings: [],
                               user: PGCUserStatus(isLoggedIn: false, isFollowing: false, followStatus: nil, hasPaid: false,
                                                   lastEpisodeID: nil, lastPosition: nil),
                               rights: PGCRights(regionLimited: false, allowsPreview: false, requiresMembership: false,
                                                 isPaid: false, price: nil, paymentTip: nil))
        let player = BiliPlayer(client: BiliClient(persistence: MemoryCookiePersistence()), memory: nil)
        await #expect(throws: StreamSelection.SelectionError.self) {
            try await player.prepare(epID: 1, play: play, season: season, selection: StreamSelection())
        }
    }
}

/// End-to-end against the real service: `BILIKIT_LIVE=1 swift test --filter PGCPrepareLiveTests`.
/// Anonymous, API requests 2.5 s apart; BTR runs in pass-through mode (Bilibili's own media URLs).
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["BILIKIT_LIVE"] == "1"))
struct PGCPrepareLiveTests {
    func pause() async throws { try await Task.sleep(for: .milliseconds(2500)) }

    /// Free trailer of 人生一串 第四季 (ep8379987): playurl + season, then BTRCore builds the HLS master.
    @Test func freeTrailerPrepares() async throws {
        let client = BiliClient(persistence: MemoryCookiePersistence())
        var settings = BTRSettings.defaults
        settings.acceleration = false
        let player = BiliPlayer(client: client, settings: settings, memory: nil)
        defer { player.stop() }
        try await pause()
        let play = try await client.pgcPlayURL(episodeID: 8379987)
        try await pause()
        let season = try await client.pgcSeason(episodeID: 8379987)
        let p = try await player.prepare(epID: 8379987, play: play, season: season, selection: StreamSelection())
        #expect(p.title.hasPrefix("人生一串 第四季 第6集预告"))
        #expect(p.aid > 0 && p.cid > 0)
        #expect(p.duration > 30)
        #expect(p.availableQualities.contains(32))
        let master = try String(contentsOf: p.masterURL, encoding: .utf8)
        #expect(master.contains("#EXT-X-STREAM-INF"))
    }

    @Test func refusalsCarryTheReason() async throws {
        let player = BiliPlayer(client: BiliClient(persistence: MemoryCookiePersistence()), memory: nil)
        try await pause()
        await #expect(throws: PGCPlaybackError.regionLocked) { try await player.prepare(epID: 285987) }
        try await pause()
        await #expect(throws: PGCPlaybackError.membershipRequired) { try await player.prepare(epID: 7374594) }
    }
}
