import XCTest
@testable import BTRCore

final class RangeCoreTests: XCTestCase {
    func testParseByteRangeAndHeaders() {
        XCTAssertEqual(RangeCore.parseByteRange("0-99"), ByteRange(start: 0, end: 99))
        XCTAssertNil(RangeCore.parseByteRange("99-0"))
        XCTAssertNil(RangeCore.parseByteRange("a-b"))
        XCTAssertEqual(RangeCore.parseRangeHeader("bytes=10-19")?.length, 10)
        XCTAssertEqual(RangeCore.parseRangeHeader("BYTES=10-19"), ByteRange(start: 10, end: 19))
        XCTAssertNil(RangeCore.parseRangeHeader("bytes=10-"), "BTR only accepts closed ranges")
        XCTAssertEqual(RangeCore.parseRequestRange("bytes=10-"), RequestedRange(start: 10, end: nil))
        XCTAssertNil(RangeCore.parseRequestRange("bytes=-500"))
        XCTAssertNil(RangeCore.parseRequestRange("bytes=0-1,5-6"))
    }

    func testParseContentRange() {
        let cr = RangeCore.parseContentRange("bytes 0-99/1000")
        XCTAssertEqual(cr?.range, ByteRange(start: 0, end: 99))
        XCTAssertEqual(cr?.total, 1000)
        XCTAssertEqual(RangeCore.parseContentRange("bytes 5-9/*")?.total, nil)
        XCTAssertNotNil(RangeCore.parseContentRange("bytes 5-9/*"))
        XCTAssertNil(RangeCore.parseContentRange("bytes 0-99/99"), "total must exceed end")
        XCTAssertNil(RangeCore.parseContentRange("bytes 9-0/100"))
        XCTAssertNil(RangeCore.parseContentRange(nil))
    }

    func testSplitRangeByConcurrencyWithMinimumChunk() {
        // 1 MiB with 8 threads and the 128 KiB default floor: 8 × 128 KiB.
        let p = RangeCore.splitRange(start: 0, end: 1024 * 1024 - 1, concurrency: 8)
        XCTAssertEqual(p.count, 8)
        XCTAssertTrue(p.allSatisfy { $0.length == 128 * 1024 })
        // Smaller than the floor: one piece.
        XCTAssertEqual(RangeCore.splitRange(start: 100, end: 100 + 100_000, concurrency: 64).count, 1)
        // The floor wins over concurrency.
        XCTAssertEqual(RangeCore.splitRange(start: 0, end: 300 * 1024 - 1, concurrency: 64).count, 3)
        // Minimum chunk never below 32 KiB.
        XCTAssertEqual(RangeCore.splitRange(start: 0, end: 64 * 1024 - 1, concurrency: 64, minChunkBytes: 1).count, 2)
        // Concurrency capped at 512.
        XCTAssertEqual(RangeCore.splitRange(start: 0, end: 1 << 30, concurrency: 10_000, minChunkBytes: 32 * 1024).count, 512)
    }

    func testSplitRangeIsContiguousAndSpreadsRemainder() {
        let p = RangeCore.splitRange(start: 10, end: 10 + 1_000_002, concurrency: 4, minChunkBytes: 64 * 1024)
        XCTAssertEqual(p.count, 4)
        XCTAssertEqual(p.first?.start, 10)
        XCTAssertEqual(p.last?.end, 10 + 1_000_002)
        for (a, b) in zip(p, p.dropFirst()) { XCTAssertEqual(a.end + 1, b.start) }
        // 1_000_003 = 4 × 250_000 + 3: the first three pieces get one extra byte.
        XCTAssertEqual(p.map(\.length), [250_001, 250_001, 250_001, 250_000])
        XCTAssertEqual(p.map(\.index), [0, 1, 2, 3])
    }

    func testConcatChunksVerifiesTotalLength() throws {
        let d = try RangeCore.concatChunks([Data([1, 2]), Data([3])], expectedLength: 3)
        XCTAssertEqual(d, Data([1, 2, 3]))
        XCTAssertThrowsError(try RangeCore.concatChunks([Data([1, 2]), Data([3])], expectedLength: 2)) {
            XCTAssertEqual($0 as? RangeCoreError, .overflow(offset: 3, expected: 2))
        }
        XCTAssertThrowsError(try RangeCore.concatChunks([Data([1])], expectedLength: 2)) {
            XCTAssertEqual($0 as? RangeCoreError, .lengthMismatch(got: 1, expected: 2))
        }
    }

