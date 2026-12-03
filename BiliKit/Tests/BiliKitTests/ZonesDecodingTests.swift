import Foundation
import Testing
@testable import BiliKit

/// `Fixtures/zones-*.json` are scrubbed captures (2026-12-02) of `x/web-interface/region/feed/rcmd`
/// for 动画 (1005): page 1, and page 200 after the zone ran out.
@Suite struct ZonesDecodingTests {
    private func envelope(_ name: String) throws -> Envelope<ZoneFeed> {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Envelope<ZoneFeed>.self, from: Data(contentsOf: url))
    }

    @Test func feedPage() throws {
        let page = try ZoneFeed.page(try envelope("zones-feed"), requested: 1)
        #expect(page.nextPage == 2)
        #expect(page.cards.map(\.bvid) == ["BV1FAKE00002X", "BV1FAKE00005X", "BV1FAKE00008X"])
        let c = page.cards[0]
        #expect(c.title == "示例标题1")
        #expect(c.ownerName == "UP主1" && c.ownerMID == 10001 && c.ownerFace == nil)
        #expect(c.cover?.absoluteString == "https://i0.hdslb.com/bfs/archive/fake-cover-1.jpg")
        #expect(c.durationText == "4:27" && c.viewsText == "408.3万")
        #expect(c.published == Date(timeIntervalSince1970: 1_788_156_777))
        #expect(page.cards[2].durationText == "44:43")
    }

    @Test func exhaustedZoneEndsPaging() throws {
        let page = try ZoneFeed.page(try envelope("zones-feed-end"), requested: 200)
        #expect(page.cards.isEmpty && page.nextPage == nil)
    }

    @Test func otherErrorsThrow() throws {
        // What the feed answers for a sub-zone id (captured 2026-12-02 for 2037).
        let env = try JSONDecoder().decode(Envelope<ZoneFeed>.self,
                                           from: Data(#"{"code":-400,"message":"请求错误","ttl":1}"#.utf8))
        #expect(throws: BiliError.self) { try ZoneFeed.page(env, requested: 1) }
    }

    @Test func zoneTable() {
        #expect(Zone.all.map(\.name) == ["动画", "游戏", "鬼畜", "音乐", "舞蹈", "影视", "娱乐", "知识", "科技数码", "资讯", "美食",
                                         "小剧场", "汽车", "时尚美妆", "体育运动", "动物", "vlog", "绘画", "人工智能", "家装房产",
                                         "户外", "健身", "手工", "旅游出行", "三农", "亲子", "健康", "情感", "生活兴趣", "生活经验"])
        #expect(Set(Zone.all.map(\.tid)).count == Zone.all.count)
        #expect(Zone.all.allSatisfy { (1001...1031).contains($0.tid) })
        #expect(Zone.all.first == Zone(tid: 1005, name: "动画", route: "douga"))
    }
}
