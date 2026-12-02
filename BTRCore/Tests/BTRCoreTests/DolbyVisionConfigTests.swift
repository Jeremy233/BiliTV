import XCTest
@testable import BTRCore

final class DolbyVisionConfigTests: XCTestCase {
    /// Synthetic `dvvC` box with the values Bilibili's 杜比视界 streams carry: profile 8, level 7,
    /// RPU + BL present, compatibility ID 4 (HLG).
    func dvvC(profile: Int, level: Int, compat: Int) -> Data {
        var d = Data([0, 0, 0, 32]) + Data("dvvC".utf8)
        d += Data([1, 0,
                   UInt8(profile << 1) | UInt8(level >> 5),
                   UInt8((level & 0x1f) << 3) | 0b101,
                   UInt8(compat << 4)])
        d += Data(repeating: 0, count: 19)
        return d
    }

    func testParsesProfile84() {
        let initSeg = Data(repeating: 0xAB, count: 100) + dvvC(profile: 8, level: 7, compat: 4) + Data(repeating: 0, count: 20)
        XCTAssertEqual(DolbyVisionConfig.parse(initSegment: initSeg), DolbyVisionInfo(profile: 8, level: 7, compatibilityID: 4))
    }

    func testParsesProfile5() {
        XCTAssertEqual(DolbyVisionConfig.parse(initSegment: dvvC(profile: 5, level: 9, compat: 0)),
                       DolbyVisionInfo(profile: 5, level: 9, compatibilityID: 0))
    }

    func testNoBoxIsNil() {
        XCTAssertNil(DolbyVisionConfig.parse(initSegment: Data(repeating: 0, count: 500)))
    }

    func testProfile84PlaylistAttributes() {
        var v = HLSVideoRendition(id: "v-126", codecs: "hvc1.2.4.H150.90", bandwidth: 13_000_000, width: 3840, height: 2160,
                                  initRange: ByteRange(start: 0, end: 853), segments: [])
        v.dolbyVision = DolbyVisionInfo(profile: 8, level: 7, compatibilityID: 4)
        v.baseLayerCodecs = "hvc1.2.4.H150.90"
        let a = HLSGenerator.videoCodecAttributes(v)
        XCTAssertEqual(a.codecs, "hvc1.2.4.H150.90")
        XCTAssertEqual(a.supplemental, "dvh1.08.07/db4h")
        XCTAssertEqual(a.range, .hlg)
    }
}

/// Real Bilibili init segments (see InitSegments/README.md).
final class RealInitSegmentTests: XCTestCase {
    func load(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "mp4", subdirectory: "InitSegments"))
        return try Data(contentsOf: url)
    }

    func testHDRTrueColorIsPQWithoutDolbyVision() throws {
        let d = try load("hdr125")
        XCTAssertEqual(VideoRangeProbe.dynamicRange(initSegment: d), .pq)
        XCTAssertNil(DolbyVisionConfig.parse(initSegment: d))
    }

    func testDolbyVisionIsProfile84OnHLG() throws {
        let d = try load("dv126")
        XCTAssertEqual(VideoRangeProbe.dynamicRange(initSegment: d), .hlg)
        XCTAssertEqual(DolbyVisionConfig.parse(initSegment: d), DolbyVisionInfo(profile: 8, level: 7, compatibilityID: 4))
    }

    func testFourKIsSDR() throws {
        let d = try load("sdr120")
        XCTAssertEqual(VideoRangeProbe.dynamicRange(initSegment: d), .sdr)
        XCTAssertNil(DolbyVisionConfig.parse(initSegment: d))
    }
}
