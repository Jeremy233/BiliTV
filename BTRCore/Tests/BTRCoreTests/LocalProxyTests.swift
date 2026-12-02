import XCTest
@testable import BTRCore

final class LocalProxyTests: XCTestCase {
    var tempFile: URL!
    var fileData: Data!
    var proxy: LocalProxy!
    let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    override func setUp() async throws {
        fileData = Fixture.pattern(0, 3 * 1024 * 1024 + 17)
        tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("btr-proxy-\(UUID().uuidString).m4s")
        try fileData.write(to: tempFile)
        proxy = LocalProxy(bufferAheadSeconds: 0)
        try await proxy.start()
    }

    override func tearDown() async throws {
        proxy.stop()
        try? FileManager.default.removeItem(at: tempFile)
    }

    func get(_ path: String, range: String? = nil, method: String = "GET") async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: proxy.url(for: path)!)
        req.httpMethod = method
        if let range { req.setValue(range, forHTTPHeaderField: "Range") }
        let (data, response) = try await session.data(for: req)
        return (data, response as! HTTPURLResponse)
    }

    func testServesLocalFileOverByteRanges() async throws {
        await proxy.addResource(path: "/media/f.m4s", ProxyResource(source: FileByteSource(url: tempFile), totalLength: fileData.count, patchInitSegment: false))
        XCTAssertEqual(proxy.baseURL?.host, "127.0.0.1")
        XCTAssertNotEqual(proxy.baseURL?.port, 0)

        let (d1, r1) = try await get("/media/f.m4s", range: "bytes=100-199")
        XCTAssertEqual(r1.statusCode, 206)
        XCTAssertEqual(r1.value(forHTTPHeaderField: "Content-Range"), "bytes 100-199/\(fileData.count)")
        XCTAssertEqual(r1.value(forHTTPHeaderField: "Accept-Ranges"), "bytes")
        XCTAssertEqual(d1, fileData.subdata(in: 100..<200))

        let start = 1_000_000
        let (d2, r2) = try await get("/media/f.m4s", range: "bytes=\(start)-")
        XCTAssertEqual(r2.statusCode, 206)
        XCTAssertEqual(d2, fileData.subdata(in: start..<fileData.count), "open-ended range to EOF")

        let (d3, r3) = try await get("/media/f.m4s", range: "bytes=\(fileData.count - 10)-\(fileData.count + 1000)")
        XCTAssertEqual(r3.statusCode, 206)
        XCTAssertEqual(d3.count, 10, "end clamped to file length")

        let (_, r4) = try await get("/media/f.m4s", range: "bytes=\(fileData.count)-")
        XCTAssertEqual(r4.statusCode, 416)

        let (d5, r5) = try await get("/media/f.m4s")
        XCTAssertEqual(r5.statusCode, 200)
        XCTAssertEqual(d5, fileData)

        let (d6, r6) = try await get("/media/f.m4s", range: "bytes=0-1", method: "HEAD")
        XCTAssertEqual(r6.statusCode, 206)
        XCTAssertTrue(d6.isEmpty)

        let (_, r7) = try await get("/nope")
        XCTAssertEqual(r7.statusCode, 404)

        let stats = await proxy.stats()
        XCTAssertGreaterThanOrEqual(stats.requests, 7)
        XCTAssertGreaterThan(stats.bytesServed, fileData.count)
    }

    func testServesPlaylists() async throws {
        await proxy.setPlaylist(path: "/master.m3u8", body: "#EXTM3U\n")
        let (d, r) = try await get("/master.m3u8")
        XCTAssertEqual(r.statusCode, 200)
        XCTAssertEqual(r.value(forHTTPHeaderField: "Content-Type"), "application/vnd.apple.mpegurl")
        XCTAssertEqual(String(decoding: d, as: UTF8.self), "#EXTM3U\n")
    }

    func testManySequentialAndConcurrentRequests() async throws {
        await proxy.addResource(path: "/media/f.m4s", ProxyResource(source: FileByteSource(url: tempFile), totalLength: fileData.count, patchInitSegment: false))
        let ranges = (0..<24).map { i in ByteRange(start: i * 100_000, length: 50_000 + i) }
        try await withThrowingTaskGroup(of: Void.self) { g in
            for r in ranges {
                g.addTask {
                    let (d, resp) = try await self.get("/media/f.m4s", range: r.rangeHeader)
                    XCTAssertEqual(resp.statusCode, 206)
                    XCTAssertEqual(d, self.fileData.subdata(in: r.start..<(r.end + 1)))
                }
            }
            try await g.waitForAll()
        }
    }

    func testPatchesInitSegmentAndStreamsFromDownloader() async throws {
        // Full pipeline: mock CDN → Downloader → sidx → HLS → proxy → URLSession.
        let file = Fixture.dashFile(segmentSizes: [300_000, 400_000, 250_000], sampleEntry: "hev1")
        let mock = MockTransport(file: file.data)
        var s = DownloaderSettings()
        s.autoConcurrency = false
        s.mode = .mainland
        let downloader = Downloader(transport: mock, settings: s)
        proxy.stop()
        let session = BTRPlaybackSession(downloader: downloader, proxy: LocalProxy(downloader: downloader, bufferAheadSeconds: 3))
        var track = DashTrack(id: "v-120", kind: .video, source: MediaSource(primary: mediaURL("upos-sz-mirrorali.bilivideo.com")),
                              codecs: "hev1.1.6.L153.90", bandwidth: 10_000_000)
        track.width = 3840; track.height = 2160
        let master = try await session.prepare(tracks: [track])
        proxy = session.proxy
        XCTAssertEqual(master.path, "/master.m3u8")

        let (m, _) = try await get("/master.m3u8")
        XCTAssertTrue(String(decoding: m, as: UTF8.self).contains(#"CODECS="hvc1.1.6.L153.90""#))
        let (mp, _) = try await get("/video/v-120.m3u8")
        let playlist = String(decoding: mp, as: UTF8.self)
        XCTAssertTrue(playlist.contains(#"#EXT-X-MAP:URI="/media/v-120.m4s",BYTERANGE="\#(file.initRange.length)@0""#), playlist)
        XCTAssertEqual(playlist.components(separatedBy: "#EXTINF:2.00000,").count - 1, 3)

        // Init segment comes back patched to hvc1.
        let (ini, ir) = try await get("/media/v-120.m4s", range: file.initRange.rangeHeader)
        XCTAssertEqual(ir.statusCode, 206)
        XCTAssertEqual(ini.count, file.initRange.length)
        XCTAssertNotNil(ini.range(of: Data("hvc1".utf8)))
        XCTAssertNil(ini.range(of: Data("hev1".utf8)))

        // A media segment, byte-exact.
        let seg = ByteRange(start: file.indexRange.end + 1, length: 300_000)
        let (sd, sr) = try await get("/media/v-120.m4s", range: seg.rangeHeader)
        XCTAssertEqual(sr.statusCode, 206)
        XCTAssertEqual(sr.value(forHTTPHeaderField: "Content-Range"), "bytes \(seg.start)-\(seg.end)/\(file.data.count)")
        XCTAssertEqual(sd, file.data.subdata(in: seg.start..<(seg.end + 1)))

        // The next segment was prefetched: asking for it hits the cache / joins the download.
        try await Task.sleep(nanoseconds: 300_000_000)
        let next = ByteRange(start: seg.end + 1, length: 400_000)
        let before = mock.allRequests().count
        let (nd, _) = try await get("/media/v-120.m4s", range: next.rangeHeader)
        XCTAssertEqual(nd, file.data.subdata(in: next.start..<(next.end + 1)))
        XCTAssertEqual(mock.allRequests().count, before, "served from the prefetch")

        let stats = await session.proxy.stats()
        XCTAssertNotNil(stats.downloader)
        XCTAssertFalse(stats.downloader!.nodes.isEmpty)
        var iterator = session.proxy.statsStream(interval: 0.05).makeAsyncIterator()
        let live = await iterator.next()
        XCTAssertNotNil(live?.downloader)
    }
}
