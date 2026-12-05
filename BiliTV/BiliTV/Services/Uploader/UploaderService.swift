import Foundation
import BiliKit

/// Data for the uploader page and the collection page. Every call works logged out.
protocol UploaderService: Sendable {
    /// Name, avatar, banner, signature, 认证, counts and live room.
    func profile(mid: Int) async throws -> UploaderProfile
    /// 投稿 in the given order. Pass the previous page's `next` to continue.
    func videos(mid: Int, order: SpaceVideoOrder, after cursor: SpaceVideoCursor?) async throws -> SpaceVideoPage
    /// 合集 first, then 系列.
    func collections(mid: Int, page: Int) async throws -> UploaderCollectionPage
    /// The videos of a 合集 in episode order, or of a 系列 newest first.
    func collectionVideos(_ collection: UploaderCollection, page: Int) async throws -> SpacePage
}

// The space endpoints that need browser fingerprints (`x/space/wbi/arc/search`, `acc/info`) are not
// used: BiliKit builds the space from endpoints that answer anonymous clients (see Space.swift).
struct RealUploaderService: UploaderService {
    let client: BiliClient

    func profile(mid: Int) async throws -> UploaderProfile {
        try await client.uploaderProfile(mid: mid)
    }

    func videos(mid: Int, order: SpaceVideoOrder, after cursor: SpaceVideoCursor?) async throws -> SpaceVideoPage {
        try await client.spaceVideos(mid: mid, order: order, after: cursor)
    }

    func collections(mid: Int, page: Int) async throws -> UploaderCollectionPage {
        try await client.uploaderCollections(mid: mid, page: page)
    }

    func collectionVideos(_ collection: UploaderCollection, page: Int) async throws -> SpacePage {
        try await client.collectionVideos(collection, page: page)
    }
}

struct MockUploaderService: UploaderService {
    func profile(mid: Int) async throws -> UploaderProfile {
        try await MockState.gate()
        return MockCatalog.uploaderProfile(mid: mid)
    }

    func videos(mid: Int, order: SpaceVideoOrder, after cursor: SpaceVideoCursor?) async throws -> SpaceVideoPage {
        try await MockState.gate()
        guard !MockState.isEmpty else { return SpaceVideoPage(cards: [], total: 0, next: nil) }
        return MockCatalog.uploaderVideos(mid: mid, order: order, after: cursor)
    }

    func collections(mid: Int, page: Int) async throws -> UploaderCollectionPage {
        try await MockState.gate()
        let all = MockState.isEmpty ? [] : MockCatalog.uploaderCollections(mid: mid)
        return UploaderCollectionPage(collections: all, total: all.count, nextPage: nil)
    }

    func collectionVideos(_ collection: UploaderCollection, page: Int) async throws -> SpacePage {
        try await MockState.gate()
        guard !MockState.isEmpty else { return SpacePage(cards: [], nextPage: nil) }
        return MockCatalog.uploaderCollectionVideos(collection, page: page)
    }
}
