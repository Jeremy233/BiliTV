import XCTest
@testable import BTRCore

final class PlaybackBenchTests: XCTestCase {
    let base = URL(string: "http://127.0.0.1:8080/master.m3u8")!

    func testPicksFirstVariantAndItsDefaultAudio() throws {
        let segs = [HLSSegment(range: ByteRange(start: 100, end: 199), duration: 5)]
        let v = HLSVideoRendition(id: "v", codecs: "hvc1.2.4.L153.90", bandwidth: 1, width: 3840, height: 2160,
                                  initRange: ByteRange(start: 0, end: 99), segments: segs)
        let ec3 = HLSAudioRendition(id: "a-ec3", codecs: "ec-3", bandwidth: 1, channels: 6, isDefault: true,
                                    initRange: ByteRange(start: 0, end: 99), segments: segs)
        let aac = HLSAudioRendition(id: "a-aac", codecs: "mp4a.40.2", bandwidth: 1, isDefault: true,
                                    initRange: ByteRange(start: 0, end: 99), segments: segs)
        let master = HLSGenerator.masterPlaylist(videos: [v], audios: [aac, ec3])
        let picked = try XCTUnwrap(PlaybackBench.variant(master: master, base: base))
        XCTAssertEqual(picked.video.absoluteString, "http://127.0.0.1:8080/video/v.m3u8")
        XCTAssertEqual(picked.audio?.absoluteString, "http://127.0.0.1:8080/audio/a-ec3.m3u8", "the first variant's group, as AVPlayer starts")
    }

    func testReadsMediaPlaylist() throws {
        let segs = [HLSSegment(range: ByteRange(start: 1000, length: 500), duration: 5.005),
                    HLSSegment(range: ByteRange(start: 1500, length: 700), duration: 4.9)]
        let playlist = HLSGenerator.mediaPlaylist(mediaURI: "/media/v.m4s", initRange: ByteRange(start: 0, end: 999), segments: segs)
        let t = try XCTUnwrap(PlaybackBench.track(playlist: playlist, base: base))
        XCTAssertEqual(t.media.absoluteString, "http://127.0.0.1:8080/media/v.m4s")
        XCTAssertEqual(t.initRange, ByteRange(start: 0, end: 999))
        XCTAssertEqual(t.segments.map(\.range), segs.map(\.range))
        XCTAssertEqual(t.segments.map(\.start), [0, 5.005])
    }

    func testMedian() {
        XCTAssertNil(PlaybackBench.median([]))
        XCTAssertEqual(PlaybackBench.median([3, 1, 2]), 2)
        XCTAssertEqual(PlaybackBench.median([4, 1, 2, 3]), 2.5)
    }

    /// The emulated player through the whole pipeline: mock CDN → Downloader → proxy → player.
    func testTimesStartAndSeeks() async throws {
        let video = Fixture.dashFile(segmentSizes: Array(repeating: 60_000, count: 12), durationMs: 2000)
        let audio = Fixture.dashFile(segmentSizes: Array(repeating: 8_000, count: 12), durationMs: 2000, sampleEntry: "mp4a")
        let mock = MockTransport(file: video.data)
        let audioMock = MockTransport(file: audio.data)
        final class Split: RangeTransport, @unchecked Sendable {
            let video: MockTransport, audio: MockTransport
            init(_ v: MockTransport, _ a: MockTransport) { video = v; audio = a }
            var name: String { "split" }
            func fetch(_ r: TransportRequest, into rec: ByteRecorder) async throws -> TransportResponse {
                try await (r.url.path.contains("30280") ? audio : video).fetch(r, into: rec)
            }
            func invalidate() {}
        }
        var s = DownloaderSettings()
        s.autoConcurrency = false
        s.mode = .mainland
        let downloader = Downloader(transport: Split(mock, audioMock), settings: s)
        let session = BTRPlaybackSession(downloader: downloader, proxy: LocalProxy(downloader: downloader, bufferAheadSeconds: 6))
        defer { session.proxy.stop() }
        var v = DashTrack(id: "v", kind: .video, source: MediaSource(primary: mediaURL("upos-sz-mirrorali.bilivideo.com")),
                          codecs: "hev1.1.6.L153.90", bandwidth: 240_000)
        v.initRange = video.initRange; v.indexRange = video.indexRange
        let audioURL = URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/00/00/1/1-1-30280.m4s?deadline=0&upsig=REDACTED")!
        var a = DashTrack(id: "a", kind: .audio, source: MediaSource(primary: audioURL), codecs: "mp4a.40.2", bandwidth: 32_000)
        a.initRange = audio.initRange; a.indexRange = audio.indexRange; a.isDefault = true
        let master = try await session.prepare(tracks: [v, a])
        var plan = PlaybackBench.Plan()
        plan.seeks = [15]
        plan.fillSeconds = 0.2
        plan.watchSeconds = 0.2
        plan.readySeconds = 4
        plan.timeoutSeconds = 10
        final class Heads: @unchecked Sendable { let lock = NSLock(); var positions: [Double] = [] }
        let heads = Heads()
        let proxy = session.proxy
        let report = try await PlaybackBench.run(master: master, plan: plan,
                                                 playback: { p, _ in heads.lock.withLock { heads.positions.append(p) } },
                                                 stats: { await proxy.stats() })
        XCTAssertNotNil(report.start.playable)
        XCTAssertNotNil(report.start.ready)
        XCTAssertEqual(report.seeks.map(\.position), [15])
        XCTAssertNotNil(report.seeks.first?.firstByte)
        XCTAssertNotNil(report.seeks.first?.ready)
        XCTAssertLessThanOrEqual(report.seeks[0].firstByte!, report.seeks[0].playable!)
        XCTAssertTrue(heads.lock.withLock { heads.positions.contains(15) }, "a seek reports the new playhead at once")
        XCTAssertGreaterThan(report.servedBytes, 0)
        XCTAssertGreaterThan(report.downloadedBytes, 0)
        XCTAssertGreaterThan(report.connectionsOpened, 0)
        XCTAssertTrue(report.lines.contains { $0.hasPrefix("seek to 15 s:") })
    }
}
