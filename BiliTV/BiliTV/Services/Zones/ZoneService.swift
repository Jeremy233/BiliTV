import Foundation
import BiliKit

/// Data for 分区: a zone's feed, and the lists behind the 超高清 and 视频播客 pages. All of it works
/// signed out.
protocol ZoneService: Sendable {
    /// The videos a zone page recommends, 15 per page.
    func videos(zone tid: Int, page: Int) async throws -> ZonePage
    /// The videos of a special page, in the page's order.
    func videos(special: ZoneSpecial, page: Int) async throws -> ZonePage
}

struct RealZoneService: ZoneService {
    let client: BiliClient

    func videos(zone tid: Int, page: Int) async throws -> ZonePage { try await client.zoneVideos(tid: tid, page: page) }
    func videos(special: ZoneSpecial, page: Int) async throws -> ZonePage { try await client.specialVideos(special, page: page) }
}

struct MockZoneService: ZoneService {
    func videos(zone tid: Int, page: Int) async throws -> ZonePage { try await feed("z\(tid)-", page: page) }
    func videos(special: ZoneSpecial, page: Int) async throws -> ZonePage { try await feed("\(special.route)-", page: page) }

    /// Four pages of 15, then the end.
    private func feed(_ tag: String, page: Int) async throws -> ZonePage {
        try await MockState.gate()
        guard !MockState.isEmpty else { return ZonePage(cards: [], nextPage: nil) }
        return ZonePage(cards: MockCatalog.videos(15, offset: 3 + (page - 1) * 15, tag: tag), nextPage: page < 4 ? page + 1 : nil)
    }
}
