import XCTest
@testable import BTRCore

final class TestClock: @unchecked Sendable {
    var ms: Double = 1e12
    var clock: MillisecondClock { { [unowned self] in self.ms } }
}

final class CDNResolverTests: XCTestCase {
    let dead = TransferFailure(.http(503), "Range 校验失败：HTTP 503")
    let refused = TransferFailure(.http(403))
    let aborted = TransferFailure(.cancelled)
    let akamaiHost = "upos-hz-mirrorakam.akamaized.net"
    func akamaiURL(_ os: String) -> URL { URL(string: "https://\(akamaiHost)/upgcxcode/00/00/1/1-1-30080.m4s?deadline=0&os=\(os)&upsig=REDACTED")! }

    func testBuiltInHostsAndJSON() throws {
        XCTAssertEqual(CDNHostConfig.builtIn.mainland.count, 9)
        XCTAssertEqual(CDNHostConfig.builtIn.overseas.count, 4)
        XCTAssertEqual(CDNHostConfig.bundled(), .builtIn, "the shipped JSON matches the built-in list")
        let custom = try CDNHostConfig.load(from: Data(#"{"overseas":["upos-sz-mirrorcosov.bilivideo.com","evil.example.com"],"extra":1}"#.utf8))
        XCTAssertEqual(custom.overseas, ["upos-sz-mirrorcosov.bilivideo.com"], "non-Bilibili hosts are dropped")
        XCTAssertEqual(custom.mainland, CDNHostConfig.builtIn.mainland, "missing key falls back to built-in")
        let urls = CDN.representationURLs(primary: mediaURL("upos-sz-mirrorali.bilivideo.com"), backups: [], mode: .overseas, hosts: custom)
        XCTAssertEqual(urls.map { CDN.host(of: $0) }, ["upos-sz-mirrorcosov.bilivideo.com"])
    }

    // BTR: "a node is banned after two failures that delivered 0 bytes, and only for the current video"
    func testBanAfterTwoEmptyFailures() {
        var banned: [String] = []
        let bans = BanList()
        bans.onBan = { host, _, _ in banned.append(host) }
        let hw = mediaURL("upos-sz-mirrorhw.bilivideo.com")
        XCTAssertFalse(bans.record(hw, receivedBytes: 0, error: aborted), "a cancelled hedge copy is not a failure")
        XCTAssertFalse(bans.record(hw, receivedBytes: 4096, error: dead), "sent data before stalling: not dead")
        XCTAssertFalse(bans.record(hw, receivedBytes: 0, error: dead))
        XCTAssertTrue(bans.allows(hw))
        let other = URL(string: hw.absoluteString.replacingOccurrences(of: "30080", with: "30280"))!
        XCTAssertTrue(bans.record(other, receivedBytes: 0, error: dead), "another signed URL on the same node counts")
        XCTAssertFalse(bans.allows(hw))
        XCTAssertEqual(banned, ["upos-sz-mirrorhw.bilivideo.com"])
        XCTAssertFalse(bans.record(hw, receivedBytes: 0, error: dead), "reported once")
        XCTAssertEqual(bans.bannedHosts, ["upos-sz-mirrorhw.bilivideo.com"])
        bans.reset()
        XCTAssertTrue(bans.allows(hw))
        XCTAssertFalse(bans.record(hw, receivedBytes: 0, error: dead), "strikes start again for the next video")
    }

    // BTR: "resolvers skip banned nodes but never end up with no address"
    func testResolverSkipsBannedButNeverEmpty() {
        let bans = BanList()
        let resolver = CDNResolver(source: MediaSource(primary: mediaURL("upos-sz-mirrorali.bilivideo.com")), mode: .mainland, bans: bans)
        let hw = mediaURL("upos-sz-mirrorhw.bilivideo.com")
        XCTAssertEqual(resolver.urls().count, 9)
        resolver.failure(hw, error: dead)
        XCTAssertEqual(resolver.urls().count, 9, "one strike does not ban")
        resolver.failure(hw, error: dead)
        for list in [resolver.urls(), resolver.ordered(), resolver.rangeCandidates(), resolver.rescueCandidates(), resolver.startupCandidates()] {
            XCTAssertFalse(list.map(CDN.host).contains("upos-sz-mirrorhw.bilivideo.com"))
            XCTAssertFalse(list.isEmpty)
        }
        XCTAssertFalse(resolver.allows(hw))
        XCTAssertEqual(resolver.status().first { $0.host == "upos-sz-mirrorhw.bilivideo.com" }?.state, .banned)
        let audio = CDNResolver(source: MediaSource(primary: mediaURL("upos-sz-mirrorbos.bilivideo.com")), mode: .mainland, bans: bans)
        XCTAssertFalse(audio.urls().map(CDN.host).contains("upos-sz-mirrorhw.bilivideo.com"), "shared ban list")
        for host in CDNHostConfig.builtIn.mainland {
            bans.record(mediaURL(host), receivedBytes: 0, error: dead); bans.record(mediaURL(host), receivedBytes: 0, error: dead)
        }
        XCTAssertEqual(resolver.urls().count, 9, "with every node banned the original list is used again")
        XCTAssertFalse(resolver.startupCandidates().isEmpty)
        let plain = CDNResolver(source: MediaSource(primary: mediaURL("upos-sz-mirrorali.bilivideo.com")), mode: .mainland)
        plain.failure(hw, error: dead); plain.failure(hw, error: dead)
        XCTAssertTrue(plain.allows(hw), "without a ban list nothing is banned")
    }

    /// BiliTV (after BiliFast `BanProbation`).
    func testBannedNodeGetsATrialNowAndThenAndASuccessLiftsTheBan() {
        let clock = TestClock()
        let bans = BanList(now: clock.clock)
        let hw = mediaURL("upos-sz-mirrorhw.bilivideo.com")
        bans.record(hw, receivedBytes: 0, error: dead)
        bans.record(hw, receivedBytes: 0, error: dead)
        XCTAssertFalse(bans.allows(hw))
        XCTAssertFalse(bans.probationDue(hw))
        clock.ms += BanList.probationFirstMs
        XCTAssertTrue(bans.probationDue(hw))
        let r = CDNResolver(source: MediaSource(primary: mediaURL("upos-sz-mirrorali.bilivideo.com")), mode: .mainland, bans: bans, now: clock.clock)
        XCTAssertEqual(r.probationCandidate().map(CDN.host), "upos-sz-mirrorhw.bilivideo.com")
        XCTAssertNil(r.probationCandidate(), "one trial per turn")
        clock.ms += 2 * BanList.probationFirstMs - 1
        XCTAssertFalse(bans.probationDue(hw))
        clock.ms += 1
        XCTAssertTrue(bans.probationDue(hw), "the next turn waits twice as long")
        bans.success(hw)
        XCTAssertTrue(bans.allows(hw), "a success heals the silent strikes")
        XCTAssertFalse(bans.probationDue(hw))
        bans.record(hw, receivedBytes: 0, error: dead)
        XCTAssertTrue(bans.allows(hw), "strikes start over")
    }

    /// A node banned for refusing an address that works elsewhere is not on probation: silence alone is.
    func testRefusingNodeIsNotOnProbation() {
        let clock = TestClock()
        let bans = BanList(now: clock.clock)
        bans.success(mediaURL("upos-sz-mirrorhw.bilivideo.com"))
        let refusing = mediaURL("upos-sz-mirrorali.bilivideo.com")
        bans.record(refusing, receivedBytes: 0, error: TransferFailure(.http(412)))
        bans.record(refusing, receivedBytes: 0, error: TransferFailure(.http(412)))
        XCTAssertFalse(bans.allowsNode(refusing))
        clock.ms += BanList.probationCapMs
        XCTAssertFalse(bans.probationDue(refusing))
    }

    func testRefusedAddressIsNotOnProbation() {
        let clock = TestClock()
        let bans = BanList(now: clock.clock)
        let good = mediaURL("upos-sz-mirrorali.bilivideo.com")
        bans.success(good)
        let badAddress = URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/00/00/1/1-1-30280.m4s?deadline=0&os=x&upsig=REDACTED")!
        bans.record(badAddress, receivedBytes: 0, error: refused)
        bans.record(badAddress, receivedBytes: 0, error: refused)
        clock.ms += BanList.probationCapMs
        XCTAssertFalse(bans.probationDue(badAddress))
    }

    func testRefusedAddressIsDroppedNotTheNode() {
        let bans = BanList()
        let good = mediaURL("upos-sz-mirrorali.bilivideo.com")
        bans.success(good)
        let badAddress = URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/00/00/1/1-1-30280.m4s?deadline=0&os=x&upsig=REDACTED")!
        bans.record(badAddress, receivedBytes: 0, error: refused)
        bans.record(badAddress, receivedBytes: 0, error: refused)
        XCTAssertFalse(bans.allows(badAddress))
        XCTAssertTrue(bans.allowsNode(badAddress), "the node serves other addresses")
        XCTAssertFalse(bans.allowsAddress(badAddress))
        XCTAssertTrue(bans.allows(good))
    }

    func testFailureBackoffAndRecovery() {
        let clock = TestClock()
        let resolver = CDNResolver(source: MediaSource(primary: mediaURL("upos-sz-mirrorali.bilivideo.com")), mode: .mainland, now: clock.clock)
        let hw = mediaURL("upos-sz-mirrorhw.bilivideo.com")
        resolver.failure(hw, error: dead)
        XCTAssertEqual(resolver.status().first { $0.host == "upos-sz-mirrorhw.bilivideo.com" }?.state, .blocked)
        XCTAssertFalse(resolver.rescueCandidates().contains(hw))
        clock.ms += 6_001 // 3 s × 2^1
        XCTAssertTrue(resolver.rescueCandidates().contains(hw))
        resolver.success(hw, bps: 2_000_000)
        XCTAssertEqual(resolver.speed(hw), 2_000_000)
        XCTAssertEqual(resolver.rescueCandidates().first, hw, "measured node sorts first")
        clock.ms += CDNResolver.measurementTTLms
        XCTAssertEqual(resolver.speed(hw), 0, "stale measurement")
    }

    // BTR: "akamaized.net addresses are host-swapped only when Bilibili hands out nothing else"
    func testAkamaiOnlyAndPortStripping() {
        let hostsOf: ([URL]) -> [String] = { urls in var seen: [String] = []; for u in urls where !seen.contains(CDN.host(of: u)) { seen.append(CDN.host(of: u)) }; return seen }
        let mainland = CDN.representationURLs(primary: akamaiURL("cosovbv"), backups: [akamaiURL("akam")], mode: .mainland)
        XCTAssertEqual(mainland.count, 18, "two addresses on each mainland node")
        XCTAssertEqual(hostsOf(mainland), CDNHostConfig.builtIn.mainland)
        XCTAssertEqual(mainland.prefix(2).map { URLComponents(url: $0, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "os" }!.value }, ["cosovbv", "akam"])
        let overseas = CDN.representationURLs(primary: akamaiURL("cosovbv"), backups: [akamaiURL("akam")], mode: .overseas)
        XCTAssertEqual(Array(overseas.prefix(2)), [akamaiURL("cosovbv"), akamaiURL("akam")], "originals first overseas")
        XCTAssertEqual(hostsOf(overseas), [akamaiHost] + CDNHostConfig.builtIn.overseas)
        let mixed = CDN.representationURLs(primary: akamaiURL("akam"), backups: [mediaURL("upos-sz-mirrorcosov.bilivideo.com")], mode: .mainland)
        XCTAssertEqual(mixed.count, 9)
        XCTAssertTrue(mixed.allSatisfy { $0.query?.contains("os=x&") == true })
        XCTAssertNil(CDN.swapOrdinaryHost(akamaiURL("akam"), to: "upos-sz-mirrorali.bilivideo.com"), "Akamai is never rewritten")
        let swapped = CDN.swapOrdinaryHost(URL(string: "https://xy1x2x3x4xy.mcdn.bilivideo.cn:4483/upgcxcode/a/b.m4s?e=1")!, to: "upos-sz-mirrorali.bilivideo.com")
        XCTAssertNil(swapped?.port, "port is stripped on host swap")
        XCTAssertEqual(swapped?.host, "upos-sz-mirrorali.bilivideo.com")
        XCTAssertNil(CDN.swapOrdinaryHost(mediaURL("upos-sz-mirrorali.bilivideo.com"), to: "evil.example.com"))
    }

    // BTR: "a relay address is never moved to the ordinary nodes (#47)"
    func testRelaysAreNeverRewritten() {
        let file = "/upgcxcode/00/00/1/1-1-30080.m4s"
        let relay = URL(string: "https://xy1x2x3x4xy.mcdn.bilivideo.cn:8082/v1/resource\(file)?e=1&os=mcdn&upsig=REDACTED-r")!
        let edge = URL(string: "https://ccf958o.edge.mountaintoys.cn:4483/v1/resource\(file)?e=1&os=mcdn&upsig=REDACTED-e")!
        XCTAssertTrue(CDN.isRelay(relay)); XCTAssertTrue(CDN.isRelay(edge))
        XCTAssertFalse(CDN.isRelay(mediaURL("upos-sz-estgoss.bilivideo.com"))); XCTAssertFalse(CDN.isRelay(akamaiURL("akam")))
        let mixed = CDN.representationURLs(primary: relay, backups: [edge, mediaURL("upos-sz-estgoss.bilivideo.com")], mode: .mainland)
        XCTAssertEqual(mixed.count, 9)
        XCTAssertTrue(mixed.allSatisfy { !CDN.isRelay($0) }, "no relay address on an ordinary node")
        for mode in [CDNMode.mainland, .overseas] {
            XCTAssertEqual(CDN.representationURLs(primary: relay, backups: [edge], mode: mode), [relay, edge])
        }
        XCTAssertEqual(CDN.representationURLs(primary: relay, backups: [edge], mode: .custom, customHosts: ["upos-sz-mirrorali.bilivideo.com"]), [relay, edge])
    }

    func testOverseasModeDropsMainlandOriginals() {
        let urls = CDN.representationURLs(primary: mediaURL("upos-sz-mirrorali.bilivideo.com"), backups: [mediaURL("upos-sz-mirrorcosov.bilivideo.com")], mode: .overseas)
        XCTAssertEqual(urls.map(CDN.host), ["upos-sz-mirrorcosov.bilivideo.com", "upos-sz-mirroraliov.bilivideo.com", "cn-hk-eq-01-01.bilivideo.com", "cn-hk-eq-01-03.bilivideo.com"])
    }

    /// BiliTV change: the overseas addresses Bilibili returned stay available (last) in mainland mode.
    func testMainlandKeepsReturnedOverseasURLsAsFallback() {
        let akam = akamaiURL("akam"), cosov = mediaURL("upos-sz-mirrorcosov.bilivideo.com")
        let r = CDNResolver(source: MediaSource(primary: akam, backups: [cosov]), mode: .mainland)
        let urls = r.urls()
        XCTAssertTrue(urls.contains(akam))
        XCTAssertTrue(urls.contains(cosov))
        XCTAssertTrue(CDNHostConfig.builtIn.mainland.contains(CDN.host(of: urls[0])), "mainland nodes still come first")
    }
}
