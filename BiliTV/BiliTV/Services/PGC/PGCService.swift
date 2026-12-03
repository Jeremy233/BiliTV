import Foundation
import BiliKit

/// Data for the anime, film and TV screens (番剧影视) and the user's 追番追剧 list.
protocol PGCService: Sendable {
    /// Featured seasons at the top of a channel.
    func banners(_ channel: PGCChannel) async throws -> [PGCBanner]
    /// The channel's hot ranking, best first.
    func ranking(_ channel: PGCChannel) async throws -> [PGCSeasonCard]
    /// Recommended seasons. Start with cursor 0, then pass the page's `nextCursor`.
    func recommended(_ channel: PGCChannel, cursor: Int) async throws -> PGCFeedPage
    /// The new-episode timetable from six days ago to six days ahead (番剧 and 国创 only).
    func timeline(_ channel: PGCChannel) async throws -> [PGCTimelineDay]
    /// The filters and sort orders a channel's index offers.
    func indexFilters(_ channel: PGCChannel) async throws -> PGCIndexFilters
    /// One page of a channel's index. `filters` maps a filter field to the chosen value; a filter
    /// left out means 全部.
    func index(_ channel: PGCChannel, order: String, filters: [String: String], page: Int) async throws -> PGCIndexPage
    func season(_ ref: SeasonRef) async throws -> PGCSeason
    /// Seasons recommended next to this one.
    func related(seasonID: Int) async throws -> [PGCSeasonCard]
    /// Why the service refuses to play this episode for the current user (region, membership,
    /// purchase, DRM), asked of the play URL itself; nil when it plays.
    func refusal(episodeID: Int) async throws -> PGCPlaybackError?
    /// The 追番 or 追剧 list of the signed-in user `mid`; `status` nil means all.
    func followList(mid: Int, kind: PGCFollowKind, status: PGCFollowStatus?, page: Int) async throws -> PGCFollowPage
    /// 追番 / 取消追番. A write request.
    func setFollow(seasonID: Int, _ on: Bool) async throws
    /// Moves a followed season to 想看, 在看 or 看过. A write request.
    func setFollowStatus(seasonID: Int, _ status: PGCFollowStatus) async throws
}

struct RealPGCService: PGCService {
    let client: BiliClient

    func banners(_ channel: PGCChannel) async throws -> [PGCBanner] { try await client.pgcBanners(channel) }

    func ranking(_ channel: PGCChannel) async throws -> [PGCSeasonCard] { try await client.pgcRanking(channel) }

    func recommended(_ channel: PGCChannel, cursor: Int) async throws -> PGCFeedPage {
        try await client.pgcRecommended(channel, cursor: cursor)
    }

    func timeline(_ channel: PGCChannel) async throws -> [PGCTimelineDay] { try await client.pgcTimeline(channel) }

    func indexFilters(_ channel: PGCChannel) async throws -> PGCIndexFilters { try await client.pgcIndexFilters(channel) }

    func index(_ channel: PGCChannel, order: String, filters: [String: String], page: Int) async throws -> PGCIndexPage {
        try await client.pgcIndex(channel, order: order, filters: filters, page: page)
    }

    func season(_ ref: SeasonRef) async throws -> PGCSeason {
        switch ref {
        case let .season(id): try await client.pgcSeason(seasonID: id)
        case let .episode(id): try await client.pgcSeason(episodeID: id)
        case let .media(id): try await client.pgcSeason(mediaID: id)
        }
    }

    func related(seasonID: Int) async throws -> [PGCSeasonCard] { try await client.pgcRelated(seasonID: seasonID) }

    func refusal(episodeID: Int) async throws -> PGCPlaybackError? {
        do {
            _ = try await client.pgcPlayURL(episodeID: episodeID)
            return nil
        } catch let reason as PGCPlaybackError {
            return reason
        }
    }

