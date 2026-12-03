import BTRCore
import Foundation

// btr-bench sim: the whole engine (Downloader, LocalProxy, HLS) against a simulated CDN, timed by PlaybackBench's
// emulated player. Offline and repeatable, so engine versions can be compared run for run without touching Bilibili.
//
// The CDN sits behind one shared link. Each node has a first-byte time, a per-connection speed and a share of slow
// first bytes (a cache miss); a new connection costs a TCP and a TLS handshake (2 round trips) before its first
// request; all transfers share the link's capacity, max-min fair, each capped at its node's per-connection speed. The
// files are synthetic: a real init segment and sidx, pattern bytes after.

struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// A synthetic fMP4 file: init segment + sidx, then pattern bytes.
struct SimFile {
    let header: Data
    let initRange: ByteRange
    let indexRange: ByteRange
    let length: Int

    static func be32(_ v: Int) -> [UInt8] { [UInt8(v >> 24 & 0xff), UInt8(v >> 16 & 0xff), UInt8(v >> 8 & 0xff), UInt8(v & 0xff)] }
    static func box(_ type: String, _ payload: [UInt8]) -> [UInt8] { be32(8 + payload.count) + Array(type.utf8) + payload }

    /// `sizes` in bytes, each segment `seconds` long.
    init(sampleEntry: String, sizes: [Int], seconds: Double) {
        let ftyp = SimFile.box("ftyp", Array("iso5".utf8) + SimFile.be32(1) + Array("iso5dash".utf8))
        let entry = SimFile.box(sampleEntry, [UInt8](repeating: 0, count: 78))
        let stsd = SimFile.box("stsd", [0, 0, 0, 0] + SimFile.be32(1) + entry)
        let moov = SimFile.box("moov", SimFile.box("mvhd", [UInt8](repeating: 0, count: 100))
                               + SimFile.box("trak", SimFile.box("mdia", SimFile.box("minf", SimFile.box("stbl", stsd)))))
        let timescale = 1000
        var sidx: [UInt8] = [0, 0, 0, 0] + SimFile.be32(1) + SimFile.be32(timescale) + SimFile.be32(0) + SimFile.be32(0)
        sidx += [0, 0, UInt8(sizes.count >> 8), UInt8(sizes.count & 0xff)]
        for s in sizes { sidx += SimFile.be32(s) + SimFile.be32(Int(seconds * Double(timescale))) + SimFile.be32(0x9000_0000) }
        let initBytes = ftyp + moov, index = SimFile.box("sidx", sidx)
        header = Data(initBytes + index)
        initRange = ByteRange(start: 0, length: initBytes.count)
        indexRange = ByteRange(start: initBytes.count, length: index.count)
        length = header.count + sizes.reduce(0, +)
    }

    func bytes(from offset: Int, count: Int) -> Data {
        var d = Data(count: count)
        d.withUnsafeMutableBytes { (p: UnsafeMutableRawBufferPointer) in
            for i in 0..<count {
                let o = offset + i
                p[i] = o < header.count ? header[o] : UInt8(truncatingIfNeeded: o % 251)
            }
        }
        return d
    }
}

final class SimCDN: RangeTransport, @unchecked Sendable {
    struct Node {
        var firstByteMs: Double
        /// Bytes per second one connection gets at most.
        var connectionBps: Double
        /// Share of requests whose first byte takes `missMs` longer.
        var missRate = 0.0
        var missMs = 0.0
        /// Refuses every connection.
        var dead = false
    }

    final class Flow {
        let recorder: ByteRecorder
        let file: SimFile
        let range: ByteRange
        let host: String
        var sent = 0
        var credit = 0.0
        var continuation: CheckedContinuation<Void, Error>?
        init(recorder: ByteRecorder, file: SimFile, range: ByteRange, host: String) {
            self.recorder = recorder; self.file = file; self.range = range; self.host = host
        }
    }

    var name: String { "sim" }
    let linkBps: Double
    let rttMs: Double
    private let lock = NSLock()
    private var nodes: [String: Node]
    private let files: [String: SimFile]
    private var flows: [Int: Flow] = [:]
    private var flowSeq = 0
    /// "worker|host" → (connection id, last used).
    private var connections: [String: (id: Int, at: Double)] = [:]
    private var rng: SplitMix
    private var ticker: Task<Void, Never>?

    init(linkBps: Double, rttMs: Double, nodes: [String: Node], files: [String: SimFile], seed: UInt64) {
        self.linkBps = linkBps; self.rttMs = rttMs; self.nodes = nodes; self.files = files
        rng = SplitMix(state: seed)
    }

    func setNode(_ host: String, _ change: (inout Node) -> Void) { lock.withLock { if var n = nodes[host] { change(&n); nodes[host] = n } } }

    func invalidate() {}

    func stop() { lock.withLock { ticker?.cancel(); ticker = nil } }

    private func sleep(_ ms: Double) async throws { try await Task.sleep(nanoseconds: UInt64(max(0, ms) * 1e6)) }

