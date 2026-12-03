import XCTest
@testable import BTRCore

/// BiliTV: what a jump does to the downloads of the old position.
final class SeekTests: XCTestCase {
    let host = "upos-sz-mirrorali.bilivideo.com"

    func downloader(_ mock: MockTransport) async -> Downloader {
        mock.behaviors = [host: .slow(bytesPerChunk: 16 * 1024, delayMs: 20)]
        var s = DownloaderSettings()
        s.autoConcurrency = false
        s.concurrency = 2
        s.mode = .custom
        s.customHosts = [host]
        let d = Downloader(transport: mock, settings: s)
        await d.register(id: "v", source: MediaSource(primary: mediaURL(host)))
        return d
    }

    func idle(_ d: Downloader) async throws {
        for _ in 0..<100 {
            if await d.stats().activeRequests == 0 { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("downloads still running")
    }

    let old = ByteRange(start: 0, length: 1024 * 1024)
    let elsewhere = ByteRange(start: 4 * 1024 * 1024, length: 1024 * 1024)

    func testReadThePlayerStillWaitsOnIsNeverStopped() async throws {
        let d = await downloader(MockTransport())
        let read = Task { try await d.fetch(id: "v", range: old, priority: .urgent) }
        try await Task.sleep(nanoseconds: 50_000_000)
        await d.retarget(id: "v", keep: elsewhere)
        let result = try await read.value
        XCTAssertEqual(result.data, Fixture.pattern(old.start, old.length))
    }

    func testAbandonedReadOutsideTheWindowStops() async throws {
        let mock = MockTransport()
        let d = await downloader(mock)
        let read = Task { try await d.fetch(id: "v", range: old, priority: .urgent) }
        try await Task.sleep(nanoseconds: 50_000_000)
        await d.retarget(id: "v", keep: elsewhere)
        let hungUp = systemMilliseconds()
        read.cancel()
        do { _ = try await read.value; XCTFail("cancelled") } catch {}
        XCTAssertLessThan(systemMilliseconds() - hungUp, 200, "the reader leaves at once")
        try await idle(d)
        let sent = mock.allRequests().count
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(mock.allRequests().count, sent, "nothing more is asked for")
        let cached = await d.cached(id: "v", range: old)
        XCTAssertNil(cached)
    }

    func testAbandonedReadInsideTheWindowFinishesAsPrefetch() async throws {
        let d = await downloader(MockTransport())
        let read = Task { try await d.fetch(id: "v", range: old, priority: .urgent) }
        try await Task.sleep(nanoseconds: 50_000_000)
        await d.retarget(id: "v", keep: ByteRange(start: 0, length: 2 * 1024 * 1024))
        read.cancel()
        _ = try? await read.value
        for _ in 0..<300 {
            if await d.cached(id: "v", range: old) != nil { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("the download inside the window was not finished")
    }

    func testRetargetStopsPrefetchOutsideAndKeepsInside() async throws {
        let d = await downloader(MockTransport())
        let inside = ByteRange(start: elsewhere.start, length: 256 * 1024)
        await d.prefetch(id: "v", range: old)
        await d.prefetch(id: "v", range: inside)
        try await Task.sleep(nanoseconds: 50_000_000)
        await d.retarget(id: "v", keep: elsewhere)
        for _ in 0..<300 {
            if await d.cached(id: "v", range: inside) != nil { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let kept = await d.cached(id: "v", range: inside)
        XCTAssertNotNil(kept, "prefetch inside the window carries on")
        try await idle(d)
        let dropped = await d.cached(id: "v", range: old)
        XCTAssertNil(dropped, "prefetch at the old position stopped")
    }

    /// A download stopped by a jump is forgotten at once: AVPlayer asking for k+1 just before k (out of order) must
    /// not have k's read join a prefetch that is unwinding and get its cancellation.
    func testReadAfterAStoppedPrefetchGetsItsBytes() async throws {
        let d = await downloader(MockTransport())
        let next = ByteRange(start: old.end + 1, length: 1024 * 1024)
        await d.prefetch(id: "v", range: old)
        try await Task.sleep(nanoseconds: 50_000_000)
        await d.retarget(id: "v", keep: ByteRange(start: next.start, end: next.end + 4 * 1024 * 1024))
        await d.retarget(id: "v", keep: ByteRange(start: old.start, end: next.end + 4 * 1024 * 1024))
        let result = try await d.fetch(id: "v", range: old, priority: .urgent)
        XCTAssertEqual(result.data, Fixture.pattern(old.start, old.length))
    }

    func testCancelledFollowerLeavesOthersGetTheirBytes() async throws {
        let d = await downloader(MockTransport())
        let first = Task { try await d.fetch(id: "v", range: old, priority: .urgent) }
        try await Task.sleep(nanoseconds: 20_000_000)
        let second = Task { try await d.fetch(id: "v", range: old, priority: .urgent) }
        try await Task.sleep(nanoseconds: 20_000_000)
        first.cancel()
        do { _ = try await first.value; XCTFail("cancelled") } catch {}
        let result = try await second.value
        XCTAssertEqual(result.data, Fixture.pattern(old.start, old.length))
    }

    func testNewVideoStopsTheLastVideosDownloads() async throws {
        let d = await downloader(MockTransport())
        await d.prefetch(id: "v", range: old)
        try await Task.sleep(nanoseconds: 50_000_000)
        await d.newVideo()
        try await idle(d)
    }

    // MARK: Prime

    func primed(_ behavior: MockTransport.Behavior) async throws -> (BTRPlaybackSession, MockTransport, Fixture.File) {
        let file = Fixture.dashFile(segmentSizes: [300_000, 400_000, 250_000, 250_000], sampleEntry: "hev1")
        let mock = MockTransport(file: file.data)
        mock.behaviors = [host: behavior]
        var s = DownloaderSettings()
        s.autoConcurrency = false
        s.mode = .custom
        s.customHosts = [host]
        let downloader = Downloader(transport: mock, settings: s)
        let session = BTRPlaybackSession(downloader: downloader, proxy: LocalProxy(downloader: downloader, bufferAheadSeconds: 0))
        var track = DashTrack(id: "v", kind: .video, source: MediaSource(primary: mediaURL(host)), codecs: "hev1.1.6.L153.90", bandwidth: 1)
        track.initRange = file.initRange; track.indexRange = file.indexRange
        _ = try await session.prepare(tracks: [track], startPosition: 2.5)
        return (session, mock, file)
    }

    func segment(_ file: Fixture.File, _ i: Int) -> ByteRange {
        let sizes = [300_000, 400_000, 250_000, 250_000]
        return ByteRange(start: file.indexRange.end + 1 + sizes[..<i].reduce(0, +), length: sizes[i])
    }

    func testPrimeStartsTheStartSegmentBeforeThePlayerAsks() async throws {
        let (session, mock, file) = try await primed(.ok)
        defer { session.proxy.stop() }
        let start = segment(file, 1)  // 2 s segments: 2.5 s is in the second
        for _ in 0..<200 where await session.downloader.cached(id: "v", range: start) == nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(mock.allRequests().contains { segment(file, 0).overlaps($0.range) }, "only the start segment")
        let asked = mock.allRequests().count
        var req = URLRequest(url: session.proxy.url(for: "/media/v.m4s")!)
        req.setValue(start.rangeHeader, forHTTPHeaderField: "Range")
        let (data, _) = try await URLSession.shared.data(for: req)
        XCTAssertEqual(data, file.data.subdata(in: start.start..<(start.end + 1)))
        XCTAssertEqual(mock.allRequests().count, asked, "the player's read was served from the prime")
    }

    /// AVPlayer reads one of the audio renditions, not known at prepare: priming leaves audio alone.
    func testPrimeLeavesAudioToThePlayer() async throws {
        let video = Fixture.dashFile(segmentSizes: [300_000, 400_000], sampleEntry: "hev1")
        let audio = Fixture.dashFile(segmentSizes: [20_000, 20_000], sampleEntry: "mp4a")
        final class Files: RangeTransport, @unchecked Sendable {
            let video: MockTransport, audio: MockTransport
            init(_ v: MockTransport, _ a: MockTransport) { video = v; audio = a }
            var name: String { "files" }
            func fetch(_ r: TransportRequest, into rec: ByteRecorder) async throws -> TransportResponse {
                try await (r.url.path.contains("30280") ? audio : video).fetch(r, into: rec)
            }
            func invalidate() {}
        }
        let audioMock = MockTransport(file: audio.data)
        var s = DownloaderSettings()
        s.autoConcurrency = false
        s.mode = .custom
        s.customHosts = [host]
        let downloader = Downloader(transport: Files(MockTransport(file: video.data), audioMock), settings: s)
        let session = BTRPlaybackSession(downloader: downloader, proxy: LocalProxy(downloader: downloader, bufferAheadSeconds: 0))
        defer { session.proxy.stop() }
        var v = DashTrack(id: "v", kind: .video, source: MediaSource(primary: mediaURL(host)), codecs: "hev1.1.6.L153.90", bandwidth: 1)
        v.initRange = video.initRange; v.indexRange = video.indexRange
        let audioURL = URL(string: "https://\(host)/upgcxcode/00/00/1/1-1-30280.m4s?deadline=0&upsig=REDACTED")!
        var a = DashTrack(id: "a", kind: .audio, source: MediaSource(primary: audioURL), codecs: "mp4a.40.2", bandwidth: 1)
        a.initRange = audio.initRange; a.indexRange = audio.indexRange
        _ = try await session.prepare(tracks: [v, a], startPosition: 0)
        let first = ByteRange(start: video.indexRange.end + 1, length: 300_000)
        for _ in 0..<200 where await downloader.cached(id: "v", range: first) == nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let primed = await downloader.cached(id: "v", range: first)
        XCTAssertNotNil(primed, "the video start is primed")
        XCTAssertTrue(audioMock.allRequests().allSatisfy { $0.range.end <= audio.indexRange.end }, "audio: init and index only")
    }

    /// The start is the session's start: a cold engine primes with the startup boost, not with its 8 connections.
    func testPrimeSplitsForTheSessionsConnections() async throws {
        let mock = MockTransport()
        var s = DownloaderSettings()
        s.mode = .custom
        s.customHosts = [host]
        let d = Downloader(transport: mock, settings: s)
        await d.register(id: "v", source: MediaSource(primary: mediaURL(host)))
        let range = ByteRange(start: 0, length: 4 * 1024 * 1024)
        await d.prime(id: "v", range: range)
        for _ in 0..<200 where await d.cached(id: "v", range: range) == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(mock.allRequests().count, AutoConcurrency.ladder[AutoConcurrency.startupLevel], "one piece per startup connection")
    }

    func testPrimeTheFirstReadSkipsIsStopped() async throws {
        let (session, mock, file) = try await primed(.slow(bytesPerChunk: 16 * 1024, delayMs: 20))
        defer { session.proxy.stop() }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(mock.allRequests().contains { segment(file, 1).overlaps($0.range) })
        var req = URLRequest(url: session.proxy.url(for: "/media/v.m4s")!)
        req.setValue(segment(file, 3).rangeHeader, forHTTPHeaderField: "Range")
        _ = try await URLSession.shared.data(for: req)
        try await idle(session.downloader)
        let cached = await session.downloader.cached(id: "v", range: segment(file, 1))
        XCTAssertNil(cached, "playback started elsewhere: the prime stopped")
    }

    // MARK: Proxy

    func segments(_ count: Int) -> [HLSSegment] {
        (0..<count).map { HLSSegment(range: ByteRange(start: $0 * 1000, length: 1000), duration: 2) }
    }

    func testJumpNeedsMoreThanOneSegmentBackOrTwoAhead() async {
        let state = ProxyState()
        let segs = segments(20)
        var sessions: [Bool] = []
        for i in [0, 1, 3, 2, 4, 10, 9, 7] {
            sessions.append(await state.plan(path: "/v", segment: i, segments: segs, startupSegments: 2).newSession)
        }
        XCTAssertEqual(sessions, [true, false, false, false, false, true, false, true])
    }

    final class Source: ByteSource, @unchecked Sendable {
        let lock = NSLock()
        var windows: [ByteRange] = []
        var cancelled = false
        let delayMs: UInt64
        init(delayMs: UInt64 = 0) { self.delayMs = delayMs }
        func read(_ range: ByteRange, priority: RequestPriority, deadline: Double?,
                  onChunk: @escaping @Sendable (Data, Int?) async throws -> Void) async throws {
            var at = range.start
            while at <= range.end {
                let n = min(4096, range.end - at + 1)
                do { try await Task.sleep(nanoseconds: delayMs * 1_000_000) } catch { lock.withLock { cancelled = true }; throw error }
                try await onChunk(Fixture.pattern(at, n), 1 << 30)
                at += n
            }
        }
        func prefetch(_ range: ByteRange) async {}
        func retarget(_ keep: ByteRange) async { lock.withLock { windows.append(keep) } }
    }

    func testProxyMovesTheWindowWithEveryRequest() async throws {
        let proxy = LocalProxy(bufferAheadSeconds: 7)
        try await proxy.start()
        defer { proxy.stop() }
        let source = Source(), segs = segments(20)
        await proxy.addResource(path: "/media/v.m4s", ProxyResource(source: source, totalLength: 20_000, segments: segs, patchInitSegment: false))
        for i in [0, 1, 8] {
            var req = URLRequest(url: proxy.url(for: "/media/v.m4s")!)
            req.setValue(segs[i].range.rangeHeader, forHTTPHeaderField: "Range")
            _ = try await URLSession.shared.data(for: req)
        }
        // The segment before each request, then 7 s ahead of it: from segment 8 (16 s), 9…11 start before 23 s.
        XCTAssertEqual(source.lock.withLock { source.windows },
                       [ByteRange(start: 0, end: 3999), ByteRange(start: 0, end: 4999), ByteRange(start: 7000, end: 11_999)])
    }

    func testHangingUpCancelsTheRead() async throws {
        let proxy = LocalProxy(bufferAheadSeconds: 0)
        try await proxy.start()
        defer { proxy.stop() }
        let source = Source(delayMs: 20)
        await proxy.addResource(path: "/media/v.m4s", ProxyResource(source: source, totalLength: 1 << 30, patchInitSegment: false))
        var req = URLRequest(url: proxy.url(for: "/media/v.m4s")!)
        req.setValue("bytes=0-4000000", forHTTPHeaderField: "Range")
        let (bytes, _) = try await URLSession.shared.bytes(for: req)
        for try await _ in bytes { break }
        bytes.task.cancel()
        for _ in 0..<200 {
            if source.lock.withLock({ source.cancelled }) { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("the read went on after the client hung up")
    }
}