    func followList(mid: Int, kind: PGCFollowKind, status: PGCFollowStatus?, page: Int) async throws -> PGCFollowPage {
        try await client.pgcFollowList(mid: mid, kind: kind, status: status, page: page)
    }

    func setFollow(seasonID: Int, _ on: Bool) async throws { try await client.pgcSetFollow(seasonID: seasonID, on) }

    func setFollowStatus(seasonID: Int, _ status: PGCFollowStatus) async throws {
        try await client.pgcSetFollowStatus(seasonID: seasonID, status)
    }
}

/// Serves the fictional seasons of `MockCatalog` (MockPGCCatalog.swift). Follow changes are kept
/// in memory for the session, so the screens show their effect.
struct MockPGCService: PGCService {
    private var store: MockPGCStore { .shared }

    func banners(_ channel: PGCChannel) async throws -> [PGCBanner] {
        try await MockState.gate()
        return MockState.isEmpty ? [] : MockCatalog.pgcBanners(channel)
    }

    func ranking(_ channel: PGCChannel) async throws -> [PGCSeasonCard] {
        try await MockState.gate()
        return MockState.isEmpty ? [] : MockCatalog.pgcRanking(channel)
    }

    func recommended(_ channel: PGCChannel, cursor: Int) async throws -> PGCFeedPage {
        try await MockState.gate()
        return MockState.isEmpty ? PGCFeedPage(cards: [], nextCursor: nil) : MockCatalog.pgcRecommended(channel, cursor: cursor)
    }

    func timeline(_ channel: PGCChannel) async throws -> [PGCTimelineDay] {
        try await MockState.gate()
        return MockCatalog.pgcTimeline(channel, empty: MockState.isEmpty)
    }

    func indexFilters(_ channel: PGCChannel) async throws -> PGCIndexFilters {
        try await MockState.gate()
        return MockCatalog.pgcIndexFilters(channel)
    }

    func index(_ channel: PGCChannel, order: String, filters: [String: String], page: Int) async throws -> PGCIndexPage {
        try await MockState.gate()
        if MockState.isEmpty { return PGCIndexPage(cards: [], total: 0, nextPage: nil) }
        return MockCatalog.pgcIndex(channel, order: order, filters: filters, page: page)
    }

    func season(_ ref: SeasonRef) async throws -> PGCSeason {
        try await MockState.gate()
        let id: Int
        switch ref {
        case let .season(seasonID): id = seasonID
        case let .episode(episodeID): id = MockCatalog.pgcSeasonID(episodeID: episodeID)
        case let .media(mediaID): id = mediaID
        }
        let user = await store.user(seasonID: id)
        return MockCatalog.pgcSeason(id: id, user: user, bare: MockState.isEmpty)
    }

    func related(seasonID: Int) async throws -> [PGCSeasonCard] {
        try await MockState.gate()
        return MockState.isEmpty ? [] : MockCatalog.pgcRelated(seasonID: seasonID)
    }

    func refusal(episodeID: Int) async throws -> PGCPlaybackError? {
        try await MockState.gate()
        return MockCatalog.pgcRefusal(episodeID: episodeID)
    }

    func followList(mid: Int, kind: PGCFollowKind, status: PGCFollowStatus?, page: Int) async throws -> PGCFollowPage {
        try await MockState.gate()
        if MockState.isEmpty { return PGCFollowPage(items: [], total: 0, nextPage: nil) }
        let follows = await store.follows(kind: kind, status: status)
        return MockCatalog.pgcFollowPage(follows, page: page)
    }

    func setFollow(seasonID: Int, _ on: Bool) async throws {
        try await Task.sleep(for: .milliseconds(250))
        await store.setFollow(seasonID: seasonID, on)
    }

    func setFollowStatus(seasonID: Int, _ status: PGCFollowStatus) async throws {
        try await Task.sleep(for: .milliseconds(250))
        await store.setStatus(seasonID: seasonID, status)
    }
}
