import XCTest
@testable import BTRCore

final class SettingsAndPrefetchTests: XCTestCase {
    // MARK: BTRSettings (BTR src/bridge.js DEFAULTS + normalizeSettings)

    func testDefaultsMirrorBTR() {
        let s = BTRSettings.defaults
        XCTAssertEqual(s.mode, .mainland)
        XCTAssertTrue(s.autoConcurrency)
        XCTAssertEqual(s.concurrency, 8)
        XCTAssertEqual(s.bufferAheadSeconds, 45)
        XCTAssertTrue(s.audioAcceleration)
        XCTAssertEqual(s.autoQualityMax, 0)
        XCTAssertEqual(s.customHosts, [])
        XCTAssertEqual(s.memoryLimitBytes, 256 * 1024 * 1024)
        XCTAssertEqual(DownloaderSettings().mode, .mainland)
        XCTAssertEqual(DownloaderSettings().cacheBytes, 256 * 1024 * 1024)
    }

    func testNormalization() {
        var s = BTRSettings()
        s.concurrency = 7
        s.bufferAheadSeconds = 50
        s.autoQualityMax = 100
        s.customHosts = ["UPOS-SZ-MIRRORALI.bilivideo.com", "upos-sz-mirrorali.bilivideo.com", "evil.example.com"]
        let n = s.normalized()
        XCTAssertEqual(n.concurrency, 8, "BTR: 7 is not a thread option")
        XCTAssertEqual(n.bufferAheadSeconds, 45)
        XCTAssertEqual(n.autoQualityMax, 0)
        XCTAssertEqual(n.customHosts, ["upos-sz-mirrorali.bilivideo.com"])
        s.concurrency = 32; s.bufferAheadSeconds = 180; s.autoQualityMax = 116
        XCTAssertEqual(s.normalized().concurrency, 32)
        XCTAssertEqual(s.normalized().bufferAheadSeconds, 180)
        XCTAssertEqual(s.normalized().autoQualityMax, 116)
    }

