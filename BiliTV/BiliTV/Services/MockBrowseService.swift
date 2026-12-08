import Foundation
import BiliKit

/// Offline browse data for `-useMocks` and previews, served from `MockCatalog`.
struct MockBrowseService: BrowseService {
    func detail(bvid: String) async throws -> VideoView { try MockCatalog.detail(bvid: bvid) }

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
