import Foundation
import BiliKit

/// Offline browse data for `-useMocks` and previews.
struct MockBrowseService: BrowseService {
    static func cards(_ prefix: String, count: Int = 12) -> [VideoCard] {
        (1...count).map { i in
            VideoCard(bvid: "BV1mock\(prefix)\(i)", title: "\(prefix) sample video \(i) — 4K Dolby Vision",
                      cover: nil, ownerName: "Uploader \(i % 4 + 1)", ownerMID: i,
                      durationText: BiliFormat.duration(60 * i + 7), durationSeconds: 60 * i + 7,
                      viewsText: BiliFormat.count(i * 12_345), published: Date().addingTimeInterval(Double(-i) * 3600),
                      progress: prefix == "History" ? 30 * i : nil)
        }
    }

    func recommended(index: Int) async throws -> [VideoCard] { Self.cards("Home\(index)-") }
    func followed(offset: String?) async throws -> DynamicPage { DynamicPage(cards: Self.cards("Followed"), nextOffset: nil) }
    func search(_ keyword: String, page: Int) async throws -> SearchPage { SearchPage(cards: Self.cards(keyword), page: page, numPages: 1) }
    func history(after: HistoryCursor?) async throws -> HistoryPage { HistoryPage(cards: Self.cards("History"), next: nil) }
    func detail(bvid: String) async throws -> VideoView { throw URLError(.notConnectedToInternet) }
    func qualities(bvid: String, page: Int) async throws -> [VideoQuality] { VideoQuality.allCases }
}
