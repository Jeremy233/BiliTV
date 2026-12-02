import XCTest
@testable import BTRCore

final class SIDXParserTests: XCTestCase {
    func testParsesVersion0WithAbsoluteOffsets() throws {
        let sidx = Fixture.sidx(timescale: 1000, ept: 0, firstOffset: 0,
                                refs: [.init(size: 1000, duration: 2000), .init(size: 1500, duration: 2000), .init(size: 700, duration: 1500)])
        let index = try XCTUnwrap(SIDXParser.parse(Data(sidx), absoluteStart: 5000))
        XCTAssertEqual(index.timescale, 1000)
        XCTAssertEqual(index.segments.count, 3)
        let first = 5000 + sidx.count
        XCTAssertEqual(index.segments.map(\.range), [
            ByteRange(start: first, length: 1000), ByteRange(start: first + 1000, length: 1500), ByteRange(start: first + 2500, length: 700),
        ])
        XCTAssertEqual(index.segments.map(\.startTime), [0, 2, 4])
        XCTAssertEqual(index.segments.last?.endTime, 5.5)
        XCTAssertEqual(index.segments[1].durationSeconds, 2)
        XCTAssertEqual(index.totalDuration, 5.5)
    }

    func testParsesVersion1FirstOffsetAndSkipsHierarchicalRefs() throws {
        let sidx = Fixture.sidx(version: 1, timescale: 90000, ept: 90000, firstOffset: 10,
                                refs: [.init(size: 400, duration: 180_000), .init(size: 300, duration: 90000, hierarchical: true),
                                       .init(size: 500, duration: 90000)])
        // Something before the sidx in the buffer: the parser walks to it.
        let buffer = Fixture.box("free", [0, 0, 0, 0]) + sidx
        let index = try XCTUnwrap(SIDXParser.parse(Data(buffer)))
        XCTAssertEqual(index.earliestPresentationTime, 90000)
        XCTAssertEqual(index.segments.count, 2, "type-1 reference is not a media segment")
        let base = buffer.count + 10
        XCTAssertEqual(index.segments[0].range, ByteRange(start: base, length: 400))
        XCTAssertEqual(index.segments[1].range, ByteRange(start: base + 700, length: 500), "the hierarchical ref still advances bytes")
        XCTAssertEqual(index.segments[0].startTime, 1)
        XCTAssertEqual(index.segments[1].startTime, 4, "…and time")
    }

    func testRejectsMalformed() {
        XCTAssertNil(SIDXParser.parse(Data()))
        XCTAssertNil(SIDXParser.parse(Data(Fixture.box("moov", [1, 2, 3]))))
        XCTAssertNil(SIDXParser.parse(Data(Fixture.sidx(timescale: 0, refs: [.init(size: 1, duration: 1)]))), "zero timescale")
        XCTAssertNil(SIDXParser.parse(Data(Fixture.sidx(refs: [.init(size: 0, duration: 1)]))), "zero size reference")
        XCTAssertNil(SIDXParser.parse(Data(Fixture.sidx(refs: []))), "no references")
        let truncated = Fixture.sidx(refs: [.init(size: 10, duration: 1), .init(size: 10, duration: 1)])
        XCTAssertNil(SIDXParser.parse(Data(truncated.dropLast(4))))
        var bad = Fixture.sidx(refs: [.init(size: 10, duration: 1)])
        bad[8] = 2 // version 2
        XCTAssertNil(SIDXParser.parse(Data(bad)))
    }

    func testSegmentIndexAt() throws {
        let index = try XCTUnwrap(SIDXParser.parse(Data(Fixture.sidx(refs: (0..<5).map { _ in .init(size: 10, duration: 2000) }))))
        XCTAssertEqual(SIDXParser.segmentIndex(at: 0, in: index.segments), 0)
        XCTAssertEqual(SIDXParser.segmentIndex(at: 3.9, in: index.segments), 1)
        XCTAssertEqual(SIDXParser.segmentIndex(at: 4, in: index.segments), 2)
        XCTAssertEqual(SIDXParser.segmentIndex(at: 999, in: index.segments), 4)
        XCTAssertEqual(SIDXParser.segmentIndex(at: -5, in: index.segments), 0)
        XCTAssertEqual(SIDXParser.segmentIndex(at: 1, in: []), -1)
    }

    func testLocatesInitAndIndexRanges() throws {
        let file = Fixture.dashFile(segmentSizes: [5000, 6000, 7000])
        let layout = try XCTUnwrap(SIDXParser.locateLayout(head: file.data.prefix(file.indexRange.end + 20)))
        XCTAssertEqual(layout.initRange, file.initRange)
        XCTAssertEqual(layout.indexRange, file.indexRange)
        let sidx = try XCTUnwrap(SIDXParser.parse(file.data.subdata(in: layout.indexRange.start..<(layout.indexRange.end + 1)),
                                                  absoluteStart: layout.indexRange.start))
        XCTAssertEqual(sidx.segments.first?.range.start, file.indexRange.end + 1)
        XCTAssertEqual(sidx.segments.last?.range.end, file.data.count - 1)
        // The moof boxes in the fixture really are where the sidx says.
        for s in sidx.segments {
            XCTAssertEqual(String(decoding: file.data[(s.range.start + 4)..<(s.range.start + 8)], as: UTF8.self), "moof")
        }
        XCTAssertNil(SIDXParser.locateLayout(head: Data(Fixture.initSegment())), "no sidx")
    }

    func testInitSegmentPatcher() {
        let original = Data(Fixture.initSegment(sampleEntry: "hev1"))
        let (patched, entries) = InitSegmentPatcher.patch(original)
        XCTAssertEqual(entries, ["hvc1"])
        XCTAssertEqual(patched.count, original.count)
        XCTAssertNotNil(patched.range(of: Data("hvc1".utf8)))
        XCTAssertNil(patched.range(of: Data("hev1".utf8)))
        XCTAssertEqual(InitSegmentPatcher.patch(Data(Fixture.initSegment(sampleEntry: "dvhe"))).sampleEntries, ["dvh1"])
        XCTAssertEqual(InitSegmentPatcher.patch(Data(Fixture.initSegment(sampleEntry: "avc1"))).sampleEntries, ["avc1"])
        XCTAssertEqual(InitSegmentPatcher.patchCodecs("hev1.1.6.L150.90,mp4a.40.2"), "hvc1.1.6.L150.90,mp4a.40.2")
        XCTAssertEqual(InitSegmentPatcher.patchCodecs("dvhe.05.06"), "dvh1.05.06")
    }
}
