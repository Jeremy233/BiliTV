import XCTest
@testable import BTRCore

final class HLSGeneratorTests: XCTestCase {
    let segs = [
        HLSSegment(range: ByteRange(start: 1000, length: 2_500_000), duration: 5.005),
        HLSSegment(range: ByteRange(start: 2_501_000, length: 1_500_000), duration: 4.9),
    ]
    let aSegs = [
        HLSSegment(range: ByteRange(start: 800, length: 100_000), duration: 5),
        HLSSegment(range: ByteRange(start: 100_800, length: 100_000), duration: 5),
    ]

    func testMediaPlaylistSnapshot() {
        let v = HLSVideoRendition(id: "v-120", codecs: "hev1.1.6.L153.90", bandwidth: 10_000_000, width: 3840, height: 2160,
                                  initRange: ByteRange(start: 0, end: 999), segments: segs)
        XCTAssertEqual(HLSGenerator.mediaPlaylist(v), """
        #EXTM3U
        #EXT-X-VERSION:7
        #EXT-X-TARGETDURATION:6
        #EXT-X-MEDIA-SEQUENCE:0
        #EXT-X-PLAYLIST-TYPE:VOD
        #EXT-X-INDEPENDENT-SEGMENTS
        #EXT-X-MAP:URI="/media/v-120.m4s",BYTERANGE="1000@0"
        #EXTINF:5.00500,
        #EXT-X-BYTERANGE:2500000@1000
        /media/v-120.m4s
        #EXTINF:4.90000,
        #EXT-X-BYTERANGE:1500000@2501000
        /media/v-120.m4s
        #EXT-X-ENDLIST

        """)
    }

    func testMasterSDRHevcWithAACSnapshot() {
        let v = HLSVideoRendition(id: "v-120", codecs: "hev1.1.6.L153.90", bandwidth: 10_000_000, width: 3840, height: 2160,
                                  frameRate: 59.94, initRange: ByteRange(start: 0, end: 999), segments: segs)
        let a = HLSAudioRendition(id: "a-30280", codecs: "mp4a.40.2", bandwidth: 192_000, name: "AAC", isDefault: true,
                                  initRange: ByteRange(start: 0, end: 799), segments: aSegs)
        // peak video: 2_500_000*8/5.005 = 3_996_004 (ceil); avg = 4_000_000*8/9.905 = 3_230_692 (ceil)
        // audio: 160_000 peak, 160_000 avg
        XCTAssertEqual(HLSGenerator.masterPlaylist(videos: [v], audios: [a]), """
        #EXTM3U
        #EXT-X-VERSION:7
        #EXT-X-INDEPENDENT-SEGMENTS
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud-mp4a",NAME="AAC",DEFAULT=YES,AUTOSELECT=YES,CHANNELS="2",URI="/audio/a-30280.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=4156004,AVERAGE-BANDWIDTH=3390692,CODECS="hvc1.1.6.L153.90,mp4a.40.2",RESOLUTION=3840x2160,FRAME-RATE=59.940,VIDEO-RANGE=SDR,AUDIO="aud-mp4a"
        /video/v-120.m3u8

        """)
    }

    func testDolbyVisionProfile5() {
        let v = HLSVideoRendition(id: "v-126", codecs: "dvhe.05.06", bandwidth: 20_000_000, width: 3840, height: 2160, frameRate: 25,
                                  dynamicRange: .pq, dolbyVision: DolbyVisionInfo(profile: 5, level: 6),
                                  initRange: ByteRange(start: 0, end: 999), segments: [])
        let attrs = HLSGenerator.videoCodecAttributes(v)
        XCTAssertEqual(attrs.codecs, "dvh1.05.06")
        XCTAssertNil(attrs.supplemental)
        XCTAssertEqual(attrs.range, .pq)
        let a = HLSAudioRendition(id: "a-30250", codecs: "ec-3", bandwidth: 640_000, channels: 6, name: "Dolby Atmos",
                                  initRange: ByteRange(start: 0, end: 799), segments: [])
        XCTAssertEqual(HLSGenerator.masterPlaylist(videos: [v], audios: [a]), """
        #EXTM3U
        #EXT-X-VERSION:7
        #EXT-X-INDEPENDENT-SEGMENTS
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud-ec3",NAME="Dolby Atmos",DEFAULT=YES,AUTOSELECT=YES,CHANNELS="6",URI="/audio/a-30250.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=20640000,AVERAGE-BANDWIDTH=20640000,CODECS="dvh1.05.06,ec-3",RESOLUTION=3840x2160,FRAME-RATE=25.000,VIDEO-RANGE=PQ,AUDIO="aud-ec3"
        /video/v-126.m3u8

        """)
    }

