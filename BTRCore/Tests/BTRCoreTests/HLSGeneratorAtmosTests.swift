import XCTest
@testable import BTRCore

final class HLSGeneratorAtmosTests: XCTestCase {
    func testAtmosGetsJOCChannels() {
        let seg = [HLSSegment(range: ByteRange(start: 100, end: 199), duration: 5)]
        let video = HLSVideoRendition(id: "v", codecs: "hvc1.2.4.L153.90", bandwidth: 10_000_000, width: 3840, height: 2160,
                                      initRange: ByteRange(start: 0, end: 99), segments: seg)
        var atmos = HLSAudioRendition(id: "a30250", codecs: "ec-3", bandwidth: 768_000, channels: 6, name: "Dolby Atmos",
                                      initRange: ByteRange(start: 0, end: 99), segments: seg)
        atmos.isAtmos = true
        let aac = HLSAudioRendition(id: "a30280", codecs: "mp4a.40.2", bandwidth: 192_000, name: "192K", isDefault: true,
                                    initRange: ByteRange(start: 0, end: 99), segments: seg)
        let flac = HLSAudioRendition(id: "a30251", codecs: "fLaC", bandwidth: 1_600_000, name: "Hi-Res",
                                     initRange: ByteRange(start: 0, end: 99), segments: seg)
        let m = HLSGenerator.masterPlaylist(videos: [video], audios: [aac, atmos, flac])
        XCTAssertTrue(m.contains(#"CHANNELS="16/JOC""#))
        XCTAssertTrue(m.contains(#"CHANNELS="2""#))
        // One variant per audio family, each naming its own group.
        XCTAssertEqual(m.components(separatedBy: "#EXT-X-STREAM-INF").count - 1, 3)
        XCTAssertTrue(m.contains("fLaC"))
    }
}
