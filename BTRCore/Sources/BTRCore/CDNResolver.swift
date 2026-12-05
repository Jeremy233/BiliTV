import Foundation

// Ported from Bilibili-thread-ripper (MIT, © 2026 Bilibili-thread-ripper contributors),
// https://github.com/MrTangLuyao/Bilibili-thread-ripper — see THIRD-PARTY-NOTICES.md.
// BanList probation and the healing of silent strikes are derived from BiliFast (GPL-3.0,
// https://github.com/KaiC5504/BiliFast, ban_list.dart) — see THIRD_PARTY_NOTICES.md.

// Port of BTR src/cdn-resolver.js: built-in upos host lists, host swapping, the per-video
// ban list and the per-representation resolver (health, speed routes, candidate ordering).

public enum CDNMode: String, Codable, Sendable { case mainland, overseas, custom }

/// Host lists. `builtIn` holds BTR's 9 mainland + 4 overseas hosts; `load(from:)` reads the
/// same shape from JSON (`{"mainland":[...],"overseas":[...]}`) so lists can be updated
/// without shipping code.
public struct CDNHostConfig: Codable, Hashable, Sendable {
    public var mainland: [String]
    public var overseas: [String]

    public init(mainland: [String], overseas: [String]) {
        self.mainland = mainland.map(RangeCore.normalizeCdnHost).filter { !$0.isEmpty }
        self.overseas = overseas.map(RangeCore.normalizeCdnHost).filter { !$0.isEmpty }
    }

    public static let builtIn = CDNHostConfig(
        mainland: [
            "upos-sz-mirrorali.bilivideo.com", "upos-sz-mirrorhw.bilivideo.com", "upos-sz-mirrorbos.bilivideo.com",
            "upos-sz-mirror08c.bilivideo.com", "upos-sz-mirrorbd.bilivideo.com", "upos-sz-mirror14b.bilivideo.com",
            "upos-sz-estgoss.bilivideo.com", "upos-sz-mirrorcos.bilivideo.com", "upos-sz-mirrorcoso1.bilivideo.com",
        ],
        overseas: [
            "upos-sz-mirrorcosov.bilivideo.com", "upos-sz-mirroraliov.bilivideo.com",
            "cn-hk-eq-01-01.bilivideo.com", "cn-hk-eq-01-03.bilivideo.com",
        ])

    /// Decode from JSON; unknown keys are ignored and non-Bilibili hosts are dropped.
    public static func load(from data: Data) throws -> CDNHostConfig {
        struct Raw: Decodable { var mainland: [String]?; var overseas: [String]? }
        let raw = try JSONDecoder().decode(Raw.self, from: data)
        return CDNHostConfig(mainland: raw.mainland ?? builtIn.mainland, overseas: raw.overseas ?? builtIn.overseas)
    }

    /// The JSON shipped in the package (identical to `builtIn`).
    public static func bundled() -> CDNHostConfig {
        guard let url = Bundle.module.url(forResource: "cdn-hosts", withExtension: "json"),
              let data = try? Data(contentsOf: url), let c = try? load(from: data) else { return builtIn }
        return c
    }
}

/// What happened to a request, as far as the ban list / resolver care.
public struct TransferFailure: Error, Sendable, CustomStringConvertible {
    public enum Kind: Sendable, Equatable { case cancelled, timeout, http(Int), network, invalid }
    public let kind: Kind
    public let message: String
    public init(_ kind: Kind, _ message: String = "") { self.kind = kind; self.message = message }
    public var status: Int? { if case let .http(s) = kind { return s }; return nil }
    public var isCancelled: Bool { kind == .cancelled }
    public var description: String { message.isEmpty ? "\(kind)" : "\(kind): \(message)" }
}

