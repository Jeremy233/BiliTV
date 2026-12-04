import XCTest
@testable import BiliKit

/// Hand-written, minimal payloads in the shape of the real endpoints (no captured data).
final class RelatedSeasonDecodingTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(Envelope<T>.self, from: Data(json.utf8)).unwrap()
    }

    func testRelatedIsAPlainArray() throws {
        let r = try decode(RelatedList.self, """
        {"code":0,"message":"0","data":[
          {"aid":1,"bvid":"BV1rr","title":"R","pic":"http://i0.hdslb.com/r.jpg","duration":243,"pubdate":1700000000,
           "owner":{"mid":5,"name":"up","face":"https://i1.hdslb.com/f.jpg"},"stat":{"aid":1,"view":2869892,"like":3}},
          {"aid":2,"bvid":"","title":"no bvid"}
        ]}
        """)
        let c = r.cards
        XCTAssertEqual(c.map(\.bvid), ["BV1rr"])
        XCTAssertEqual(c[0].cover?.absoluteString, "https://i0.hdslb.com/r.jpg")
        XCTAssertEqual(c[0].ownerName, "up")
        XCTAssertEqual(c[0].ownerMID, 5)
        XCTAssertEqual(c[0].durationText, "4:03")
        XCTAssertEqual(c[0].viewsText, "287万")
    }

    func testViewWithSeasonAndPages() throws {
        let v = try decode(VideoView.self, """
        {"code":0,"data":{"bvid":"BV1ep2","aid":11,"cid":101,"title":"T","duration":300,"pic":"http://i0.hdslb.com/t.jpg",
          "desc":"d","owner":{"mid":9,"name":"up"},
          "pages":[{"cid":101,"page":1,"part":"上","duration":150},{"cid":102,"page":2,"part":"下","duration":150}],
          "ugc_season":{"id":77,"title":"合集","cover":"https://x/c.jpg","ep_count":3,"sections":[
            {"season_id":77,"id":1,"title":"正片","type":1,"episodes":[
              {"season_id":77,"section_id":1,"id":1001,"aid":10,"cid":100,"title":"第一集","bvid":"BV1ep1",
               "arc":{"aid":10,"pic":"http://i0.hdslb.com/1.jpg","duration":65,"pubdate":1700000000,
                      "author":{"mid":9,"name":"up"},"stat":{"view":12345}},
               "page":{"cid":100,"page":1,"part":"第一集","duration":65}},
              {"season_id":77,"section_id":1,"id":1002,"aid":11,"cid":101,"title":"第二集","bvid":"BV1ep2",
               "arc":{"aid":11,"pic":"http://i0.hdslb.com/2.jpg","duration":300},
               "pages":[{"cid":101,"page":1,"part":"上","duration":150},{"cid":102,"page":2,"part":"下","duration":150}]}
            ]},
            {"season_id":77,"id":2,"title":"番外","type":1,"episodes":[
              {"id":1003,"aid":12,"cid":103,"title":"番外","bvid":"BV1ep3"}
            ]}
          ]}
        }}
        """)
        XCTAssertEqual(v.pages?.map(\.part), ["上", "下"])
        let s = try XCTUnwrap(v.ugcSeason)
        XCTAssertEqual(s.id, 77)
        XCTAssertEqual(s.epCount, 3)
        XCTAssertEqual(s.episodes.map(\.bvid), ["BV1ep1", "BV1ep2", "BV1ep3"])
        XCTAssertEqual(s.episodes[1].pages?.count, 2)
        let c = s.episodes[0].card
        XCTAssertEqual(c.title, "第一集")
        XCTAssertEqual(c.cover?.absoluteString, "https://i0.hdslb.com/1.jpg")
        XCTAssertEqual(c.durationText, "1:05")
        XCTAssertEqual(c.viewsText, "1.2万")
        XCTAssertEqual(c.ownerMID, 9)
        // An episode without `arc` still makes a card.
        XCTAssertNil(s.episodes[2].card.cover)
    }

    func testViewWithoutSeason() throws {
        let v = try decode(VideoView.self, #"{"code":0,"data":{"bvid":"BV1x","aid":1,"cid":2,"title":"T","duration":5}}"#)
        XCTAssertNil(v.ugcSeason)
        XCTAssertNil(v.pages)
    }
}