    func testDolbyVisionProfile8UsesSupplementalCodecs() {
        func rendition(_ compat: Int, base: String? = "hev1.2.4.L153.90") -> HLSVideoRendition {
            HLSVideoRendition(id: "v", codecs: "dvh1.08.06", bandwidth: 1, width: 3840, height: 2160,
                              dolbyVision: DolbyVisionInfo(profile: 8, level: 6, compatibilityID: compat), baseLayerCodecs: base,
                              initRange: ByteRange(start: 0, end: 1), segments: [])
        }
        let p81 = HLSGenerator.videoCodecAttributes(rendition(1))
        XCTAssertEqual(p81.codecs, "hvc1.2.4.L153.90")
        XCTAssertEqual(p81.supplemental, "dvh1.08.06/db1p")
        XCTAssertEqual(p81.range, .pq)
        let p84 = HLSGenerator.videoCodecAttributes(rendition(4))
        XCTAssertEqual(p84.supplemental, "dvh1.08.06/db4h")
        XCTAssertEqual(p84.range, .hlg)
        let p82 = HLSGenerator.videoCodecAttributes(rendition(2, base: nil))
        XCTAssertEqual(p82.codecs, "hvc1.2.4.L153.b0", "synthesized Main10 base layer")
        XCTAssertEqual(p82.supplemental, "dvh1.08.06/db2g")
        XCTAssertEqual(p82.range, .sdr)
        let master = HLSGenerator.masterPlaylist(videos: [rendition(4)], audios: [])
        XCTAssertTrue(master.contains(#"CODECS="hvc1.2.4.L153.90",SUPPLEMENTAL-CODECS="dvh1.08.06/db4h",RESOLUTION=3840x2160,VIDEO-RANGE=HLG"#), master)
        XCTAssertFalse(master.contains("AUDIO="))
    }

    func testHLGAndMultipleAudioGroups() {
        let hdr = HLSVideoRendition(id: "v-125", codecs: "hev1.2.4.L153.90", bandwidth: 15_000_000, width: 3840, height: 2160,
                                    dynamicRange: .hlg, initRange: ByteRange(start: 0, end: 1), segments: [])
        let sdr = HLSVideoRendition(id: "v-80", codecs: "avc1.640032", bandwidth: 3_000_000, width: 1920, height: 1080,
                                    initRange: ByteRange(start: 0, end: 1), segments: [])
        let aac = HLSAudioRendition(id: "a-30280", codecs: "mp4a.40.2", bandwidth: 192_000, initRange: ByteRange(start: 0, end: 1), segments: [])
        let flac = HLSAudioRendition(id: "a-30251", codecs: "fLaC", bandwidth: 1_000_000, name: "Hi-Res", initRange: ByteRange(start: 0, end: 1), segments: [])
        let master = HLSGenerator.masterPlaylist(videos: [sdr, hdr], audios: [aac, flac])
        let inf = master.split(separator: "\n").filter { $0.hasPrefix("#EXT-X-STREAM-INF") }
        XCTAssertEqual(inf.count, 4, "each video once per audio codec group")
        // Richer audio first (AVPlayer starts with the first playable variant), AAC as the fallback.
        XCTAssertTrue(inf[0].contains("RESOLUTION=3840x2160") && inf[0].contains("VIDEO-RANGE=HLG") && inf[0].contains(#"AUDIO="aud-flac""#))
        XCTAssertTrue(inf[0].contains(#"CODECS="hvc1.2.4.L153.90,fLaC""#))
        XCTAssertTrue(inf[1].contains(#"AUDIO="aud-mp4a""#))
        XCTAssertTrue(inf[2].contains(#"CODECS="avc1.640032,fLaC""#) && inf[2].contains("BANDWIDTH=4000000"))
        XCTAssertEqual(master.components(separatedBy: "TYPE=AUDIO").count - 1, 2)
    }

    func testSegmentsFromSidx() throws {
        let file = Fixture.dashFile(segmentSizes: [3000, 4000])
        let sidx = try XCTUnwrap(SIDXParser.parse(file.data.subdata(in: file.indexRange.start..<(file.indexRange.end + 1)), absoluteStart: file.indexRange.start))
        let segs = [HLSSegment](sidx: sidx)
        XCTAssertEqual(segs.map(\.duration), [2, 2])
        XCTAssertEqual(segs.first?.range.start, file.indexRange.end + 1)
    }
}