public enum CDN {
    public static func host(of url: URL) -> String { url.host?.lowercased() ?? "" }
    /// The signed address without its node: path + query.
    public static func address(of url: URL) -> String {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return "" }
        return c.percentEncodedPath + (c.percentEncodedQuery.map { "?" + $0 } ?? "")
    }

    public static func isAkamai(_ url: URL) -> Bool { host(of: url).hasSuffix(".akamaized.net") }

    /// mcdn / P2P / edge-cache relays wrap the file in their own path and signature; their
    /// addresses only work on relays.
    public static func isRelay(_ url: URL) -> Bool {
        let h = host(of: url)
        if h.range(of: #"(?:^|\.)mcdn\."#, options: .regularExpression) != nil { return true }
        if url.path.range(of: #"^/v1/resource/"#, options: [.regularExpression, .caseInsensitive]) != nil { return true }
        let os = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "os" }?.value
        return os?.lowercased() == "mcdn"
    }

    static func safeMediaURL(_ url: URL?) -> URL? {
        guard let url, RangeCore.isBilibiliMediaURL(url) else { return nil }
        return url
    }

    /// Move a signed address to another node. Never rewrites Akamai (unless `allowAkamai`),
    /// always clears the port (a peer CDN's :4483 must not follow the address).
    public static func swapOrdinaryHost(_ url: URL, to targetHost: String, allowAkamai: Bool = false) -> URL? {
        if !allowAkamai && isAkamai(url) { return nil }
        let host = targetHost.lowercased()
        guard RangeCore.normalizeCdnHost(host) == host,
              var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        c.host = host
        c.port = nil
        return c.url
    }

    static func unique(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.filter { seen.insert($0.absoluteString).inserted }
    }

    /// Every address for a representation in the given mode (BTR `representationUrls`):
    /// allowed originals, then the donor address moved to each node of the mode, then relays
    /// (only when nothing but relays was handed out).
    public static func representationURLs(primary: URL?, backups: [URL], mode: CDNMode, customHosts: [String] = [],
                                          hosts config: CDNHostConfig = .builtIn) -> [URL] {
        let originals = unique(([primary] + backups.map { Optional($0) }).compactMap(safeMediaURL))
        let custom = mode == .custom ? customHosts.map(RangeCore.normalizeCdnHost).filter { !$0.isEmpty } : []
        let hosts = !custom.isEmpty ? custom : mode == .overseas ? config.overseas : config.mainland
        let ordinary = originals.filter { !isRelay($0) }
        let donor = ordinary.first { !isAkamai($0) }
        let synthetic: [URL]
        if let donor {
            synthetic = hosts.compactMap { swapOrdinaryHost(donor, to: $0) }
        } else {
            // Akamai-only accounts: the nodes accept those signatures too; node-major order.
            synthetic = hosts.flatMap { h in ordinary.compactMap { swapOrdinaryHost($0, to: h, allowAkamai: true) } }
        }
        let allowedOriginals: [URL]
        if !custom.isEmpty { allowedOriginals = originals.filter { custom.contains(host(of: $0)) } }
        else if mode == .overseas { allowedOriginals = originals.filter { !config.mainland.contains(host(of: $0)) } }
        else { allowedOriginals = originals.filter { config.mainland.contains(host(of: $0)) } }
        let relays = ordinary.isEmpty ? originals : []
        return unique(allowedOriginals + synthetic.compactMap(safeMediaURL) + relays)
    }
}

/// Monotonic milliseconds. Injected so tests can move time.
public typealias MillisecondClock = @Sendable () -> Double
public let systemMilliseconds: MillisecondClock = { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000 }

/// Per-video ban list (BTR `createBanList`). Two empty failures ban; 4xx blame is assigned to
/// node, address or the pair depending on what has delivered. Not thread-safe: owned by the
/// `Downloader` actor (or one test).
///
/// BiliTV (after BiliFast's `BanProbation`): a node banned for silent failures gets a trial copy
/// now and then (`probationDue`), 15 s after the ban and then twice as long each time, up to
/// 2 minutes, and a success heals its silent strikes. BTR kept it out for the rest of the video.
public final class BanList {
    public let limit: Int
    public var onBan: ((_ host: String, _ strikes: Int, _ kind: String) -> Void)?
    public static let probationFirstMs = 15_000.0
    public static let probationCapMs = 120_000.0
    let now: MillisecondClock
    private var emptyReplies: [String: Int] = [:]
    private var emptyOrder: [String] = []
    private var goodNodes = Set<String>(), goodAddresses = Set<String>(), reported = Set<String>()
    private var banned = Set<String>()
    /// Banned node → when its next trial copy may go, and the wait after that one.
    private var turns: [String: (at: Double, wait: Double)] = [:]

