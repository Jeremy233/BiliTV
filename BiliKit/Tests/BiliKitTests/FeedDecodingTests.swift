import XCTest
@testable import BiliKit

/// Hand-written, minimal payloads in the shape of the real endpoints (no captured data).
final class FeedDecodingTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(Envelope<T>.self, from: Data(json.utf8)).unwrap()
    }

    func testRecommendedSkipsAdsAndLive() throws {
        let feed = try decode(RcmdFeed.self, """
        {"code":0,"data":{"item":[
          {"goto":"av","bvid":"BV1aa","title":"A","pic":"http://i0.hdslb.com/a.jpg","duration":754,"pubdate":1700000000,
           "owner":{"mid":7,"name":"up","face":"//i1.hdslb.com/f.jpg"},"stat":{"view":12345}},
          {"goto":"ad","bvid":"","title":"ad"},
          {"goto":"live","title":"live"}
        ]}}
        """)
        let c = feed.cards
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].bvid, "BV1aa")
        XCTAssertEqual(c[0].cover?.absoluteString, "https://i0.hdslb.com/a.jpg")
        XCTAssertEqual(c[0].ownerFace?.absoluteString, "https://i1.hdslb.com/f.jpg")
        XCTAssertEqual(c[0].durationText, "12:34")
        XCTAssertEqual(c[0].durationSeconds, 754)
        XCTAssertEqual(c[0].viewsText, "1.2万")
        XCTAssertEqual(c[0].coverURL(width: 672, height: 378)?.absoluteString, "https://i0.hdslb.com/a.jpg@672w_378h_1c.webp")
    }

    func testDynamicVideosAndOffset() throws {
        let feed = try decode(DynamicFeed.self, """
        {"code":0,"data":{"has_more":true,"offset":"987","items":[
          {"modules":{"module_author":{"mid":3,"name":"up","pub_ts":"1700000000"},
                      "module_dynamic":{"major":{"archive":{"aid":"11","bvid":"BV1bb","title":"B","cover":"http://x/c.jpg",
                                                            "duration_text":"07:05","stat":{"play":"1.2万"}}}}}},
          {"modules":{"module_author":{"mid":3,"name":"up"},"module_dynamic":{"major":null}}}
        ]}}
        """)
        let p = feed.page
        XCTAssertEqual(p.cards.map(\.bvid), ["BV1bb"])
        XCTAssertEqual(p.cards[0].durationText, "7:05")
        XCTAssertEqual(p.cards[0].viewsText, "1.2万")
        XCTAssertEqual(p.cards[0].published, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(p.nextOffset, "987")
    }

    func testDynamicEndHasNoOffset() throws {
        let feed = try decode(DynamicFeed.self, #"{"code":0,"data":{"has_more":false,"offset":"5","items":[]}}"#)
        XCTAssertNil(feed.page.nextOffset)
    }

    func testSearchStripsHighlightAndNormalisesDuration() throws {
        let r = try decode(SearchResult.self, """
        {"code":0,"data":{"page":1,"numPages":3,"result":[
          {"type":"video","bvid":"BV1cc","title":"<em class=\\"keyword\\">杜比</em>视界 &amp; 4K","pic":"//i2.hdslb.com/s.jpg",
           "author":"up","mid":9,"play":2771000,"duration":"75:3","pubdate":1700000000}
        ]}}
        """)
        let p = r.searchPage
        XCTAssertEqual(p.cards[0].title, "杜比视界 & 4K")
        XCTAssertEqual(p.cards[0].durationText, "1:15:03")
        XCTAssertEqual(p.cards[0].viewsText, "277.1万")
        XCTAssertEqual(p.numPages, 3)
    }

    func testHistoryKeepsArchivesAndCursor() throws {
        let r = try decode(HistoryResult.self, """
        {"code":0,"data":{"cursor":{"max":42,"view_at":1700000000,"business":"archive","ps":30},"list":[
          {"title":"H","cover":"http://h.jpg","author_name":"up","author_mid":1,"view_at":1700000000,"progress":108,"duration":321,
           "history":{"oid":1,"bvid":"BV1dd","cid":2,"business":"archive","page":2}},
          {"title":"live","history":{"business":"live"}}
        ]}}
        """)
        let p = r.page
        XCTAssertEqual(p.cards.map(\.bvid), ["BV1dd"])
        XCTAssertEqual(p.cards[0].progress, 108)
        XCTAssertEqual(p.cards[0].page, 2)
        XCTAssertEqual(p.cards[0].durationSeconds, 321)
        XCTAssertEqual(p.next, HistoryCursor(max: 42, viewAt: 1_700_000_000))
    }

    func testFormatting() {
        XCTAssertEqual(BiliFormat.duration(59), "0:59")
        XCTAssertEqual(BiliFormat.duration(3723), "1:02:03")
        XCTAssertEqual(BiliFormat.count(9999), "9999")
        XCTAssertEqual(BiliFormat.count(10_000), "1万")
        XCTAssertEqual(BiliFormat.count(123_456_789), "1.2亿")
        // The site's own text, past ten thousand 万.
        XCTAssertEqual(BiliFormat.siteCount("35579.8万人看过"), "3.6亿人看过")
        XCTAssertEqual(BiliFormat.siteCount("1.2万人看过"), "1.2万人看过")
        XCTAssertEqual(BiliFormat.siteCount("3456人看过"), "3456人看过")
    }
}