    func fetch(_ request: TransportRequest, into recorder: ByteRecorder) async throws -> TransportResponse {
        let host = request.url.host ?? ""
        let key = "\(request.worker)|\(host)"
        let (node, file, conn, warm, delay): (Node?, SimFile?, Int, Bool, Double) = lock.withLock {
            let now = systemMilliseconds()
            let node = nodes[host]
            let existing = connections[key].flatMap { now - $0.at < 60_000 ? $0.id : nil }
            let id = existing ?? { flowSeq += 1; return 40_000 + flowSeq }()
            connections[key] = (id, now)
            let jitter = Double(rng.next() % 1000) / 1000 * 0.3
            let miss = node.map { Double(rng.next() % 10_000) / 10_000 < $0.missRate ? $0.missMs : 0 } ?? 0
            let firstByte = (node?.firstByteMs ?? 1_000) * (0.85 + jitter) + miss
            return (node, files[request.url.path], id, existing != nil, (existing != nil ? 0 : 2 * rttMs) + rttMs + firstByte)
        }
        guard let node, !node.dead else {
            try await sleep(rttMs)
            throw TransferFailure(.network, "connection refused")
        }
        try await sleep(delay)
        guard let file, request.range.end < file.length else { throw TransferFailure(.http(416), "Range 校验失败：HTTP 416") }
        let flow = Flow(recorder: recorder, file: file, range: request.range, host: host)
        let id: Int = lock.withLock { flowSeq += 1; return flowSeq }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                lock.withLock {
                    flow.continuation = c
                    flows[id] = flow
                    if ticker == nil { ticker = Task { await self.run() } }
                }
            }
        } onCancel: {
            let c: CheckedContinuation<Void, Error>? = lock.withLock { let f = flows.removeValue(forKey: id); let c = f?.continuation; f?.continuation = nil; return c }
            c?.resume(throwing: TransferFailure(.cancelled, "cancelled"))
        }
        lock.withLock { connections[key] = (conn, systemMilliseconds()) }
        let cr = RangeCore.parseContentRange("bytes \(request.range.start)-\(request.range.end)/\(file.length)")!
        return TransportResponse(status: 206, contentRange: cr,
                                 connection: ConnectionInfo(localPort: conn, remoteAddress: host, remotePort: 443, protocolName: "sim", reused: warm))
    }

    /// Every 10 ms: share the link max-min fairly among the flows (each capped at its node's speed) and deliver.
    private func run() async {
        var last = systemMilliseconds()
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 10_000_000)
            let now = systemMilliseconds(), dt = (now - last) / 1000
            last = now
            var finished: [CheckedContinuation<Void, Error>] = []
            var deliveries: [(ByteRecorder, Data)] = []
            lock.withLock {
                let active = flows.sorted { (nodes[$0.value.host]?.connectionBps ?? 0) < (nodes[$1.value.host]?.connectionBps ?? 0) }
                var capacity = linkBps, left = active.count
                for (id, f) in active {
                    let cap = nodes[f.host]?.connectionBps ?? 0
                    let rate = min(cap, capacity / Double(left))
                    capacity -= rate; left -= 1
                    f.credit += rate * dt
                    let n = min(Int(f.credit), f.range.length - f.sent)
                    if n > 0 {
                        deliveries.append((f.recorder, f.file.bytes(from: f.range.start + f.sent, count: n)))
                        f.sent += n; f.credit -= Double(n)
                    }
                    if f.sent >= f.range.length, let c = f.continuation {
                        f.continuation = nil; flows[id] = nil; finished.append(c)
                    }
                }
            }
            for (r, d) in deliveries { r.append(d) }
            for c in finished { c.resume() }
        }
    }
}

/// The simulation's node memory: kept for the run only, never written to disk.
final class SimMemoryStore: NodeMemoryStore, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    func load() -> Data? { lock.withLock { data } }
    func save(_ d: Data) { lock.withLock { data = d } }
}

/// `btr-bench sim`: one simulated playback, timed.
enum Simulation {
    struct Options {
        var seed: UInt64 = 1
        var linkMBps = 2.8
        var rttMs = 160.0
        var videoMbps = 13.0
        var minutes = 30.0
        var seeks: [Double] = [0.33, 0.66, 0.15]
        var fillSeconds = 15.0
        var watchSeconds = 4.0
        var threads: Int?
        /// Measure the engine's first video; otherwise a short unmeasured video plays first, as in an app that has
        /// played something on this network before.
        var cold = false
        /// "host@seconds": from then on the node answers late and slowly.
        var degrade: (host: String, at: Double)?
    }