    public init(limit: Int = 2, now: @escaping MillisecondClock = systemMilliseconds) {
        self.limit = max(1, limit); self.now = now
    }

    private func judge(_ url: URL) -> Bool {
        var strikes: [String: Int] = [:]
        var order: [String] = []
        var refusals = Set<String>()
        for key in emptyOrder {
            let count = emptyReplies[key] ?? 0
            let parts = key.components(separatedBy: "\n")
            let (node, address, refused) = (parts[0], parts[1], parts[2])
            let blamed: String
            if refused.isEmpty { blamed = "node:\(node)" }
            else if goodNodes.contains(node) { blamed = goodAddresses.contains(address) ? "pair:\(node) \(address)" : "address:\(address)" }
            else if goodAddresses.contains(address) { blamed = "node:\(node)" }
            else { blamed = "" }
            if !blamed.isEmpty {
                if strikes[blamed] == nil { order.append(blamed) }
                strikes[blamed, default: 0] += count
                if !refused.isEmpty { refusals.insert(blamed) }
            }
        }
        banned = Set(order.filter { strikes[$0]! >= limit })
        // Probation is for silence alone: a node that refused gets no trial (BiliTV).
        turns = turns.filter { banned.contains("node:\($0.key)") && !refusals.contains("node:\($0.key)") }
        reported = reported.filter { banned.contains($0) }
        var added = false
        for key in order where banned.contains(key) && !reported.contains(key) {
            reported.insert(key)
            added = true
            let isNode = key.hasPrefix("node:")
            if isNode && !refusals.contains(key) { turns[String(key.dropFirst(5))] = (now() + Self.probationFirstMs, Self.probationFirstMs) }
            onBan?(isNode ? String(key.dropFirst(5)) : CDN.host(of: url), strikes[key]!, isNode ? "node" : "address")
        }
        return added
    }

    /// Record a failed transfer. Returns true when it caused a new ban.
    @discardableResult
    public func record(_ url: URL, receivedBytes: Int, error: TransferFailure) -> Bool {
        if error.isCancelled || receivedBytes > 0 { return false }
        let node = CDN.host(of: url)
        guard !node.isEmpty else { return false }
        let status = error.status ?? 0
        // BiliTV: a timeout / network error from a node that has already delivered is not a
        // ban reason. On a bandwidth-bound link (Apple TV ~3 MB/s) queued requests miss the
        // first-byte timeout on every node, and BTR's two strikes banned all of them. The
        // resolver's exponential back-off still steers around a node that keeps failing.
        if !(status >= 400 && status < 500) && goodNodes.contains(node) { return false }
        let key = "\(node)\n\(CDN.address(of: url))\n\(status >= 400 && status < 500 ? "refused" : "")"
        if emptyReplies[key] == nil { emptyOrder.append(key) }
        emptyReplies[key, default: 0] += 1
        return judge(url)
    }

    public func success(_ url: URL) {
        let node = CDN.host(of: url), address = CDN.address(of: url)
        guard !node.isEmpty else { return }
        // BiliTV: a node that delivers again is alive; its silent strikes (network blips, a dead spell) heal.
        let silent = emptyOrder.filter { $0.hasPrefix(node + "\n") && $0.hasSuffix("\n") }
        guard !silent.isEmpty || !(goodNodes.contains(node) && goodAddresses.contains(address)) else { return }
        for key in silent { emptyReplies[key] = nil }
        emptyOrder.removeAll { silent.contains($0) }
        goodNodes.insert(node); goodAddresses.insert(address)
        _ = judge(url)
    }

    /// BiliTV: `url`'s node is banned for silent failures alone (not its address or the pair) and its next trial
    /// copy may go now.
    public func probationDue(_ url: URL) -> Bool {
        let n = CDN.host(of: url), a = CDN.address(of: url)
        guard banned.contains("node:\(n)"), !banned.contains("address:\(a)"), !banned.contains("pair:\(n) \(a)"),
              let turn = turns[n] else { return false }
        return now() >= turn.at
    }

