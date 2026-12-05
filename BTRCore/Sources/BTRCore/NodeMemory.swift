import Foundation

// BiliTV, after BiliFast's NodeMemory (GPL-3.0, https://github.com/KaiC5504/BiliFast,
// packages/bili_core/lib/src/engine/node_memory.dart and node_memory_store.dart) — see THIRD_PARTY_NOTICES.md.
//
// What the engine measured about each CDN node, kept across videos and launches. Without it every video starts blind:
// the first four ranges overseas go to every node to measure them, the slowest included, and the first hedges fire
// before the usual first-byte time is known. Speeds belong to a network, so they are kept per network (the home
// Wi-Fi's prefix, hashed). A node's ranking holds for weeks, its speed less well: an estimate's weight halves every
// 12 hours and it is dropped after two days.

/// Where the node memory lives between launches.
public protocol NodeMemoryStore: Sendable {
    func load() -> Data?
    func save(_ data: Data)
}

/// A JSON file, written beside itself and moved over, so a kill mid-write keeps the old memory.
public struct FileNodeMemoryStore: NodeMemoryStore {
    public let url: URL
    public init(url: URL) { self.url = url }

    /// `Caches/BTRCore/node-memory.json`: the system may delete it, which costs one slower start.
    public static var caches: FileNodeMemoryStore? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            .map { FileNodeMemoryStore(url: $0.appendingPathComponent("BTRCore/node-memory.json")) }
    }

    public func load() -> Data? { try? Data(contentsOf: url) }

    public func save(_ data: Data) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

/// Names the network the device is on, so speeds measured at home are not used elsewhere.
public enum NetworkSignature {
    /// The first Wi-Fi / Ethernet interface's IPv4 /24, hashed: "lan:<12 hex>"; "" (memory off) when there is none.
    public static func current() -> String {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return "" }
        defer { freeifaddrs(list) }
        var found: [(name: String, address: String)] = []
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let i = p.pointee
            guard let sa = i.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET), i.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            found.append((String(cString: i.ifa_name), String(cString: host)))
        }
        return signature(interfaces: found)
    }

    static func signature(interfaces: [(name: String, address: String)]) -> String {
        guard let lan = interfaces.first(where: { $0.name.hasPrefix("en") }) else { return "" }
        let prefix = lan.address.split(separator: ".").prefix(3).joined(separator: ".")
        var h: UInt64 = 0xcbf2_9ce4_8422_2325  // FNV-1a
        for b in prefix.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        return "lan:" + String(String(h, radix: 16).suffix(12))
    }
}

/// Not thread-safe: owned by the `Downloader` actor (or one test).
public final class NodeMemory: @unchecked Sendable {
    /// What a node did before this video measured it.
    public struct Prior: Equatable, Sendable {
        /// One connection's speed over a whole piece, first byte included, as `CDNResolver` measures it; 0 = unknown.
        public var bytesPerSecond: Double
        /// 0 = unknown.
        public var firstByteMs: Double
    }

    struct Estimate: Codable, Equatable {
        var bps = 0.0, bpsAt = 0.0, ttfbMs = 0.0, ttfbAt = 0.0
    }

    struct Saved: Codable {
        var version: Int
        /// Least recently used first.
        var networks: [Network]
        struct Network: Codable { var signature: String; var nodes: [String: Estimate] }
    }

    public static let halfLifeMs = 12 * 3_600_000.0
    /// Weight under which an estimate is dropped: four half-lives, two days.
    public static let minWeight = 1.0 / 16
    /// Home and a few other places.
    public static let maxNetworks = 8
    static let version = 1
    static let saveIntervalMs = 30_000.0

    let store: NodeMemoryStore
    let networkSignature: @Sendable () -> String
    let wallClock: @Sendable () -> Double
    private var networks: [Saved.Network] = []
    public private(set) var signature = ""
    private var dirty = false
    private var savedAt = -Double.infinity

