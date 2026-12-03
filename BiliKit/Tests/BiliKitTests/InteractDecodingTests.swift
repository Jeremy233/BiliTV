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

    func testCommentsPaging() throws {
        let r = try decode(ReplyList.self, """
        {"code":0,"data":{"page":{"num":1,"size":2,"count":3},"replies":[
          {"rpid":1,"ctime":1700000000,"like":10,"rcount":1,"member":{"uname":"a","avatar":"http://i0.hdslb.com/f.jpg"},
           "content":{"message":"hi"},"replies":[{"rpid":2,"member":{"uname":"b"},"content":{"message":"re"}}]},
          {"rpid":3,"member":{"uname":"c"},"content":{"message":"x"},"replies":null}
        ]}}
        """)
        let p = r.commentPage(requested: 1)
        XCTAssertEqual(p.comments.map(\.id), [1, 3])
        XCTAssertEqual(p.comments[0].replies.map(\.message), ["re"])
        XCTAssertEqual(p.comments[0].avatar?.absoluteString, "https://i0.hdslb.com/f.jpg")
        XCTAssertEqual(p.total, 3)
        XCTAssertEqual(p.nextPage, 2)
        XCTAssertNil(r.commentPage(requested: 2).nextPage)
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

    func testFavListSkipsNonVideos() throws {
        let r = try decode(FavResourceList.self, """
        {"code":0,"data":{"has_more":false,"medias":[
          {"bvid":"BV1ff","type":2,"title":"V","cover":"http://c.jpg","duration":61,"upper":{"mid":1,"name":"u"},"cnt_info":{"play":5}},
          {"bvid":"","type":12,"title":"audio"}
        ]}}
        """)
        let p = r.page(requested: 1)
        XCTAssertEqual(p.cards.map(\.bvid), ["BV1ff"])
        XCTAssertNil(p.nextPage)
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
