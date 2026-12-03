import XCTest
@testable import BTRCore

final class NodeMemoryTests: XCTestCase {
    final class Store: NodeMemoryStore, @unchecked Sendable {
        let lock = NSLock()
        var data: Data?
        var saves = 0
        func load() -> Data? { lock.withLock { data } }
        func save(_ d: Data) { lock.withLock { data = d; saves += 1 } }
    }

    final class World: @unchecked Sendable {
        var network = "lan:home"
        var ms = 1.7e12
    }

    func memory(_ store: Store, _ world: World) -> NodeMemory {
        NodeMemory(store: store, networkSignature: { world.network }, wallClock: { world.ms })
    }

    func testRemembersEachNetworkApart() {
        let world = World()
        let m = memory(Store(), world)
        m.record(host: "a", bps: 1_000_000, firstByteMs: 200)
        XCTAssertEqual(m.prior(host: "a"), .init(bytesPerSecond: 1_000_000, firstByteMs: 200))
        m.record(host: "a", firstByteMs: 400)
        XCTAssertEqual(m.prior(host: "a")?.firstByteMs ?? 0, 260, accuracy: 0.01, "a fresh first byte is blended")
        world.network = "lan:elsewhere"; m.refreshNetwork()
        XCTAssertNil(m.prior(host: "a"))
        world.network = "lan:home"; m.refreshNetwork()
        XCTAssertEqual(m.prior(host: "a")?.bytesPerSecond, 1_000_000)
        world.network = ""; m.refreshNetwork()
        m.record(host: "b", bps: 5)
        XCTAssertNil(m.prior(host: "b"), "no network name: memory off")
    }

    func testEstimatesFadeOutAfterTwoDays() {
        let world = World()
        let m = memory(Store(), world)
        m.record(host: "a", bps: 1_000_000, firstByteMs: 200)
        XCTAssertEqual(m.typicalFirstByteMs(), 200)
        world.ms += 47 * 3_600_000
        XCTAssertNotNil(m.prior(host: "a"))
        world.ms += 2 * 3_600_000
        XCTAssertNil(m.prior(host: "a"))
        XCTAssertEqual(m.typicalFirstByteMs(), 0)
    }

    func testSavesAtMostEvery30SecondsAndLoads() {
        let world = World(), store = Store()
        let m = memory(store, world)
        m.record(host: "a", bps: 2_000_000)
        m.saveIfDue()
        m.record(host: "b", bps: 3_000_000)
        m.saveIfDue()
        XCTAssertEqual(store.saves, 1)
        m.saveIfDue(force: true)
        XCTAssertEqual(store.saves, 2)
        m.saveIfDue(force: true)
        XCTAssertEqual(store.saves, 2, "nothing new to write")
        let again = memory(store, world)
        XCTAssertEqual(again.prior(host: "b")?.bytesPerSecond, 3_000_000)
        XCTAssertNil(memory(store, { world.network = "lan:other"; return world }()).prior(host: "b"))
    }

    func testKeepsTheEightLatestNetworks() {
        let world = World(), store = Store()
        let m = memory(store, world)
        for n in 0..<9 {
            world.network = "lan:\(n)"; m.refreshNetwork()
            m.record(host: "a", bps: Double(n + 1))
        }
        m.saveIfDue(force: true)
        world.network = "lan:0"
        XCTAssertNil(memory(store, world).prior(host: "a"))
        world.network = "lan:1"
        XCTAssertEqual(memory(store, world).prior(host: "a")?.bytesPerSecond, 2)
    }

    func testFileStoreRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("btr-memory-\(UUID().uuidString)/node-memory.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = FileNodeMemoryStore(url: url)
        XCTAssertNil(store.load())
        store.save(Data("{}".utf8))
        XCTAssertEqual(store.load(), Data("{}".utf8))
        XCTAssertTrue(FileNodeMemoryStore.caches?.url.path.contains("/Caches/BTRCore/") ?? false)
    }

    func testNetworkSignatureIsTheLANPrefix() {
        let home = NetworkSignature.signature(interfaces: [("lo0", "127.0.0.1"), ("en0", "192.168.1.23")])
        XCTAssertTrue(home.hasPrefix("lan:"))
        XCTAssertEqual(home.count, 16)
        XCTAssertFalse(home.contains("192"), "only a hash is kept")
        XCTAssertEqual(home, NetworkSignature.signature(interfaces: [("en1", "192.168.1.99")]))
        XCTAssertNotEqual(home, NetworkSignature.signature(interfaces: [("en0", "192.168.2.5")]))
        XCTAssertEqual(NetworkSignature.signature(interfaces: [("utun0", "10.0.0.1")]), "")
    }

    // MARK: Resolver and Downloader

    let aliov = "upos-sz-mirroraliov.bilivideo.com", cosov = "upos-sz-mirrorcosov.bilivideo.com"
    let hk = "cn-hk-eq-01-01.bilivideo.com"

