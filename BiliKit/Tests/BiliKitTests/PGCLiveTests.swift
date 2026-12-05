import Foundation
import Testing
@testable import BiliKit

/// Spaces live requests at least 2.5 s apart (one at a time: the suite is serialized).
actor LivePacer {
    static let shared = LivePacer()
    private var last: ContinuousClock.Instant?

    func wait() async throws {
        if let last { try await Task.sleep(until: last.advanced(by: .milliseconds(2500)), clock: .continuous) }
        last = .now
    }
}

/// Checks the PGC endpoints against the real service. Off by default; run with
/// `BILIKIT_LIVE=1 swift test --filter PGCLiveTests`. Anonymous, GET only, in-memory cookies.
/// The ids are titles that were reachable from outside mainland China on 2026-12-02.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["BILIKIT_LIVE"] == "1"))
struct PGCLiveTests {
    static let client = BiliClient(persistence: MemoryCookiePersistence())
    var client: BiliClient { Self.client }

    func pace() async throws { try await LivePacer.shared.wait() }

    @Test func banners() async throws {
        for channel in [PGCChannel.anime, .movie] {
            try await pace()
            let banners = try await client.pgcBanners(channel)
            #expect(!banners.isEmpty, "\(channel)")
            #expect(banners.allSatisfy { ($0.seasonID ?? $0.episodeID) != nil && $0.image != nil })
        }
    }

    @Test func ranking() async throws {
        for channel in [PGCChannel.anime, .tv] {
            try await pace()
            let cards = try await client.pgcRanking(channel)
            #expect(cards.count >= 50, "\(channel)")
            #expect(cards.first?.rank == 1)
        }
    }

    @Test func recommended() async throws {
        try await pace()
        let anime = try await client.pgcRecommended(.anime)
        #expect(!anime.cards.isEmpty)
        #expect(anime.nextCursor != nil)
        try await pace()
        let movie = try await client.pgcRecommended(.movie)
        #expect(!movie.cards.isEmpty)
    }

    @Test func timeline() async throws {
        try await pace()
        let days = try await client.pgcTimeline(.anime)
        #expect(days.count == 13)
        #expect(days.filter(\.isToday).count == 1)
    }

    @Test func index() async throws {
        try await pace()
        let filters = try await client.pgcIndexFilters(.anime)
        let order = try #require(filters.orders.first)
        #expect(filters.filters.contains { $0.field == "area" })
        try await pace()
        let page = try await client.pgcIndex(.anime, order: order.field)
        #expect(page.cards.count == 20)
        #expect(page.total > 20 && page.nextPage == 2)
    }

    @Test func seasonLookups() async throws {
        try await pace()
        let locked = try await client.pgcSeason(seasonID: 28621)
        #expect(locked.title == "美妙射击部")
        #expect(locked.episodes.count >= 12)
        #expect(locked.episodes.allSatisfy { $0.aid > 0 && $0.cid > 0 })
        try await pace()
        let byEpisode = try await client.pgcSeason(episodeID: 8379987)
        #expect(byEpisode.seasonID == 45189)
        #expect(byEpisode.episode(id: 8379987) != nil)
        try await pace()
        // `pgcSeason(mediaID:)` is this lookup followed by `pgcSeason(seasonID:)` above.
        #expect(try await client.pgcSeasonID(mediaID: 28222731) == 28621)
    }

    @Test func related() async throws {
        try await pace()
        #expect(!(try await client.pgcRelated(seasonID: 45189)).isEmpty)
    }

    @Test func someoneElsesFollowListIsPrivate() async throws {
        try await pace()
        do {
            _ = try await client.pgcFollowList(mid: 928123, kind: .anime)
            Issue.record("expected 53013")
        } catch let BiliError.api(code, _) {
            #expect(code == 53013)
        }
    }

    @Test func playURL() async throws {
        try await pace()
        let unchecked = try await client.fetchPGCPlayURL(epID: 8379987)
        #expect(unchecked.dash?.video.isEmpty == false)
        try await pace()
        let free = try await client.pgcPlayURL(episodeID: 8379987)
        #expect(free.dash?.video.isEmpty == false)
        try await pace()
        await #expect(throws: PGCPlaybackError.membershipRequired) { try await client.pgcPlayURL(episodeID: 7374594) }
        try await pace()
        await #expect(throws: PGCPlaybackError.regionLocked) { try await client.pgcPlayURL(episodeID: 285987) }
    }
}