    /// A trial copy on `url`'s node is under way: the next one waits twice as long (up to the cap).
    public func takeProbation(_ url: URL) {
        let n = CDN.host(of: url)
        guard let turn = turns[n] else { return }
        let wait = min(Self.probationCapMs, turn.wait * 2)
        turns[n] = (now() + wait, wait)
    }

    public func allows(_ url: URL) -> Bool {
        let n = CDN.host(of: url), a = CDN.address(of: url)
        return !banned.contains("node:\(n)") && !banned.contains("address:\(a)") && !banned.contains("pair:\(n) \(a)")
    }
    public func allowsNode(_ url: URL) -> Bool { !banned.contains("node:\(CDN.host(of: url))") }
    public func allowsAddress(_ url: URL) -> Bool { !banned.contains("address:\(CDN.address(of: url))") }
    public var bannedHosts: [String] { banned.filter { $0.hasPrefix("node:") }.map { String($0.dropFirst(5)) }.sorted() }

    public func reset() {
        emptyReplies.removeAll(); emptyOrder.removeAll(); goodNodes.removeAll(); goodAddresses.removeAll()
        reported.removeAll(); banned.removeAll(); turns.removeAll()
    }
}

public struct CDNNodeStatus: Hashable, Sendable {
    public enum State: String, Sendable { case healthy, untested, blocked, banned }
    public let host: String
    public let state: State
    public let bytesPerSecond: Double
}

/// The source of one DASH representation: Bilibili's base + backup URLs.
public struct MediaSource: Hashable, Sendable {
    public var primary: URL?
    public var backups: [URL]
    public init(primary: URL?, backups: [URL] = []) { self.primary = primary; self.backups = backups }
    /// A stable cache key for this file, independent of node and signature.
    public var fileKey: String { (primary ?? backups.first).map { $0.path } ?? "" }
}

/// Per-representation resolver (BTR `createResolver`). Not thread-safe: owned by `Downloader`.
public final class CDNResolver {
    /// How long a measured speed counts.
    public static let measurementTTLms: Double = 90_000

    struct Health { var failures = 0; var blockedUntil: Double = 0; var lastSuccessAt: Double = 0 }
    struct Route { var lastSuccessAt: Double = 0; var lastMeasuredAt: Double = 0; var bps: Double = 0 }

    public let source: MediaSource
    public var mode: CDNMode
    public var customHosts: [String]
    public let hostConfig: CDNHostConfig
    public let bans: BanList?
    let now: MillisecondClock
    /// BiliTV: a node's speed remembered from earlier videos (`NodeMemory`), by host; 0 = unknown. A remembered node
    /// counts as measured until this video measures it: no warm-up range goes wide for it and no range explores it.
    let priors: (String) -> Double

    private var health: [URL: Health] = [:]
    private var routes: [String: Route] = [:]
    private var cursor = 0, mediaRangeCount = 0, rangeCursor = 0

    public init(source: MediaSource, mode: CDNMode, customHosts: [String] = [], hosts: CDNHostConfig = .builtIn,
                bans: BanList? = nil, now: @escaping MillisecondClock = systemMilliseconds,
                priors: @escaping (String) -> Double = { _ in 0 }) {
        self.source = source; self.mode = mode; self.customHosts = customHosts
        self.hostConfig = hosts; self.bans = bans; self.now = now; self.priors = priors
    }