    func testRememberedSpeedsOrderTheNodesUntilMeasured() {
        let priors = [aliov: 2_000_000.0, cosov: 500_000.0]
        let r = CDNResolver(source: MediaSource(primary: mediaURL(cosov)), mode: .overseas, priors: { priors[$0] ?? 0 })
        XCTAssertEqual(Array(r.rangeCandidates().map(CDN.host).prefix(2)), [aliov, cosov], "remembered nodes, fastest first")
        XCTAssertEqual(r.startupCandidates().first.map(CDN.host), aliov, "the race for init and index starts there")
        XCTAssertEqual(r.speed(mediaURL(aliov)), 2_000_000)
        r.success(mediaURL(aliov), bps: 900_000)
        XCTAssertEqual(r.speed(mediaURL(aliov)), 900_000, "this video's measurement wins")
    }

    /// Without memory the first ranges are shared out evenly, the slowest node included; with it, by speed.
    func testFirstRangeIsSharedByRememberedSpeed() async throws {
        let world = World()
        let m = memory(Store(), world)
        m.record(host: aliov, bps: 2_000_000)
        m.record(host: cosov, bps: 1_000_000)
        m.record(host: hk, bps: 100_000)
        var s = DownloaderSettings()
        s.mode = .overseas
        func primaries(_ memory: NodeMemory?) async throws -> [String] {
            let d = Downloader(transport: MockTransport(), settings: s, memory: memory)
            await d.register(id: "v", source: MediaSource(primary: mediaURL(cosov)))
            let r = try await d.resolver("v")
            return await d.assignPrimaries(r.rangeCandidates(), resolverID: "v", resolver: r, count: 12).map(CDN.host)
        }
        let blind = try await primaries(nil)
        XCTAssertEqual(blind.filter { $0 == hk }.count, 3, "an equal share for every node")
        let remembered = try await primaries(m)
        XCTAssertFalse(remembered.contains(hk), "a node under 1/12 of the fastest gets no piece")
        XCTAssertGreaterThan(remembered.filter { $0 == aliov }.count, remembered.filter { $0 == cosov }.count)
    }

    /// A remembered node this video sees fail stops leading: its remembered speed no longer stands in.
    func testFailingRememberedNodeLosesItsLead() {
        let priors = [aliov: 2_000_000.0, cosov: 500_000.0]
        let r = CDNResolver(source: MediaSource(primary: mediaURL(cosov)), mode: .overseas, priors: { priors[$0] ?? 0 })
        r.failure(mediaURL(aliov), error: TransferFailure(.timeout, "CDN 首字节超时"))
        XCTAssertEqual(r.speed(mediaURL(aliov)), 0)
        XCTAssertEqual(r.startupCandidates().first.map(CDN.host), cosov)
    }

    func testSilentFailureHalvesTheRememberedSpeed() {
        let m = memory(Store(), World())
        m.record(host: "a", bps: 2_000_000)
        m.recordFailure(host: "a")
        XCTAssertEqual(m.prior(host: "a")?.bytesPerSecond, 1_000_000)
        m.recordFailure(host: "unknown")
        XCTAssertNil(m.prior(host: "unknown"))
    }

    /// Through the Downloader: a remembered node that fails with nothing sent is remembered slower; one that only
    /// refuses an address is not.
    func testDownloaderRemembersADeadNodeSlower() async throws {
        let world = World()
        let m = memory(Store(), world)
        let good = "upos-sz-mirrorali.bilivideo.com", dead = "upos-sz-mirrorhw.bilivideo.com"
        m.record(host: good, bps: 1_000_000)
        m.record(host: dead, bps: 4_000_000)
        let mock = MockTransport()
        mock.behaviors = [dead: .dead(503)]
        var s = DownloaderSettings()
        s.autoConcurrency = false
        s.mode = .custom
        s.customHosts = [good, dead]
        let d = Downloader(transport: mock, settings: s, memory: m)
        await d.register(id: "v", source: MediaSource(primary: mediaURL(good)))
        _ = try await d.fetch(id: "v", range: ByteRange(start: 0, length: 1024 * 1024), priority: .normal)
        XCTAssertGreaterThan(mock.count(dead), 0)
        XCTAssertLessThan(m.prior(host: dead)?.bytesPerSecond ?? 0, 4_000_000)
    }

    func testDownloaderRemembersNodesForTheNextLaunch() async throws {
        let world = World(), store = Store()
        var s = DownloaderSettings()
        s.autoConcurrency = false
        s.mode = .mainland
        let d = Downloader(transport: MockTransport(), settings: s, memory: memory(store, world))
        await d.register(id: "v", source: MediaSource(primary: mediaURL("upos-sz-mirrorali.bilivideo.com")))
        _ = try await d.fetch(id: "v", range: ByteRange(start: 0, length: 2 * 1024 * 1024), priority: .normal)
        await d.newVideo()
        XCTAssertNotNil(store.data, "saved when the next video starts")
        let next = memory(store, world)
        XCTAssertTrue(CDNHostConfig.builtIn.mainland.contains { next.prior(host: $0)?.bytesPerSecond ?? 0 > 0 })
        XCTAssertGreaterThan(next.typicalFirstByteMs(), 0)
    }
}
