import XCTest
@testable import BTRCore

final class DownloaderTests: XCTestCase {
    func settings(_ mutate: (inout DownloaderSettings) -> Void = { _ in }) -> DownloaderSettings {
        var s = DownloaderSettings()
        s.autoConcurrency = false
        s.concurrency = 8
        s.mode = .mainland
        mutate(&s)
        return s
    }

    func testDownloadsRangeInParallelAndInOrder() async throws {
        let mock = MockTransport()
        let d = Downloader(transport: mock, settings: settings())
        await d.register(id: "v", source: MediaSource(primary: mediaURL("upos-sz-mirrorali.bilivideo.com")))
        final class Order: @unchecked Sendable { var offsets: [Int] = [] }
        let order = Order()
        let range = ByteRange(start: 1000, length: 1024 * 1024)
        let result = try await d.fetch(id: "v", range: range, priority: .startup) { offset, _, total in
            order.offsets.append(offset)
            XCTAssertEqual(total, mock.fileLength)
        }
        XCTAssertEqual(result.data, Fixture.pattern(range.start, range.length))
        XCTAssertEqual(result.total, mock.fileLength)
        XCTAssertGreaterThan(result.pieceCount, 1)
        XCTAssertEqual(order.offsets, order.offsets.sorted(), "pieces are delivered in order")
        XCTAssertGreaterThan(Set(mock.allRequests().map(\.host)).count, 1, "first range spreads over nodes")
        XCTAssertGreaterThan(mock.maxInFlight, 1)
        // Cached now.
        let again = try await d.fetch(id: "v", range: ByteRange(start: 2000, length: 1000), priority: .urgent)
        XCTAssertTrue(again.fromCache)
        XCTAssertEqual(again.data, Fixture.pattern(2000, 1000))
    }

    // BTR: "the downloader reports received bytes, bans a silent node and stops using it"
    func testBansSilentNodeKeepsPartialNode() async throws {
        let mock = MockTransport()
        mock.behaviors = ["upos-sz-mirrorhw.bilivideo.com": .dead(503), "upos-sz-mirrorbos.bilivideo.com": .partial(1024)]
        // Frozen clock moved 61 s per round, as BTR's test does, so the 3 s × 2^n back-off of the
        // dead node has expired and it gets its second chance to fail.
        let clock = TestClock()
        let d = Downloader(transport: mock, settings: settings { $0.cacheBytes = 0 }, clock: clock.clock)
        await d.register(id: "v", source: MediaSource(primary: mediaURL("upos-sz-mirrorali.bilivideo.com")))
        for round in 0..<6 {
            clock.ms += 61_000
            let r = ByteRange(start: round * 1024 * 1024, length: 1024 * 1024)
            let result = try await d.fetch(id: "v", range: r, priority: .normal)
            XCTAssertEqual(result.data, Fixture.pattern(r.start, r.length))
        }
        let bans = await d.bans
        XCTAssertFalse(bans.allows(mediaURL("upos-sz-mirrorhw.bilivideo.com")))
        XCTAssertTrue(bans.allows(mediaURL("upos-sz-mirrorbos.bilivideo.com")), "a node that sent data is not banned")
        let status = await d.nodeStatus(id: "v")
        XCTAssertEqual(status.first { $0.host == "upos-sz-mirrorhw.bilivideo.com" }?.state, .banned)
        XCTAssertTrue(status.contains { $0.state == .healthy })
    }

    /// BiliTV: a banned node comes back through a prefetch piece's trial copy.
    func testBannedNodeComesBackThroughAPrefetchTrial() async throws {
        let mock = MockTransport()
        let good = "upos-sz-mirrorali.bilivideo.com", flaky = "upos-sz-mirrorhw.bilivideo.com"
        mock.behaviors = [good: .slow(bytesPerChunk: 16 * 1024, delayMs: 20), flaky: .dead(503)]
        let clock = TestClock()
        let d = Downloader(transport: mock, settings: settings { $0.mode = .custom; $0.customHosts = [good, flaky]; $0.cacheBytes = 0 },
                           clock: clock.clock)
        await d.register(id: "v", source: MediaSource(primary: mediaURL(good)))
        // The first range is shared evenly: several pieces fail on the flaky node with nothing sent.
        _ = try await d.fetch(id: "v", range: ByteRange(start: 0, length: 1024 * 1024), priority: .normal)
        let bans = await d.bans
        XCTAssertFalse(bans.allows(mediaURL(flaky)), "two silent failures")
        mock.lock.withLock { mock.behaviors[flaky] = .ok }
        let asked = mock.count(flaky)
        clock.ms += BanList.probationFirstMs
        _ = try await d.fetch(id: "v", range: ByteRange(start: 4 * 1024 * 1024, length: 64 * 1024), priority: .normal)
        XCTAssertEqual(mock.count(flaky), asked + 1, "one trial copy")
        XCTAssertTrue(bans.allows(mediaURL(flaky)), "it delivered: back in")
    }