    func testLenientDecodingAndApply() throws {
        let s = try JSONDecoder().decode(BTRSettings.self, from: Data(#"{"mode":"overseas","bufferAheadSeconds":90,"concurrency":3}"#.utf8))
        XCTAssertEqual(s.mode, .overseas)
        XCTAssertEqual(s.bufferAheadSeconds, 90)
        XCTAssertEqual(s.concurrency, 8, "normalized on decode")
        XCTAssertTrue(s.audioAcceleration, "missing key → default")
        let round = try JSONDecoder().decode(BTRSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(round, s)
        var d = DownloaderSettings()
        d.firstByteTimeoutMs = 1234
        var t = s
        t.audioAcceleration = false
        t.memoryLimitBytes = 64 * 1024 * 1024
        t.apply(to: &d)
        XCTAssertEqual(d.mode, .overseas)
        XCTAssertFalse(d.audioAcceleration)
        XCTAssertEqual(d.cacheBytes, 64 * 1024 * 1024)
        XCTAssertEqual(d.firstByteTimeoutMs, 1234, "transport fields are kept")
    }

    // MARK: Time-based prefetch

    func segments(_ durations: [Double], size: Int = 1000) -> [HLSSegment] {
        durations.enumerated().map { HLSSegment(range: ByteRange(start: $0.offset * size, length: size), duration: $0.element) }
    }

    func testPrefetchCoversBufferAheadSecondsFromRequestedSegment() {
        let segs = segments(Array(repeating: 5, count: 20))
        // Starts 5, 10, …, 40 are < 0 + 45; 45 is not.
        XCTAssertEqual(LocalProxy.prefetchIndices(segments: segs, after: 0, playhead: nil, bufferAheadSeconds: 45, fallbackCount: 3), Array(1...8))
        XCTAssertEqual(LocalProxy.prefetchIndices(segments: segs, after: 10, playhead: nil, bufferAheadSeconds: 30, fallbackCount: 3), Array(11...15))
    }

    func testPrefetchAnchorsOnPlayheadWhenKnown() {
        let segs = segments(Array(repeating: 5, count: 20))
        // Playhead 12 s: horizon 57 s → starts 15…55 = segments 3…11.
        XCTAssertEqual(LocalProxy.prefetchIndices(segments: segs, after: 2, playhead: 12, bufferAheadSeconds: 45, fallbackCount: 3), Array(3...11))
        // Requested segment already past the horizon (player buffered far ahead): nothing more.
        XCTAssertEqual(LocalProxy.prefetchIndices(segments: segs, after: 15, playhead: 10, bufferAheadSeconds: 45, fallbackCount: 3), [])
    }

    func testPrefetchUsesRealDurations() {
        let segs = segments([2, 10, 1, 1, 1, 30, 4])
        // Starts: 0, 2, 12, 13, 14, 15, 45. Window from 0: < 14.
        XCTAssertEqual(LocalProxy.prefetchIndices(segments: segs, after: 0, playhead: nil, bufferAheadSeconds: 14, fallbackCount: 9), [1, 2, 3])
    }

    func testPrefetchFallsBackToSegmentCount() {
        let segs = segments([5, 0, 5, 5, 5, 5])
        XCTAssertEqual(LocalProxy.prefetchIndices(segments: segs, after: 0, playhead: nil, bufferAheadSeconds: 45, fallbackCount: 3), [1, 2, 3])
        XCTAssertEqual(LocalProxy.prefetchIndices(segments: segs, after: 4, playhead: nil, bufferAheadSeconds: 45, fallbackCount: 3), [5])
    }

    func testPrefetchEdges() {
        let segs = segments([5, 5, 5])
        XCTAssertEqual(LocalProxy.prefetchIndices(segments: segs, after: 2, playhead: nil, bufferAheadSeconds: 45, fallbackCount: 3), [])
        XCTAssertEqual(LocalProxy.prefetchIndices(segments: segs, after: 0, playhead: nil, bufferAheadSeconds: 0, fallbackCount: 3), [], "0 disables")
        XCTAssertEqual(LocalProxy.prefetchIndices(segments: [], after: 0, playhead: nil, bufferAheadSeconds: 45, fallbackCount: 3), [])
    }

    /// Records reads and prefetches; serves a synthetic pattern.
    final class RecordingSource: ByteSource, @unchecked Sendable {
        let lock = NSLock()
        var prefetched: [ByteRange] = []
        let total: Int
        init(total: Int) { self.total = total }
        func read(_ range: ByteRange, priority: RequestPriority, deadline: Double?,
                  onChunk: @escaping @Sendable (Data, Int?) async throws -> Void) async throws {
            try await onChunk(Fixture.pattern(range.start, range.length), total)
        }
        func prefetch(_ range: ByteRange) async { lock.withLock { prefetched.append(range) } }
        var snapshot: [ByteRange] { lock.withLock { prefetched } }
    }

    func waitFor(_ count: Int, _ source: RecordingSource) async throws {
        for _ in 0..<200 where source.snapshot.count < count { try await Task.sleep(nanoseconds: 5_000_000) }
    }

    func testProxyPrefetchesByTime() async throws {
        let segs = segments(Array(repeating: 2, count: 10), size: 1000)
        let source = RecordingSource(total: 10_000)
        let proxy = LocalProxy(bufferAheadSeconds: 7)
        try await proxy.start()
        defer { proxy.stop() }
        await proxy.addResource(path: "/media/v.m4s", ProxyResource(source: source, totalLength: 10_000, segments: segs, patchInitSegment: false))
        func get(_ r: ByteRange) async throws {
            var req = URLRequest(url: proxy.url(for: "/media/v.m4s")!)
            req.setValue(r.rangeHeader, forHTTPHeaderField: "Range")
            let (d, resp) = try await URLSession.shared.data(for: req)
            XCTAssertEqual((resp as! HTTPURLResponse).statusCode, 206)
            XCTAssertEqual(d, Fixture.pattern(r.start, r.length))
        }
        // No playhead: starts 2, 4, 6 are within 0 + 7 s.
        try await get(segs[0].range)
        try await waitFor(3, source)
        XCTAssertEqual(source.snapshot, [segs[1].range, segs[2].range, segs[3].range])
        // Playhead reported at 10 s (paused): segment 4 requested → starts 10…16 < 17.
        await proxy.updatePlayback(position: 10, rate: 0)
        try await get(segs[4].range)
        try await waitFor(7, source)
        XCTAssertEqual(Array(source.snapshot.dropFirst(3)), [segs[5].range, segs[6].range, segs[7].range, segs[8].range])
        // Changing the setting at runtime.
        proxy.bufferAheadSeconds = 0
        try await get(segs[5].range)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(source.snapshot.count, 7)
    }

    // MARK: 音频加速 and per-video memory

    func testAudioAccelerationOffFetchesAudioAsOnePiece() async throws {
        let mock = MockTransport()
        var s = BTRSettings()
        s.autoConcurrency = false
        s.audioAcceleration = false
        let d = Downloader(settings: s, transport: mock)
        await d.register(id: "a", source: MediaSource(primary: mediaURL("upos-sz-mirrorali.bilivideo.com")), isAudio: true)
        // A different file (the cache is keyed by path).
        let videoURL = URL(string: "https://upos-sz-mirrorhw.bilivideo.com/upgcxcode/00/00/1/1-1-30120.m4s?deadline=0&upsig=REDACTED")!
        await d.register(id: "v", source: MediaSource(primary: videoURL))
        let audio = try await d.fetch(id: "a", range: ByteRange(start: 0, length: 1024 * 1024), priority: .startup)
        XCTAssertEqual(audio.pieceCount, 1)
        XCTAssertEqual(audio.data, Fixture.pattern(0, 1024 * 1024))
        let video = try await d.fetch(id: "v", range: ByteRange(start: 0, length: 1024 * 1024), priority: .startup)
        XCTAssertGreaterThan(video.pieceCount, 1, "video is still multi-threaded")
        // Switching it back on applies at once.
        s.audioAcceleration = true
        await d.apply(s)
        let again = try await d.fetch(id: "a", range: ByteRange(start: 2 * 1024 * 1024, length: 1024 * 1024), priority: .normal)
        XCTAssertGreaterThan(again.pieceCount, 1)
    }

    /// BiliTV: an audio read takes the next connection before video of its class, and a small one is one piece.
    func testAudioGoesFirstAndSmallAudioIsOnePiece() async throws {
        let mock = MockTransport()
        let host = "upos-sz-mirrorali.bilivideo.com"
        var s = DownloaderSettings()
        s.autoConcurrency = false
        s.concurrency = 1
        s.mode = .custom
        s.customHosts = [host]
        let d = Downloader(transport: mock, settings: s)
        let audioURL = URL(string: "https://\(host)/upgcxcode/00/00/1/1-1-30280.m4s?deadline=0&upsig=REDACTED")!
        await d.register(id: "v", source: MediaSource(primary: mediaURL(host)))
        await d.register(id: "a", source: MediaSource(primary: audioURL), isAudio: true)
        let held = try await d.acquire(.normal, priority: 0, deadline: nil, group: nil)
        let video = Task { try await d.fetch(id: "v", range: ByteRange(start: 0, length: 64 * 1024), priority: .urgent) }
        try await Task.sleep(nanoseconds: 20_000_000)
        let audio = Task { try await d.fetch(id: "a", range: ByteRange(start: 0, length: 200 * 1024), priority: .urgent) }
        try await Task.sleep(nanoseconds: 20_000_000)
        await d.release(held)
        let a = try await audio.value
        _ = try await video.value
        XCTAssertEqual(mock.allRequests().first?.path, audioURL.path, "queued later, served first")
        XCTAssertEqual(a.pieceCount, 1)
        XCTAssertEqual(a.data, Fixture.pattern(0, 200 * 1024))
        await d.update { $0.concurrency = 8 }
        let v = try await d.fetch(id: "v", range: ByteRange(start: 1024 * 1024, length: 200 * 1024), priority: .urgent)
        XCTAssertGreaterThan(v.pieceCount, 1, "video of the same size is still split")
    }

    /// A prefetch AVPlayer joins ranks as the read it now is: an audio prefetch the player waits on goes before
    /// video reads, as an audio read would.
    func testJoinedAudioPrefetchGoesBeforeVideoReads() async throws {
        let mock = MockTransport()
        let host = "upos-sz-mirrorali.bilivideo.com"
        var s = DownloaderSettings()
        s.autoConcurrency = false
        s.concurrency = 1
        s.mode = .custom
        s.customHosts = [host]
        let d = Downloader(transport: mock, settings: s)
        let audioURL = URL(string: "https://\(host)/upgcxcode/00/00/1/1-1-30280.m4s?deadline=0&upsig=REDACTED")!
        await d.register(id: "v", source: MediaSource(primary: mediaURL(host)))
        await d.register(id: "a", source: MediaSource(primary: audioURL), isAudio: true)
        let held = try await d.acquire(.normal, priority: 0, deadline: nil, group: nil)
        let range = ByteRange(start: 0, length: 100 * 1024)
        await d.prefetch(id: "a", range: range)
        try await Task.sleep(nanoseconds: 20_000_000)
        let video = Task { try await d.fetch(id: "v", range: ByteRange(start: 0, length: 64 * 1024), priority: .urgent) }
        try await Task.sleep(nanoseconds: 20_000_000)
        let audio = Task { try await d.fetch(id: "a", range: range, priority: .urgent) }
        try await Task.sleep(nanoseconds: 20_000_000)
        await d.release(held)
        _ = try await (audio.value, video.value)
        XCTAssertEqual(mock.allRequests().first?.path, audioURL.path)
    }

    /// With 音频加速 off a startup audio read queues as urgent (BTR: no startup class for plain audio).
    func testPlainAudioQueuesAsUrgent() async throws {
        let mock = MockTransport()
        let host = "upos-sz-mirrorali.bilivideo.com"
        var s = DownloaderSettings()
        s.autoConcurrency = false
        s.concurrency = 1
        s.audioAcceleration = false
        s.mode = .custom
        s.customHosts = [host]
        let d = Downloader(transport: mock, settings: s)
        let audioURL = URL(string: "https://\(host)/upgcxcode/00/00/1/1-1-30280.m4s?deadline=0&upsig=REDACTED")!
        await d.register(id: "v", source: MediaSource(primary: mediaURL(host)))
        await d.register(id: "a", source: MediaSource(primary: audioURL), isAudio: true)
        let held = try await d.acquire(.normal, priority: 0, deadline: nil, group: nil)
        let video = Task { try await d.fetch(id: "v", range: ByteRange(start: 0, length: 64 * 1024), priority: .urgent) }
        try await Task.sleep(nanoseconds: 20_000_000)
        let audio = Task { try await d.fetch(id: "a", range: ByteRange(start: 0, length: 64 * 1024), priority: .startup) }
        try await Task.sleep(nanoseconds: 20_000_000)
        await d.release(held)
        _ = try await (audio.value, video.value)
        XCTAssertEqual(mock.allRequests().first?.path, audioURL.path)
    }

    func testPerVideoMemoryCapTrimAndClear() async throws {
        let mock = MockTransport()
        var s = DownloaderSettings()
        s.autoConcurrency = false
        s.cacheBytes = 3 * 1024 * 1024
        let d = Downloader(transport: mock, settings: s)
        await d.register(id: "v", source: MediaSource(primary: mediaURL("upos-sz-mirrorali.bilivideo.com")))
        for i in 0..<4 { _ = try await d.fetch(id: "v", range: ByteRange(start: i * 1024 * 1024, length: 1024 * 1024), priority: .normal) }
        let size = await d.cacheSize
        XCTAssertEqual(size, 3 * 1024 * 1024, "capped")
        let back = try await d.fetch(id: "v", range: ByteRange(start: 3 * 1024 * 1024, length: 1000), priority: .urgent)
        XCTAssertTrue(back.fromCache, "seeking back is served from memory")
        await d.trimCache(toBytes: 1024 * 1024)
        let trimmed = await d.cacheSize
        XCTAssertEqual(trimmed, 1024 * 1024)
        await d.update { $0.cacheBytes = 0 }
        let none = await d.cacheSize
        XCTAssertEqual(none, 0)
        await d.update { $0.cacheBytes = 3 * 1024 * 1024 }
        _ = try await d.fetch(id: "v", range: ByteRange(start: 0, length: 1024 * 1024), priority: .normal)
        await d.endVideo()
        let ended = await d.cacheSize
        XCTAssertEqual(ended, 0, "closing the player gives the memory back")
        _ = try await d.fetch(id: "v", range: ByteRange(start: 0, length: 1024 * 1024), priority: .normal)
        await d.newVideo()
        let cleared = await d.cacheSize
        XCTAssertEqual(cleared, 0, "a new video starts with empty memory")
    }
}
