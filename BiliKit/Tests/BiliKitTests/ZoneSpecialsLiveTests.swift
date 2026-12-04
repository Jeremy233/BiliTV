import Foundation
import Testing
@testable import BiliKit

/// Live checks for the 超高清 and 视频播客 lists (rules: ``DiscoveryLive``).
extension DiscoveryLive {
    @Suite(.enabled(if: DiscoveryLiveSupport.isEnabled))
    struct ZoneSpecials {
        let client = DiscoveryLiveSupport.client

        @Test func ultraHD() async throws {
            let first = try await client.specialVideos(.ultraHD)
            #expect(first.cards.count >= 20 && first.nextPage == 2)
            #expect(first.cards.allSatisfy { $0.bvid.hasPrefix("BV") && $0.cover != nil && $0.ownerMID > 0 })
            let second = try await client.specialVideos(.ultraHD, page: 2)
            #expect(Set(first.cards.map(\.bvid)).isDisjoint(with: second.cards.map(\.bvid)))
        }

        @Test func videoPodcast() async throws {
            let first = try await client.specialVideos(.videoPodcast)
            #expect(first.cards.count >= 15 && first.nextPage == 2)
            #expect(first.cards.allSatisfy { $0.bvid.hasPrefix("BV") && $0.cover != nil && ($0.durationSeconds ?? 0) > 0 })
            let second = try await client.specialVideos(.videoPodcast, page: 2)
            #expect(!second.cards.isEmpty && Set(first.cards.map(\.bvid)).isDisjoint(with: second.cards.map(\.bvid)))
        }
    }
}
