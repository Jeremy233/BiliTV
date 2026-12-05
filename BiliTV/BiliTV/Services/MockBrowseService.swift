import Foundation
import BiliKit

/// Offline browse data for `-useMocks` and previews, served from `MockCatalog`.
struct MockBrowseService: BrowseService {
    /// Kept for older call sites: `count` catalog videos with ids made unique by `prefix`.
    static func cards(_ prefix: String, count: Int = 12) -> [VideoCard] {
        MockCatalog.videos(count, offset: 5, tag: prefix)
    }

    func recommended(index: Int) async throws -> [VideoCard] {
        MockCatalog.videos(12, offset: 5 + (index - 1) * 12, tag: "home\(index)-")
    }

    func followed(offset: String?) async throws -> DynamicPage {
        DynamicPage(cards: MockCatalog.videos(12, offset: 5, tag: "follow"), nextOffset: nil)
    }

    func search(_ keyword: String, page: Int) async throws -> SearchPage {
        SearchPage(cards: MockCatalog.videos(12, offset: 8, tag: "search"), page: page, numPages: 1)
    }

    func history(after: HistoryCursor?) async throws -> HistoryPage {
        HistoryPage(cards: MockCatalog.history, next: nil)
    }

    func detail(bvid: String) async throws -> VideoView { try MockCatalog.detail(bvid: bvid) }

    func popular(page: Int) async throws -> (cards: [VideoCard], hasMore: Bool) {
        (MockCatalog.videos(12, offset: 10 + (page - 1) * 12, tag: "popular\(page)-"), page < 3)
    }

    func ranking(rid: Int) async throws -> [VideoCard] { MockCatalog.videos(20, offset: 3, tag: "rank\(rid)-") }

    func hotWords() async throws -> [String] { ["杜比视界", "4K HDR", "火山岛", "极光", "家庭影院"] }

    func searchUsers(_ keyword: String, page: Int) async throws -> UserSearchPage {
        UserSearchPage(users: [], page: 1, numPages: 1)
    }

    func qualities(bvid: String, page: Int) async throws -> [VideoQuality] { VideoQuality.allCases }

    func videoDetail(bvid: String) async throws -> VideoDetail {
        try await MockState.gate()
        return try MockCatalog.playerVideoDetail(bvid: bvid)
    }

    func playerInfo(aid: Int, cid: Int) async throws -> PlayerInfo {
        try await MockState.gate()
        return MockCatalog.playerInfo(aid: aid)
    }

    func watchingNow(bvid: String, cid: Int) async throws -> String? { "1000+" }

    func season(episodeID: Int) async throws -> PGCSeason {
        try await MockState.gate()
        return MockCatalog.playbackSeason(episodeID: episodeID)
    }
}