    static let akamai = "upos-hz-mirrorakam.akamaized.net"
    static let profile: [String: SimCDN.Node] = [
        akamai: .init(firstByteMs: 90, connectionBps: 1_200_000, missRate: 0.2, missMs: 600),
        "upos-sz-mirroraliov.bilivideo.com": .init(firstByteMs: 300, connectionBps: 900_000),
        "upos-sz-mirrorcosov.bilivideo.com": .init(firstByteMs: 450, connectionBps: 600_000, missRate: 0.1, missMs: 800),
        "cn-hk-eq-01-01.bilivideo.com": .init(firstByteMs: 500, connectionBps: 250_000),
        "cn-hk-eq-01-03.bilivideo.com": .init(firstByteMs: 600, connectionBps: 150_000),
    ]

    static func url(_ host: String, _ file: String, _ os: String) -> URL {
        URL(string: "https://\(host)/upgcxcode/00/\(file).m4s?deadline=0&os=\(os)&upsig=SIM")!
    }

    static func run(_ o: Options) async throws {
        var rng = SplitMix(state: o.seed &* 7919)
        let segmentSeconds = 5.0, count = Int(o.minutes * 60 / segmentSeconds)
        let videoSizes = (0..<count).map { _ in Int(o.videoMbps * 1e6 / 8 * segmentSeconds * (0.6 + Double(rng.next() % 800) / 1000)) }
        let audioSizes = (0..<count).map { _ in Int(320_000 / 8 * segmentSeconds * (0.95 + Double(rng.next() % 100) / 1000)) }
        let video = SimFile(sampleEntry: "hvc1", sizes: videoSizes, seconds: segmentSeconds)
        let audio = SimFile(sampleEntry: "mp4a", sizes: audioSizes, seconds: segmentSeconds)
        // The warm-up video has files of its own: its leftovers must be of no use to the measured one.
        let cdn = SimCDN(linkBps: o.linkMBps * 1_048_576, rttMs: o.rttMs, nodes: profile,
                         files: ["/upgcxcode/00/00/1/1-1-30126.m4s": video, "/upgcxcode/00/00/1/1-1-30280.m4s": audio,
                                 "/upgcxcode/00/00/2/2-1-30126.m4s": video, "/upgcxcode/00/00/2/2-1-30280.m4s": audio], seed: o.seed)
        defer { cdn.stop() }
        var settings = BTRSettings()
        settings.mode = .overseas
        if let n = o.threads { settings.concurrency = n; settings.autoConcurrency = false }
        let memory = NodeMemory(store: SimMemoryStore(), networkSignature: { "sim" })
        let session = BTRPlaybackSession(settings: settings, transport: cdn, memory: memory)
        defer { session.proxy.stop() }
        func tracks(_ dir: String) -> [DashTrack] {
            func source(_ file: String) -> MediaSource {
                MediaSource(primary: url(akamai, "\(dir)/\(file)", "akam"), backups: [url("upos-sz-mirrorcosov.bilivideo.com", "\(dir)/\(file)", "cosovbv")])
            }
            let n = dir.split(separator: "/").last ?? "1"
            var v = DashTrack(id: "v126", kind: .video, source: source("\(n)-1-30126"), codecs: "hvc1.2.4.L153.90", bandwidth: Int(o.videoMbps * 1e6))
            v.width = 3840; v.height = 2160; v.initRange = video.initRange; v.indexRange = video.indexRange
            var a = DashTrack(id: "a30280", kind: .audio, source: source("\(n)-1-30280"), codecs: "mp4a.40.2", bandwidth: 320_000)
            a.isDefault = true; a.initRange = audio.initRange; a.indexRange = audio.indexRange
            return [v, a]
        }
        let proxy = session.proxy
        if !o.cold {
            var warm = PlaybackBench.Plan()
            warm.fillSeconds = 8
            _ = try await PlaybackBench.run(master: try await session.prepare(tracks: tracks("00/2"), startPosition: 0), plan: warm,
                                            playback: { await proxy.updatePlayback(position: $0, rate: $1) }, stats: { await proxy.stats() })
        }
        let t0 = systemMilliseconds()
        let master = try await session.prepare(tracks: tracks("00/1"), startPosition: 0)
        print(String(format: "prepare: %.2f s (init + sidx)", (systemMilliseconds() - t0) / 1000))
        if let d = o.degrade {
            Task {
                try? await Task.sleep(nanoseconds: UInt64(d.at * 1e9))
                cdn.setNode(d.host) { $0.connectionBps *= 0.05; $0.missRate = 1; $0.missMs = 3_000 }
                print(String(format: "  [%.0f s] %@ degraded", d.at, d.host))
            }
        }
        var plan = PlaybackBench.Plan()
        plan.fillSeconds = o.fillSeconds
        plan.watchSeconds = o.watchSeconds
        plan.seeks = o.seeks.map { ($0 * o.minutes * 60 / segmentSeconds).rounded() * segmentSeconds + 1.5 }
        let report = try await PlaybackBench.run(master: master, plan: plan,
                                                 playback: { await proxy.updatePlayback(position: $0, rate: $1) },
                                                 stats: { await proxy.stats() })
        report.lines.forEach { print($0) }
    }
}