    private func routeKey(_ url: URL) -> String { (url.host ?? "") + (url.port.map { ":\($0)" } ?? "") + url.path }
    private func measurement(_ url: URL) -> Route? { routes[routeKey(url)] }
    private func measuredNow(_ url: URL, _ t: Double) -> Bool {
        guard let m = measurement(url), m.lastMeasuredAt > 0 else { return false }
        return t - m.lastMeasuredAt < Self.measurementTTLms
    }
    /// BiliTV: hosts this video has measured or seen fail (their remembered speed no longer stands in), and hosts
    /// that have delivered in this video.
    private var measuredHosts = Set<String>(), deliveredHosts = Set<String>()
    private func prior(_ url: URL) -> Double {
        let host = CDN.host(of: url)
        return measuredHosts.contains(host) ? 0 : priors(host)
    }
    /// The host has delivered a piece in this video.
    public func hasDelivered(_ url: URL) -> Bool { deliveredHosts.contains(CDN.host(of: url)) }
    /// Measured within the TTL, or remembered.
    private func known(_ url: URL, _ t: Double) -> Bool { measuredNow(url, t) || prior(url) > 0 }
    /// Proven addresses first, then by speed: this video's fresh measurement, else the remembered one, else a stale one.
    private func bySpeed(_ a: URL, _ b: URL) -> Bool {
        let am = measurement(a) ?? Route(), bm = measurement(b) ?? Route()
        let asucc = am.lastSuccessAt > 0, bsucc = bm.lastSuccessAt > 0
        if asucc != bsucc { return asucc }
        let t = now()
        func rank(_ u: URL, _ m: Route) -> Double { measuredNow(u, t) ? m.bps : prior(u) > 0 ? prior(u) : m.bps }
        return rank(a, am) > rank(b, bm)
    }
    private func notBlocked(_ t: Double) -> (URL) -> Bool { { (self.health[$0]?.blockedUntil ?? 0) <= t } }

    /// The mode's addresses (BTR `representationUrls`), then — BiliTV change — the addresses
    /// Bilibili itself returned that the mode leaves out (e.g. Akamai / overseas COS in mainland
    /// mode). On the Apple TV, mainland nodes often missed the 5.5 s first-byte timeout from
    /// overseas while the returned overseas URLs were fast; without these the downloader had
    /// nothing left to try. They sit last and are ranked by measured speed like any node.
    public func allURLs() -> [URL] {
        let modeURLs = CDN.representationURLs(primary: source.primary, backups: source.backups, mode: mode,
                                              customHosts: customHosts, hosts: hostConfig)
        let returned = CDN.unique(([source.primary] + source.backups.map { Optional($0) }).compactMap(CDN.safeMediaURL))
        return CDN.unique(modeURLs + returned.filter { !CDN.isRelay($0) })
    }

    private func unbanned(_ list: [URL]) -> [URL] {
        guard let bans else { return list }
        let allowed = list.filter(bans.allows)
        return allowed.isEmpty ? list : allowed
    }

    public func urls() -> [URL] { unbanned(allURLs()) }
    public func allows(_ url: URL) -> Bool { bans?.allows(url) ?? true }

    /// Rotated list for a piece; skips back-off-blocked nodes when possible.
    public func ordered(pieceIndex: Int = 0, excluding: Set<URL> = []) -> [URL] {
        let t = now()
        let candidates = urls().filter { !excluding.contains($0) }
        let available = candidates.filter(notBlocked(t))
        let pool = available.isEmpty ? candidates : available
        guard !pool.isEmpty else { return [] }
        let offset = (cursor + pieceIndex) % pool.count
        cursor = (cursor + 1) % pool.count
        return Array(pool[offset...] + pool[..<offset])
    }

    /// Nodes to spread one range over: all on the first range, measured-fastest plus one
    /// exploration slot after warm-up (1 range on mainland, 4 elsewhere). With remembered nodes
    /// the warm-up is skipped.
    public func rangeCandidates() -> [URL] {
        let t = now()
        let pool = urls().filter(notBlocked(t)).sorted(by: bySpeed)
        if pool.isEmpty { return urls() }
        let firstRange = mediaRangeCount == 0
        let width = min(firstRange ? pool.count : 6, pool.count)
        var selected: [URL]
        let warmup = mode == .mainland ? 1 : 4
        if mediaRangeCount < warmup && !pool.contains(where: { prior($0) > 0 }) {
            selected = Array(pool.prefix(width))
            rangeCursor = width % pool.count
        } else {
            let measured = pool.filter { known($0, t) }
            let rest = pool.filter { !known($0, t) }
            let places = min(rest.count, max(1, width - measured.count))
            let explore = (0..<places).map { rest[(rangeCursor + $0) % rest.count] }
            rangeCursor = (rangeCursor + places) % max(1, pool.count)
            selected = Array(measured.prefix(max(0, width - explore.count))) + explore
            for url in pool where selected.count < min(3, pool.count) && !selected.contains(url) { selected.append(url) }
        }
        mediaRangeCount += 1
        return selected
    }