    public init(store: NodeMemoryStore, networkSignature: @escaping @Sendable () -> String = { NetworkSignature.current() },
                wallClock: @escaping @Sendable () -> Double = { Date().timeIntervalSince1970 * 1000 }) {
        self.store = store
        self.networkSignature = networkSignature
        self.wallClock = wallClock
        if let data = store.load(), let saved = try? JSONDecoder().decode(Saved.self, from: data), saved.version == Self.version {
            networks = Array(saved.networks.filter { !$0.signature.isEmpty }.suffix(Self.maxNetworks))
        }
        refreshNetwork()
    }

    /// The memory in the caches directory.
    public static func inCaches() -> NodeMemory? { FileNodeMemoryStore.caches.map { NodeMemory(store: $0) } }

    /// Looks the network up again (a new video starts).
    public func refreshNetwork() {
        signature = networkSignature()
        guard !signature.isEmpty, let i = networks.firstIndex(where: { $0.signature == signature }) else { return }
        networks.append(networks.remove(at: i))
    }

    private func weight(_ at: Double) -> Double { at > 0 ? pow(0.5, max(0, wallClock() - at) / Self.halfLifeMs) : 0 }

    /// What this network has seen of `host`, fields older than two days left out.
    public func prior(host: String) -> Prior? {
        guard !signature.isEmpty, let e = networks.last(where: { $0.signature == signature })?.nodes[host] else { return nil }
        let bps = e.bps > 0 && weight(e.bpsAt) >= Self.minWeight ? e.bps : 0
        let ttfb = e.ttfbMs > 0 && weight(e.ttfbAt) >= Self.minWeight ? e.ttfbMs : 0
        return bps > 0 || ttfb > 0 ? Prior(bytesPerSecond: bps, firstByteMs: ttfb) : nil
    }

    /// The usual first byte over the nodes this network knows (median), 0 when none.
    public func typicalFirstByteMs() -> Double {
        guard let nodes = networks.last(where: { $0.signature == signature && !signature.isEmpty })?.nodes else { return 0 }
        let v = nodes.keys.compactMap { prior(host: $0)?.firstByteMs }.filter { $0 > 0 }.sorted()
        return v.isEmpty ? 0 : v[(v.count - 1) / 2]
    }

    /// A new measurement of `host`: `bps` is the resolver's current estimate and replaces the stored one; a first
    /// byte is blended into it (0.7 / 0.3) while the stored one is fresh.
    public func record(host: String, bps: Double? = nil, firstByteMs: Double? = nil) {
        guard !signature.isEmpty, !host.isEmpty else { return }
        if !networks.contains(where: { $0.signature == signature }) {
            networks.append(.init(signature: signature, nodes: [:]))
            if networks.count > Self.maxNetworks { networks.removeFirst() }
        }
        let i = networks.count - 1  // refreshNetwork keeps the current network last
        let t = wallClock()
        var e = networks[i].nodes[host] ?? Estimate()
        if let bps, bps > 0 { e.bps = bps; e.bpsAt = t }
        if let ms = firstByteMs, ms > 0 {
            e.ttfbMs = e.ttfbMs > 0 && weight(e.ttfbAt) >= 0.5 ? e.ttfbMs * 0.7 + ms * 0.3 : ms
            e.ttfbAt = t
        }
        networks[i].nodes[host] = e
        dirty = true
    }

    /// `host` failed with nothing sent before delivering anything in this video: its remembered speed halves, so a
    /// node that has gone dark stops leading the next videos' first ranges.
    public func recordFailure(host: String) {
        guard !signature.isEmpty, let i = networks.lastIndex(where: { $0.signature == signature }),
              var e = networks[i].nodes[host], e.bps > 0 else { return }
        e.bps /= 2
        e.bpsAt = wallClock()
        networks[i].nodes[host] = e
        dirty = true
    }

    /// Writes the memory when it changed, at most every 30 s unless `force`.
    public func saveIfDue(force: Bool = false) {
        let t = wallClock()
        guard dirty, force || t - savedAt >= Self.saveIntervalMs else { return }
        let kept = networks.map { n in
            Saved.Network(signature: n.signature, nodes: n.nodes.filter { weight(max($0.value.bpsAt, $0.value.ttfbAt)) >= Self.minWeight })
        }.filter { !$0.nodes.isEmpty }
        guard let data = try? JSONEncoder().encode(Saved(version: Self.version, networks: kept)) else { return }
        store.save(data)
        dirty = false
        savedAt = t
    }
}