    func testMediaURLAndCdnHost() {
        XCTAssertTrue(RangeCore.isBilibiliMediaURL("https://upos-sz-mirrorali.bilivideo.com/a/b.m4s?x=1"))
        XCTAssertTrue(RangeCore.isBilibiliMediaURL("https://upos-hz-mirrorakam.akamaized.net/a/b.m4s"))
        XCTAssertFalse(RangeCore.isBilibiliMediaURL("http://upos-sz-mirrorali.bilivideo.com/a/b.m4s"))
        XCTAssertFalse(RangeCore.isBilibiliMediaURL("https://evil.example.com/a/b.m4s"))
        XCTAssertFalse(RangeCore.isBilibiliMediaURL("https://upos-sz-mirrorali.bilivideo.com/a/b.mp3"))
        XCTAssertEqual(RangeCore.normalizeCdnHost(" UPOS-SZ-MIRRORALI.bilivideo.com "), "upos-sz-mirrorali.bilivideo.com")
        XCTAssertEqual(RangeCore.normalizeCdnHost("https://upos-sz-mirrorali.bilivideo.com/path"), "upos-sz-mirrorali.bilivideo.com")
        XCTAssertEqual(RangeCore.normalizeCdnHost("example.com"), "")
        XCTAssertEqual(RangeCore.normalizeCdnHost(""), "")
    }

    func testFormatSpeed() {
        XCTAssertEqual(RangeCore.formatSpeed(512 * 1024), "512 KB/s")
        XCTAssertEqual(RangeCore.formatSpeed(1.5 * 1_048_576), "1.5 MB/s")
        XCTAssertEqual(RangeCore.formatSpeed(12 * 1_048_576), "12 MB/s")
    }

    // Ported from BTR dev/shared-core-test.js "range cache: answers only what it holds whole…"
    func testRangeCacheHoldsOverlapsOnce() {
        let cache = RangeCache(limitBytes: 1000)
        func bytes(_ from: Int, _ to: Int) -> Data { Data((from...to).map { UInt8($0 & 255) }) }
        func same(_ got: (bytes: Data, total: Int)?, _ from: Int, _ to: Int) -> Bool {
            guard let got else { return false }
            return got.bytes == bytes(from, to)
        }
        XCTAssertNil(cache.get("a.m4s", start: 0, end: 9))
        cache.put("a.m4s", start: 100, bytes: bytes(100, 199), total: 5000)
        XCTAssertTrue(same(cache.get("a.m4s", start: 100, end: 199), 100, 199))
        XCTAssertTrue(same(cache.get("a.m4s", start: 120, end: 150), 120, 150))
        XCTAssertNil(cache.get("a.m4s", start: 100, end: 200))
        XCTAssertNil(cache.get("a.m4s", start: 99, end: 150))
        XCTAssertNil(cache.get("b.m4s", start: 100, end: 199))
        XCTAssertEqual(cache.get("a.m4s", start: 100, end: 199)?.total, 5000)
        cache.put("a.m4s", start: 150, bytes: bytes(150, 249), total: 5000)
        XCTAssertEqual(cache.size, 150)
        XCTAssertTrue(same(cache.get("a.m4s", start: 100, end: 249), 100, 249))
        cache.put("a.m4s", start: 300, bytes: bytes(300, 399), total: 5000)
        XCTAssertNil(cache.get("a.m4s", start: 200, end: 350))
        cache.put("a.m4s", start: 240, bytes: bytes(240, 309), total: 5000)
        XCTAssertEqual(cache.size, 300)
        XCTAssertTrue(same(cache.get("a.m4s", start: 100, end: 399), 100, 399))
    }

    // Ported from BTR "range cache: copies in and out, drops a file of another length, and the least used first"
    func testRangeCacheEvictsLeastRecentlyUsed() {
        let cache = RangeCache(limitBytes: 300)
        var source = Data(repeating: 7, count: 100)
        cache.put("a.m4s", start: 0, bytes: source, total: 1000)
        source.resetBytes(in: 0..<100)
        XCTAssertTrue(cache.get("a.m4s", start: 0, end: 99)!.bytes.allSatisfy { $0 == 7 })
        cache.put("a.m4s", start: 0, bytes: Data(repeating: 9, count: 100), total: 2000)
        XCTAssertEqual(cache.size, 100)
        XCTAssertEqual(cache.get("a.m4s", start: 0, end: 99)?.total, 2000)
        cache.put("b.m4s", start: 950, bytes: Data(count: 100), total: 1000)
        cache.put("c.m4s", start: 0, bytes: Data(), total: 1000)
        cache.put("d.m4s", start: 0, bytes: Data(count: 301), total: 1000)
        XCTAssertEqual(cache.size, 100)
        cache.put("b.m4s", start: 0, bytes: Data(count: 100), total: 1000)
        cache.put("c.m4s", start: 0, bytes: Data(count: 100), total: 1000)
        XCTAssertNotNil(cache.get("a.m4s", start: 0, end: 99))
        cache.put("d.m4s", start: 0, bytes: Data(count: 100), total: 1000)
        XCTAssertEqual(cache.size, 300)
        XCTAssertNil(cache.get("b.m4s", start: 0, end: 99))
        XCTAssertNotNil(cache.get("a.m4s", start: 0, end: 99))
        XCTAssertNotNil(cache.get("c.m4s", start: 0, end: 99))
        XCTAssertNotNil(cache.get("d.m4s", start: 0, end: 99))
        cache.clear()
        XCTAssertEqual(cache.size, 0)
        XCTAssertNil(cache.get("a.m4s", start: 0, end: 99))
    }
}
