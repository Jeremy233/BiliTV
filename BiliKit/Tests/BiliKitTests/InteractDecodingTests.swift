import XCTest
@testable import BiliKit

/// Hand-written payloads in the shape of the real endpoints (no captured data).
final class InteractDecodingTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(Envelope<T>.self, from: Data(json.utf8)).unwrap()
    }

    func testRelation() throws {
        let r = try decode(VideoRelation.self, #"{"code":0,"data":{"attention":true,"favorite":false,"like":true,"dislike":false,"coin":2}}"#)
        XCTAssertEqual(r, VideoRelation(attention: true, favorite: false, like: true, coin: 2))
    }

    func testSpaceVideos() throws {
        let r = try decode(SpaceArcSearch.self, """
        {"code":0,"data":{"list":{"vlist":[{"bvid":"BV1ee","title":"T","pic":"//i0.hdslb.com/p.jpg","length":"11:47",
          "play":347000,"created":1700000000,"author":"up","mid":5}]},"page":{"pn":1,"ps":1,"count":2}}}
        """)
        let p = r.spacePage(requested: 1)
        XCTAssertEqual(p.cards.first?.durationText, "11:47")
        XCTAssertEqual(p.cards.first?.viewsText, "34.7万")
        XCTAssertEqual(p.nextPage, 2)
    }

    func testWatchLater() throws {
        let r = try decode(ToViewList.self, """
        {"code":0,"data":{"count":1,"list":[{"bvid":"BV1gg","title":"W","pic":"http://w.jpg","duration":100,
          "owner":{"mid":2,"name":"o"},"stat":{"view":10},"progress":-1}]}}
        """)
        XCTAssertEqual(r.cards.first?.progress, -1)
        XCTAssertEqual(r.cards.first?.durationSeconds, 100)
    }

    func testRefreshHelpers() throws {
        XCTAssertEqual(BiliClient.extractRefreshCSRF(#"<html><div id="1-name">abc123</div></html>"#), "abc123")
        XCTAssertNil(BiliClient.extractRefreshCSRF("<html></html>"))
        // RSA-1024 OAEP output is 128 bytes → 256 hex chars, and randomised.
        let a = try BiliClient.correspondPath(timestamp: 1_700_000_000_000)
        let b = try BiliClient.correspondPath(timestamp: 1_700_000_000_000)
        XCTAssertEqual(a.count, 256)
        XCTAssertNotEqual(a, b)
    }
}
