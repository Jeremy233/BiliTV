import XCTest
import BiliKit
@testable import BiliPlayback

/// Synthetic playurl `dash` block (no real signed URLs) shaped like BV19u8BzREBk's response.
final class StreamSelectionTests: XCTestCase {
    func stream(_ id: Int, codecid: Int, codecs: String, bw: Int, host: String = "upos-sz-example.bilivideo.com") -> String {
        """
        {"id":\(id),"base_url":"https://\(host)/x/\(id)-\(codecid).m4s?deadline=0&upsig=REDACTED","backup_url":[],
         "bandwidth":\(bw),"mime_type":"video/mp4","codecs":"\(codecs)","width":3840,"height":2160,"frame_rate":"29.970",
         "segment_base":{"initialization":"0-853","index_range":"854-4185"},"codecid":\(codecid)}
        """
    }

    func dash() throws -> DashInfo {
        let json = """
        {"duration":1300,"min_buffer_time":1.5,
         "video":[\(stream(126, codecid: 12, codecs: "hvc1.2.4.H150.90", bw: 12_949_000)),
                  \(stream(120, codecid: 7, codecs: "avc1.640033", bw: 9_421_000)),
                  \(stream(120, codecid: 12, codecs: "hev1.1.6.L153.90", bw: 4_593_000)),
                  \(stream(120, codecid: 13, codecs: "av01.0.00M.10.0.110.01.01.01.0", bw: 2_966_000)),
                  \(stream(80, codecid: 12, codecs: "hev1.1.6.L150.90", bw: 839_000))],
         "audio":[{"id":30280,"base_url":"https://a.example/a.m4s","backup_url":[],"bandwidth":194000,"mime_type":"audio/mp4","codecs":"mp4a.40.2",
                   "segment_base":{"initialization":"0-900","index_range":"901-2000"},"codecid":0},
                  {"id":30216,"base_url":"https://a.example/b.m4s","backup_url":[],"bandwidth":66000,"mime_type":"audio/mp4","codecs":"mp4a.40.2",
                   "segment_base":{"initialization":"0-900","index_range":"901-2000"},"codecid":0}],
         "dolby":{"type":0,"audio":null},"flac":null}
        """
        return try JSONDecoder().decode(DashInfo.self, from: Data(json.utf8))
    }

    func testPicksDolbyVision() throws {
        let p = try StreamSelection(quality: 126).pick(from: dash())
        XCTAssertEqual(p.video.id, 126)
        XCTAssertEqual(p.audio.map(\.id), [30280])
    }

    func testPrefersHEVCOverAVCAndAV1() throws {
        let p = try StreamSelection(quality: 120).pick(from: dash())
        XCTAssertEqual(p.video.id, 120)
        XCTAssertEqual(p.video.codecName, "HEVC")
    }

    func testFallsBackToBestBelowRequested() throws {
        let p = try StreamSelection(quality: 125).pick(from: dash())   // no HDR stream → 120
        XCTAssertEqual(p.video.id, 120)
    }

    func testTracksCarrySidxRanges() throws {
        let t = StreamSelection.tracks(try StreamSelection(quality: 126).pick(from: dash()))
        // video, audio, and the low-res I-frame track for scrubbing thumbnails
        XCTAssertEqual(t.count, 3)
        XCTAssertEqual(t[0].initRange?.end, 853)
        XCTAssertEqual(t[0].indexRange?.start, 854)
        XCTAssertTrue(t[1].isDefault)
        XCTAssertEqual(t[2].kind, .iframe)
        XCTAssertNotNil(t[2].indexRange)
        let noThumbs = { var s = StreamSelection(quality: 126); s.includeThumbnails = false; return s }()
        XCTAssertEqual(StreamSelection.tracks(try noThumbs.pick(from: dash())).count, 2)
    }
}