    func testResumesFromPartialWhenAtLeast32KiB() async throws {
        let mock = MockTransport()
        // Only one node, which breaks after 40 KiB the first time.
        let host = "upos-sz-mirrorali.bilivideo.com"
        mock.behaviors = [host: .partial(40 * 1024)]
        let d = Downloader(transport: mock, settings: settings { $0.mode = .custom; $0.customHosts = [host]; $0.concurrency = 1 })
        await d.register(id: "v", source: MediaSource(primary: mediaURL(host)))
        let fetch = Task { try await d.fetch(id: "v", range: ByteRange(start: 0, length: 100 * 1024), priority: .normal) }
        // Heal the node once the first attempt has failed.
        while mock.allRequests().isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        mock.lock.withLock { mock.behaviors[host] = .ok }
        let result = try await fetch.value
        XCTAssertEqual(result.data, Fixture.pattern(0, 100 * 1024))
        let ranges = mock.allRequests().map(\.range)
        XCTAssertEqual(ranges.first, ByteRange(start: 0, length: 100 * 1024))
        XCTAssertEqual(ranges.last, ByteRange(start: 40 * 1024, end: 100 * 1024 - 1), "second attempt asks only for the missing tail")
    }

    func testDoesNotResumeBelow32KiB() async throws {
        let mock = MockTransport()
        let host = "upos-sz-mirrorali.bilivideo.com"
        mock.behaviors = [host: .partial(8 * 1024)]
        let d = Downloader(transport: mock, settings: settings { $0.mode = .custom; $0.customHosts = [host]; $0.concurrency = 1 })
        await d.register(id: "v", source: MediaSource(primary: mediaURL(host)))
        let fetch = Task { try await d.fetch(id: "v", range: ByteRange(start: 0, length: 64 * 1024), priority: .normal) }
        while mock.allRequests().isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        mock.lock.withLock { mock.behaviors[host] = .ok }
        _ = try await fetch.value
        XCTAssertEqual(mock.allRequests().last?.range, ByteRange(start: 0, length: 64 * 1024))
    }

    func testGivesUpAfterThreeRounds() async throws {
        let mock = MockTransport()
        let host = "upos-sz-mirrorali.bilivideo.com"
        mock.behaviors = [host: .dead(404)]
        let d = Downloader(transport: mock, settings: settings { $0.mode = .custom; $0.customHosts = [host]; $0.concurrency = 1 })
        await d.register(id: "v", source: MediaSource(primary: mediaURL(host)))
        do {
            _ = try await d.fetch(id: "v", range: ByteRange(start: 0, length: 1000), priority: .normal)
            XCTFail("should fail")
        } catch let e as TransferFailure {
            XCTAssertEqual(e.status, 404)
        }
        XCTAssertEqual(mock.count(host), 3, "one try per round, three rounds")
    }

    func testHedgesStalledPiece() async throws {
        let mock = MockTransport()
        let slowHost = "upos-sz-mirrorali.bilivideo.com"
        let fastHost = "upos-sz-mirrorhw.bilivideo.com"
        // The first node stalls after 40 KiB; the hedge copy resumes from there on the other node.
        mock.behaviors = [slowHost: .stallAfter(40 * 1024)]
        let d = Downloader(transport: mock, settings: settings {
            $0.mode = .custom; $0.customHosts = [slowHost, fastHost]; $0.concurrency = 2; $0.hedgeDelayMs = 300
        })
        await d.register(id: "v", source: MediaSource(primary: mediaURL(slowHost)))
        let started = systemMilliseconds()
        // 64 KiB = one piece (64 KiB minimum chunk); the second slot is free for the hedge.
        let result = try await d.fetch(id: "v", range: ByteRange(start: 0, length: 64 * 1024), priority: .normal)
        XCTAssertEqual(result.data, Fixture.pattern(0, 64 * 1024))
        XCTAssertLessThan(systemMilliseconds() - started, 3_000, "did not wait for the 4 s stall timeout")
        let hedged = mock.allRequests().first { $0.host == fastHost }
        XCTAssertEqual(hedged?.range, ByteRange(start: 40 * 1024, end: 64 * 1024 - 1), "hedge resumed from the live progress")
        let stats = await d.stats()
        XCTAssertEqual(stats.hedges, 1)
    }

