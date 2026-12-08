import XCTest
@testable import BiliKit

/// Hand-written, minimal payloads in the shape of the real endpoints (no captured data).
final class ViewDecodingTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(Envelope<T>.self, from: Data(json.utf8)).unwrap()
    }

    func testViewWithPages() throws {
        let v = try decode(VideoView.self, """
        {"code":0,"data":{"bvid":"BV1ep2","aid":11,"cid":101,"title":"T","duration":300,"pic":"http://i0.hdslb.com/t.jpg",
          "desc":"d","owner":{"mid":9,"name":"up"},
          "pages":[{"cid":101,"page":1,"part":"上","duration":150},{"cid":102,"page":2,"part":"下","duration":150}]
        }}
        """)
        XCTAssertEqual(v.aid, 11)
        XCTAssertEqual(v.cid, 101)
        XCTAssertEqual(v.pages?.map(\.cid), [101, 102])
        XCTAssertEqual(v.pages?.map(\.page), [1, 2])
    }

    func testViewWithoutPages() throws {
        let v = try decode(VideoView.self, #"{"code":0,"data":{"bvid":"BV1x","aid":1,"cid":2,"title":"T"}}"#)
        XCTAssertNil(v.pages)
    }
}
