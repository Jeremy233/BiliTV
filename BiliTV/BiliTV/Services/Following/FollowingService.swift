import Foundation
import BiliKit

/// Data for 动态 and the following list. Everything here needs an account: a signed-out call
/// fails with `BiliError.api(-101)`.
protocol FollowingService: Sendable {
    /// Followed uploaders, with the dot for new posts, and the followed streamers who are live.
    func portal() async throws -> DynamicPortal
    /// One page of the feed. Pass the previous page's `nextOffset` to continue.
    func feed(_ type: DynamicFeedType, offset: String?) async throws -> DynamicFeedPage
    /// How many items arrived after `baseline`, a first page's `updateBaseline`.
    func newItemCount(since baseline: String) async throws -> Int
    /// Who `mid` follows, most recent first, 50 per page.
    func followings(mid: Int, page: Int) async throws -> FollowingPage
}

struct RealFollowingService: FollowingService {
    let client: BiliClient

    func portal() async throws -> DynamicPortal { try await client.dynamicPortal() }

    func feed(_ type: DynamicFeedType, offset: String?) async throws -> DynamicFeedPage {
        try await client.dynamicFeed(type, offset: offset)
    }

    func newItemCount(since baseline: String) async throws -> Int {
        try await client.newDynamicsCount(.all, since: baseline)
    }

    func followings(mid: Int, page: Int) async throws -> FollowingPage {
        try await client.followings(mid: mid, page: page)
    }
}

struct MockFollowingService: FollowingService {
    func portal() async throws -> DynamicPortal {
        try await MockState.gate()
        return MockState.isEmpty ? DynamicPortal(uploaders: [], moreUploaders: nil, liveNow: []) : MockCatalog.followingPortal
    }

    func feed(_ type: DynamicFeedType, offset: String?) async throws -> DynamicFeedPage {
        try await MockState.gate()
        let page = offset.flatMap(Int.init) ?? 1
        let items = MockState.isEmpty ? [] : MockCatalog.followingDynamics(type, page: page)
        return DynamicFeedPage(items: items, nextOffset: page < 4 && !items.isEmpty ? String(page + 1) : nil,
                               updateBaseline: "mock-\(type.rawValue)")
    }

    func newItemCount(since baseline: String) async throws -> Int {
        try await MockState.gate()
        return MockState.isEmpty ? 0 : 12
    }

    func followings(mid: Int, page: Int) async throws -> FollowingPage {
        try await MockState.gate()
        let all = MockState.isEmpty ? [] : MockCatalog.followingUsers
        let slice = Array(all.dropFirst((page - 1) * 50).prefix(50))
        return FollowingPage(users: slice, total: all.count, nextPage: page * 50 < all.count ? page + 1 : nil)
    }
}
