import XCTest
@testable import BiliKit

/// Hand-built protobuf bytes (no captured responses).
final class DanmakuDecodingTests: XCTestCase {
    // Tiny protobuf writer for fixtures.
    private func varint(_ v: UInt64) -> [UInt8] {
        var v = v, out: [UInt8] = []
        repeat {
            var b = UInt8(v & 0x7F); v >>= 7
            if v != 0 { b |= 0x80 }
            out.append(b)
        } while v != 0
        return out
    }
    private func field(_ n: Int, _ v: UInt64) -> [UInt8] { varint(UInt64(n << 3)) + varint(v) }
    private func field(_ n: Int, bytes: [UInt8]) -> [UInt8] { varint(UInt64(n << 3 | 2)) + varint(UInt64(bytes.count)) + bytes }
    private func field(_ n: Int, _ s: String) -> [UInt8] { field(n, bytes: Array(s.utf8)) }

    private func elem(id: UInt64, ms: UInt64, mode: UInt64, size: UInt64, color: UInt64, text: String,
                      weight: UInt64 = 0, pool: UInt64 = 0, extra: [UInt8] = []) -> [UInt8] {
        field(1, id) + field(2, ms) + field(3, mode) + field(4, size) + field(5, color)
            + field(6, "abcd1234") + field(7, text) + field(8, 1_700_000_000)
            + field(9, weight) + extra + field(11, pool) + field(12, String(id))
    }

    func testDecodesElementsAndSkipsUnknownFields() throws {
        let e1 = elem(id: 1, ms: 1500, mode: 1, size: 25, color: 0xFFFFFF, text: "前方高能", weight: 5)
        // Unknown field 20 (fixed32) and 21 (fixed64) inside the element must be skipped.
        let e2 = elem(id: 2, ms: 0, mode: 5, size: 18, color: 0xFE0302, text: "top",
                      pool: 1, extra: [0xA5, 0x01, 1, 2, 3, 4, 0xA9, 0x01, 1, 2, 3, 4, 5, 6, 7, 8])
        let e3 = elem(id: UInt64(Int64.max), ms: 359_999, mode: 4, size: 36, color: 0x00FF00, text: "😀 bottom")
        // state = 2 and an ai_flag message (field 3) at reply level.
        let body = field(1, bytes: e1) + field(2, 0) + field(1, bytes: e2) + field(1, bytes: e3)
            + field(3, bytes: field(1, bytes: field(1, 7)))
        let list = try DanmakuDecoder.decodeSegment(Data(body))
        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(list[0], Danmaku(id: 1, progressMs: 1500, mode: 1, fontSize: 25, color: 0xFFFFFF, content: "前方高能",
                                        midHash: "abcd1234", weight: 5))
        XCTAssertEqual(list[0].displayMode, .scroll)
        XCTAssertEqual(list[0].seconds, 1.5)
        XCTAssertEqual(list[1].content, "top")
        XCTAssertEqual(list[1].color, 0xFE0302)
        XCTAssertEqual(list[1].pool, 1)
        XCTAssertEqual(list[1].displayMode, .top)
        XCTAssertEqual(list[2].id, Int64.max)
        XCTAssertEqual(list[2].progressMs, 359_999)
        XCTAssertEqual(list[2].displayMode, .bottom)
        XCTAssertEqual(list[2].content, "😀 bottom")
    }

    func testDefaultsAndSkippedModes() throws {
        // Only content set: proto3 defaults apply for the rest.
        let body = field(1, bytes: field(7, "x")) + field(1, bytes: field(3, 7) + field(7, "adv"))
            + field(1, bytes: field(3, 6)) + field(1, bytes: field(3, 8)) + field(1, bytes: field(3, 9))
        let list = try DanmakuDecoder.decodeSegment(Data(body))
        XCTAssertEqual(list[0].progressMs, 0)
        XCTAssertEqual(list[0].midHash, "")
        XCTAssertNil(list[0].displayMode)          // mode absent = 0
        XCTAssertEqual(list[1].displayMode, .advanced)
        XCTAssertEqual(list[2].displayMode, .reverse)
        XCTAssertNil(list[3].displayMode)          // code
        XCTAssertNil(list[4].displayMode)          // BAS
    }

    func testEmptyBody() throws {
        XCTAssertEqual(try DanmakuDecoder.decodeSegment(Data()), [])
    }

    func testTruncatedInputThrows() {
        let e = elem(id: 1, ms: 10, mode: 1, size: 25, color: 1, text: "hello")
        let body = field(1, bytes: e)
        XCTAssertThrowsError(try DanmakuDecoder.decodeSegment(Data(body.dropLast(3))))
        XCTAssertThrowsError(try DanmakuDecoder.decodeSegment(Data([0x08, 0xFF])))   // unterminated varint
        XCTAssertThrowsError(try DanmakuDecoder.decodeSegment(Data([0x0B])))         // wire type 3 (group)
    }

    func testSegmentIndex() {
        XCTAssertEqual(BiliClient.danmakuSegmentIndex(at: 0), 1)
        XCTAssertEqual(BiliClient.danmakuSegmentIndex(at: 359.9), 1)
        XCTAssertEqual(BiliClient.danmakuSegmentIndex(at: 360), 2)
        XCTAssertEqual(BiliClient.danmakuSegmentIndex(at: -5), 1)
    }
}

final class PageListDecodingTests: XCTestCase {
    func testPageList() throws {
        let json = #"{"code":0,"message":"0","data":[{"cid":11,"page":1,"part":"P1","duration":60},{"cid":22,"page":2,"part":"P2","duration":30}]}"#
        let pages = try JSONDecoder().decode(Envelope<[PageInfo]>.self, from: Data(json.utf8)).unwrap()
        XCTAssertEqual(pages.map(\.cid), [11, 22])
    }
}