    /// First request: races Bilibili's own addresses too (except custom mode); max 8. BiliTV: remembered
    /// nodes first, fastest first, so the race for init and index starts on the nodes that served this network.
    public func startupCandidates() -> [URL] {
        let t = now()
        let customActive = mode == .custom && !customHosts.map(RangeCore.normalizeCdnHost).filter { !$0.isEmpty }.isEmpty
        let originals = customActive ? [] : ([source.primary] + source.backups.map { Optional($0) }).compactMap(CDN.safeMediaURL)
        let list = unbanned(CDN.unique(originals + allURLs())).filter(notBlocked(t))
        let remembered = list.filter { prior($0) > 0 }.sorted { prior($0) > prior($1) }
        return Array((remembered + list.filter { prior($0) <= 0 }).prefix(8))
    }

    public func rescueCandidates() -> [URL] {
        let t = now()
        return urls().filter(notBlocked(t)).sorted(by: bySpeed)
    }

    /// BiliTV: a banned node whose trial turn has come (taking the turn), for one extra copy of a prefetch piece.
    public func probationCandidate() -> URL? {
        guard let bans, let url = allURLs().first(where: { !bans.allows($0) && bans.probationDue($0) }) else { return nil }
        bans.takeProbation(url)
        return url
    }

    /// A completed transfer; `bps` is 0 when too short to measure.
    public func success(_ url: URL, bps: Double) {
        bans?.success(url)
        deliveredHosts.insert(CDN.host(of: url))
        if bps > 0 { measuredHosts.insert(CDN.host(of: url)) }
        let old = measurement(url) ?? Route()
        let t = now()
        let measured = bps > 0
        health[url] = Health(failures: 0, blockedUntil: 0, lastSuccessAt: t)
        routes[routeKey(url)] = Route(
            lastSuccessAt: t,
            lastMeasuredAt: measured ? t : old.lastMeasuredAt,
            bps: !measured ? old.bps : old.bps > 0 ? old.bps * 0.65 + bps * 0.35 : bps)
    }

    /// Speed of a transfer cut off before its end (lost hedge race).
    public func sample(_ url: URL, bps: Double) {
        guard bps > 0 else { return }
        measuredHosts.insert(CDN.host(of: url))
        let old = measurement(url) ?? Route()
        routes[routeKey(url)] = Route(lastSuccessAt: old.lastSuccessAt, lastMeasuredAt: now(),
                                      bps: old.bps > 0 ? old.bps * 0.65 + bps * 0.35 : bps)
    }

    /// Exponential back-off: 3 s × 2^min(failures,4), capped at 60 s.
    public func failure(_ url: URL, error: TransferFailure, receivedBytes: Int = 0) {
        if error.isCancelled { return }
        measuredHosts.insert(CDN.host(of: url))
        bans?.record(url, receivedBytes: receivedBytes, error: error)
        var h = health[url] ?? Health()
        h.failures += 1
        h.blockedUntil = now() + min(60_000, 3_000 * pow(2, Double(min(h.failures, 4))))
        health[url] = h
    }

    /// Measured bytes/s of an address, else the remembered one (BiliTV); 0 when unknown or stale.
    public func speed(_ url: URL) -> Double { measuredNow(url, now()) ? measurement(url)?.bps ?? 0 : prior(url) }

    public func status() -> [CDNNodeStatus] {
        let t = now()
        let all = allURLs()
        let usable = bans.map { b in all.filter(b.allowsAddress) } ?? all
        return (usable.isEmpty ? all : usable).map { url in
            let h = health[url] ?? Health()
            let nodeBanned = bans.map { !$0.allowsNode(url) } ?? false
            let state: CDNNodeStatus.State = nodeBanned ? .banned : h.blockedUntil > t ? .blocked
                : (measurement(url)?.lastSuccessAt ?? 0) > 0 ? .healthy : .untested
            return CDNNodeStatus(host: CDN.host(of: url), state: state, bytesPerSecond: measurement(url)?.bps ?? 0)
        }
    }
}