    func testNoHedgeWhileHealthy() async throws {
        let mock = MockTransport()
        mock.behaviors = ["upos-sz-mirrorali.bilivideo.com": .slow(bytesPerChunk: 16 * 1024, delayMs: 60)]
        let d = Downloader(transport: mock, settings: settings {
            $0.mode = .custom; $0.customHosts = ["upos-sz-mirrorali.bilivideo.com", "upos-sz-mirrorhw.bilivideo.com"]
            $0.concurrency = 2; $0.hedgeDelayMs = 250
        })
        await d.register(id: "v", source: MediaSource(primary: mediaURL("upos-sz-mirrorali.bilivideo.com")))
        // Slow but steady (no deadline): never "close to stalling".
        _ = try await d.fetch(id: "v", range: ByteRange(start: 0, length: 64 * 1024), priority: .normal)
        let stats = await d.stats()
        XCTAssertEqual(stats.hedges, 0)
    }

    func testPriorityQueueServesUrgentFirstAndAges() async throws {
        let d = Downloader(transport: MockTransport(), settings: settings { $0.concurrency = 1 })
        let held = try await d.acquire(.normal, priority: 0, deadline: nil, group: nil)
        final class Log: @unchecked Sendable { let lock = NSLock(); var order: [String] = []; func add(_ s: String) { lock.withLock { order.append(s) } } }
        let log = Log()
        var tasks: [Task<Void, Error>] = []
        for (name, cls, prio) in [("normal", RequestPriority.normal, 200.0), ("startup", .startup, 0), ("urgent", .urgent, 0), ("normal2", .normal, 0)] {
            tasks.append(Task {
                let w = try await d.acquire(cls, priority: prio, deadline: nil, group: name == "normal2" ? "g" : nil)
                log.add(name)
                await d.release(w)
            })
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        await d.promote(group: "g", to: .urgent)
        await d.release(held)
        for t in tasks { try await t.value }
        XCTAssertEqual(log.order, ["urgent", "normal2", "startup", "normal"], "class first, promotion lifts a queued prefetch")
    }

    /// BiliTV: the next segment's pieces all go before the one after it.
    func testPrefetchRunsInPlaybackOrder() async throws {
        let mock = MockTransport()
        let host = "upos-sz-mirrorali.bilivideo.com"
        mock.behaviors = [host: .slow(bytesPerChunk: 16 * 1024, delayMs: 10)]
        let d = Downloader(transport: mock, settings: settings { $0.mode = .custom; $0.customHosts = [host]; $0.concurrency = 4 })
        await d.register(id: "v", source: MediaSource(primary: mediaURL(host)))
        // Player reads hold two of the four connections.
        let held = [try await d.acquire(.urgent, priority: 0, deadline: nil, group: nil),
                    try await d.acquire(.urgent, priority: 0, deadline: nil, group: nil)]
        let near = ByteRange(start: 0, length: 512 * 1024), far = ByteRange(start: 1024 * 1024, length: 512 * 1024)
        await d.prefetch(id: "v", range: near)
        await d.prefetch(id: "v", range: far)
        try await Task.sleep(nanoseconds: 30_000_000)
        for w in held { await d.release(w) }
        for _ in 0..<300 {
            if await d.cached(id: "v", range: far) != nil { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let order = mock.allRequests().map(\.range)
        let lastNear = try XCTUnwrap(order.lastIndex { near.contains($0) }), firstFar = try XCTUnwrap(order.firstIndex { far.contains($0) })
        XCTAssertLessThan(lastNear, firstFar, "every piece of the nearer segment went first")
    }

    func testQueuedRequestCancellation() async throws {
        let d = Downloader(transport: MockTransport(), settings: settings { $0.concurrency = 1 })
        let held = try await d.acquire(.normal, priority: 0, deadline: nil, group: nil)
        let waiting = Task { try await d.acquire(.normal, priority: 0, deadline: nil, group: nil) }
        try await Task.sleep(nanoseconds: 20_000_000)
        waiting.cancel()
        do { _ = try await waiting.value; XCTFail("should be cancelled") } catch {}
        await d.release(held)
        let w = try await d.acquire(.urgent, priority: 0, deadline: nil, group: nil)
        XCTAssertEqual(w, 0, "the slot is free again; worker ids are reused")
    }

    func testConcurrentIdenticalRequestsShareOneDownload() async throws {
        let mock = MockTransport()
        let host = "upos-sz-mirrorali.bilivideo.com"
        mock.behaviors = [host: .slow(bytesPerChunk: 32 * 1024, delayMs: 20)]
        let d = Downloader(transport: mock, settings: settings { $0.mode = .custom; $0.customHosts = [host]; $0.concurrency = 1 })
        await d.register(id: "v", source: MediaSource(primary: mediaURL(host)))
        let r = ByteRange(start: 0, length: 128 * 1024)
        await d.prefetch(id: "v", range: r)
        try await Task.sleep(nanoseconds: 10_000_000)
        let result = try await d.fetch(id: "v", range: r, priority: .urgent)
        XCTAssertEqual(result.data, Fixture.pattern(0, r.length))
        XCTAssertEqual(mock.count(host), 1)
    }

    /// BTR off: one request per range to Bilibili's own URL, streamed, no prefetch.
    func testPassthroughIsOneRequestToTheOriginalURL() async throws {
        let mock = MockTransport()
        let host = "upos-sz-mirrorcos.bilivideo.com"
        mock.behaviors = [host: .slow(bytesPerChunk: 64 * 1024, delayMs: 5)]
        let d = Downloader(transport: mock, settings: settings { $0.concurrency = 16; $0.passthrough = true })
        await d.register(id: "v", source: MediaSource(primary: mediaURL(host)))
        let r = ByteRange(start: 0, length: 2 * 1024 * 1024)
        await d.prefetch(id: "v", range: ByteRange(start: r.end + 1, length: 1024 * 1024))
        final class Got: @unchecked Sendable { var d = Data(); var calls = 0 }
        let got = Got()
        let result = try await d.fetch(id: "v", range: r, priority: .urgent) { off, data, _ in
            XCTAssertEqual(off, got.d.count); got.d.append(data); got.calls += 1
        }
        XCTAssertEqual(result.data, Fixture.pattern(0, r.length))
        XCTAssertEqual(got.d, result.data)
        XCTAssertGreaterThan(got.calls, 1, "streamed as it arrives")
        XCTAssertEqual(mock.allRequests().map(\.host), [host], "one request, original host, no prefetch")
    }

    func testWorkersMapToDistinctSlots() async throws {
        let mock = MockTransport()
        mock.behaviors = Dictionary(uniqueKeysWithValues: CDNHostConfig.builtIn.mainland.map { ($0, MockTransport.Behavior.slow(bytesPerChunk: 64 * 1024, delayMs: 10)) })
        let d = Downloader(transport: mock, settings: settings { $0.concurrency = 8 })
        await d.register(id: "v", source: MediaSource(primary: mediaURL("upos-sz-mirrorali.bilivideo.com")))
        _ = try await d.fetch(id: "v", range: ByteRange(start: 0, length: 2 * 1024 * 1024), priority: .normal)
        let workers = Set(mock.allRequests().map(\.worker))
        XCTAssertTrue(workers.allSatisfy { $0 < 8 })
        XCTAssertGreaterThan(workers.count, 1)
        let stats = await d.stats()
        XCTAssertGreaterThan(stats.activeConnections, 1, "distinct (mock) local ports observed")
    }

    func testCountsOpenedAndDistinctConnections() async throws {
        let mock = MockTransport()
        let host = "upos-sz-mirrorali.bilivideo.com"
        let d = Downloader(transport: mock, settings: settings { $0.mode = .custom; $0.customHosts = [host]; $0.concurrency = 4 })
        await d.register(id: "v", source: MediaSource(primary: mediaURL(host)))
        _ = try await d.fetch(id: "v", range: ByteRange(start: 0, length: 1024 * 1024), priority: .normal)
        let stats = await d.stats()
        // The mock never reuses a connection; it names one per worker slot.
        XCTAssertEqual(stats.connectionsOpened, mock.allRequests().count)
        XCTAssertEqual(stats.distinctConnections, Set(mock.allRequests().map(\.worker)).count)
    }

    func testFetchMetaRacesStartupCandidates() async throws {
        let mock = MockTransport()
        mock.behaviors = ["upos-sz-mirrorcosov.bilivideo.com": .dead(403)]
        let d = Downloader(transport: mock, settings: settings { $0.mode = .overseas })
        await d.register(id: "v", source: MediaSource(primary: mediaURL("upos-sz-mirrorcosov.bilivideo.com")))
        let r = try await d.fetchMeta(id: "v", range: ByteRange(start: 0, end: 4095))
        XCTAssertEqual(r.data, Fixture.pattern(0, 4096))
        XCTAssertNotEqual(r.hosts, ["upos-sz-mirrorcosov.bilivideo.com"])
    }

    // AutoConcurrency (BTR createAutoConcurrency)
    func testAutoConcurrencyLadder() {
        let clock = TestClock()
        let auto = AutoConcurrency(now: clock.clock)
        XCTAssertEqual(auto.threads, 8)
        XCTAssertTrue(auto.stall())
        XCTAssertEqual(auto.threads, 12)
        XCTAssertFalse(auto.stall(), "cooldown")
        clock.ms += 2_500
        XCTAssertTrue(auto.stall())
        XCTAssertEqual(auto.threads, 16)
        clock.ms += 2_500
        XCTAssertTrue(auto.pushback(status: 429))
        XCTAssertEqual(auto.threads, 12)
        clock.ms += 2_500
        XCTAssertFalse(auto.stall(), "a refused level caps the climb")
        clock.ms += AutoConcurrency.pushbackRestMs
        XCTAssertTrue(auto.stall())
        XCTAssertEqual(auto.threads, 16)
        for _ in 0..<10 { clock.ms += 2_500; auto.stall() }
        XCTAssertEqual(auto.threads, 64, "ladder tops out at 64")
    }

    func testAutoConcurrencyTrialRollsBackWithoutGain() {
        let clock = TestClock()
        let auto = AutoConcurrency(now: clock.clock)
        // Saturated connections delivering 1 MB/s.
        auto.demand(active: 8, limit: 8, queued: 5)
        for _ in 0..<20 { clock.ms += 250; auto.delivered(256 * 1024) }
        XCTAssertTrue(auto.slow())
        XCTAssertEqual(auto.threads, 12)
        // Same throughput for the 10 s trial: back to 8, and 12 rests.
        for _ in 0..<41 { clock.ms += 250; auto.delivered(200 * 1024) }
        XCTAssertEqual(auto.threads, 8)
        clock.ms += 2_500
        XCTAssertFalse(auto.slow(), "weak signal does not skip a resting level")
        // BiliTV change: a level measured as not faster is off-limits to a stall too (on a
        // bandwidth-bound link a stall means "too little bandwidth", not "too few threads").
        XCTAssertFalse(auto.stall(), "nor does a stall (BiliTV)")
        XCTAssertEqual(auto.threads, 8)
        clock.ms += AutoConcurrency.restMs
        XCTAssertTrue(auto.stall(), "after the rest a stall steps up again")
        XCTAssertEqual(auto.threads, 12)
    }

    /// BiliTV: weak signals cannot stack step-ups while a trial is running.
    func testAutoConcurrencyOneTrialAtATime() {
        let clock = TestClock()
        let auto = AutoConcurrency(now: clock.clock)
        auto.demand(active: 8, limit: 8, queued: 5)
        for _ in 0..<20 { clock.ms += 250; auto.delivered(256 * 1024) }
        XCTAssertTrue(auto.slow())
        clock.ms += 3_000
        XCTAssertFalse(auto.slow(), "trial at 12 still running")
        XCTAssertEqual(auto.threads, 12)
    }

    func testRampedSplitCoversRangeHeadFirst() {
        let r = ByteRange(start: 1000, end: 1000 + 9_000_000 - 1)
        let p = RangeCore.splitRangeRamped(r, concurrency: 14, minChunkBytes: 64 * 1024)
        XCTAssertEqual(p.count, 14)
        XCTAssertEqual(p.first?.range.start, r.start)
        XCTAssertEqual(p.last?.range.end, r.end)
        for i in 1..<p.count { XCTAssertEqual(p[i].range.start, p[i - 1].range.end + 1) }
        XCTAssertLessThan(p[0].length * 4, p[13].length, "head piece much smaller than tail")
    }

    func testAutoConcurrencyNewSessionStartsAt16AndStepsDown() {
        let clock = TestClock()
        let auto = AutoConcurrency(now: clock.clock)
        auto.newSession()
        XCTAssertEqual(auto.threads, 16)
        clock.ms += 2_500
        auto.buffer(ahead: 20, playing: true)
        XCTAssertEqual(auto.threads, 12)
        clock.ms += 2_500
        auto.buffer(ahead: 20, playing: true)
        XCTAssertEqual(auto.threads, 8)
    }
}
