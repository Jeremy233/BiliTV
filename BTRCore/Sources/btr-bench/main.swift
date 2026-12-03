import BTRCore
import Foundation

/// Signed CDN URLs must never be printed in full: mask every query string.
func masked(_ text: String) -> String {
    text.replacingOccurrences(of: #"\?[^\s'"]*"#, with: "?<masked>", options: .regularExpression)
}

// btr-bench <url> [--threads N] [--bytes MB] [--strategy all|shared|per-worker|nw] [--no-swap] [--mode overseas|mainland]
//
// Downloads the first --bytes of <url> once with 1 worker and once with N workers per
// connection strategy, then prints throughput and how many distinct TCP connections (local
// ports from URLSessionTaskMetrics / NWPath) carried the data.
//
// btr-bench sim [--seed N] [--link MB/s] [--rtt ms] [--mbps N] [--threads N] [--cold] [--degrade host@seconds]
//
// One playback through the whole engine against a simulated CDN (see Sim.swift), timed by an emulated player.

struct Options {
    var url: URL
    var threads = 16
    var megabytes = 32
    var strategies = ["shared", "per-worker", "nw"]
    var swapHosts = false
    var mode: CDNMode = .overseas
    var raw = false
}

func usage() -> Never {
    print("""
    usage: btr-bench <url> [--threads N] [--bytes MB] [--strategy all|shared|per-worker|nw] [--swap] [--mode overseas|mainland] [--raw]
           btr-bench sim [--seed N] [--link MB/s] [--rtt ms] [--mbps N] [--threads N] [--cold] [--degrade host@seconds]
      --threads N      workers for the parallel run (default 16)
      --bytes MB       how much of the file to fetch (default 32, clamped to file size)
      --strategy S     connection strategy to test (default all)
      --swap           also spread pieces over BTR's CDN host list (host swap); default: only the given host
      --mode M         host list for --swap (default overseas)
      --raw            transport only: N equal pieces on N workers, no BTR scheduling, any https URL
    sim:
      --seed N         simulation seed: segment sizes, cache misses (default 1)
      --link MB/s      shared link capacity (default 2.8)
      --rtt ms         round trip to the CDN; a new connection costs two more (default 160)
      --mbps N         video bitrate (default 13, Bilibili's 杜比视界)
      --threads N      fixed thread count (default automatic)
      --cold           measure the engine's first video (default: an 8 s video plays first, unmeasured)
      --degrade h@s    from s seconds on, node h answers late and at 5% of its speed
    """)
    exit(2)
}

func parse() -> Options {
    var args = Array(CommandLine.arguments.dropFirst())
    guard let first = args.first, !first.hasPrefix("-"), let url = URL(string: first) else { usage() }
    args.removeFirst()
    var o = Options(url: url)
    while let a = args.first {
        args.removeFirst()
        func value() -> String { guard let v = args.first else { usage() }; args.removeFirst(); return v }
        switch a {
        case "--threads", "-n": o.threads = max(1, Int(value()) ?? 16)
        case "--bytes": o.megabytes = max(1, Int(value()) ?? 32)
        case "--strategy":
            let v = value()
            o.strategies = v == "all" ? ["shared", "per-worker", "nw"] : [v]
        case "--swap": o.swapHosts = true
        case "--raw": o.raw = true
        case "--mode": o.mode = CDNMode(rawValue: value()) ?? .overseas
        default: usage()
        }
    }
    return o
}

func transport(_ name: String, threads: Int) -> RangeTransport {
    switch name {
    case "shared": return URLSessionTransport(strategy: .shared(maxConnectionsPerHost: threads))
    case "per-worker": return URLSessionTransport(strategy: .perWorker)
    case "nw": return NWHTTP1Transport()
    default: print("unknown strategy \(name)"); exit(2)
    }
}

struct RunResult { var seconds: Double; var bytes: Int; var connections: Set<String>; var protocols: Set<String>; var hosts: [String]; var hedges: Int; var retries: Int }

/// Records every connection the transport reports.
final class Spy: RangeTransport, @unchecked Sendable {
    let inner: RangeTransport
    private let lock = NSLock()
    private(set) var connections = Set<String>()
    private(set) var protocols = Set<String>()
    init(_ inner: RangeTransport) { self.inner = inner }
    var name: String { inner.name }
    func fetch(_ request: TransportRequest, into recorder: ByteRecorder) async throws -> TransportResponse {
        let r = try await inner.fetch(request, into: recorder)
        if let c = r.connection {
            lock.withLock { connections.insert(c.key); if let p = c.protocolName { protocols.insert(p) } }
        }
        return r
    }
    func invalidate() { inner.invalidate() }
}

func probeLength(_ o: Options) async throws -> Int {
    let t = URLSessionTransport(strategy: .shared(maxConnectionsPerHost: 1))
    defer { t.invalidate() }
    let rec = ByteRecorder()
    var req = TransportRequest(url: o.url, range: ByteRange(start: 0, end: 0), worker: 0)
    req.headers = defaultBilibiliHeaders
    let r = try await t.fetch(req, into: rec)
    return r.contentRange.total ?? 1
}

func run(_ o: Options, strategy: String, threads: Int, length: Int) async throws -> RunResult {
    let spy = Spy(transport(strategy, threads: threads))
    var s = DownloaderSettings()
    s.autoConcurrency = false
    s.concurrency = threads
    s.mode = o.mode
    s.cacheBytes = 0
    // One worker = one request for the whole range; don't let BTR's 15 s attempt cap chop it.
    if threads == 1 { s.attemptTimeoutMs = 600_000 }
    let d = Downloader(transport: spy, settings: s)
    // Without --swap, pin to the given URL only (custom mode with its own host, or a relay).
    if !o.swapHosts { await d.update { $0.mode = .custom; $0.customHosts = [o.url.host ?? ""] } }
    await d.register(id: "bench", source: MediaSource(primary: o.url))
    let start = systemMilliseconds()
    let result = try await d.fetch(id: "bench", range: ByteRange(start: 0, end: length - 1), priority: .normal)
    let seconds = (systemMilliseconds() - start) / 1000
    let st = await d.stats()
    spy.invalidate()
    return RunResult(seconds: seconds, bytes: result.data.count, connections: spy.connections, protocols: spy.protocols,
                     hosts: result.hosts, hedges: st.hedges, retries: st.retries)
}

/// Transport only: split into `threads` pieces, one per worker, all at once.
func runRaw(_ o: Options, strategy: String, threads: Int, length: Int) async throws -> RunResult {
    let spy = Spy(transport(strategy, threads: threads))
    defer { spy.invalidate() }
    let pieces = RangeCore.splitRange(start: 0, end: length - 1, concurrency: threads, minChunkBytes: 32 * 1024)
    let start = systemMilliseconds()
    let bytes = try await withThrowingTaskGroup(of: Int.self) { g in
        for p in pieces {
            g.addTask {
                let rec = ByteRecorder()
                var req = TransportRequest(url: o.url, range: p.range, worker: p.index % threads)
                req.headers = defaultBilibiliHeaders
                _ = try await spy.fetch(req, into: rec)
                return rec.count
            }
        }
        return try await g.reduce(0, +)
    }
    return RunResult(seconds: (systemMilliseconds() - start) / 1000, bytes: bytes, connections: spy.connections,
                     protocols: spy.protocols, hosts: [o.url.host ?? ""], hedges: 0, retries: 0)
}

func report(_ label: String, _ r: RunResult) {
    let mbps = Double(r.bytes) / r.seconds / 1_048_576
    print(String(format: "  %@ %7.2f MB/s  %6.2f s  conns=%-3d proto=%@ hosts=%@ hedges=%d retries=%d",
                 label.padding(toLength: 12, withPad: " ", startingAt: 0) as NSString, mbps, r.seconds, r.connections.count,
                 r.protocols.sorted().joined(separator: "+") as NSString, r.hosts.joined(separator: ",") as NSString, r.hedges, r.retries))
}

func parseSim(_ arguments: [String]) -> Simulation.Options {
    var args = arguments
    var o = Simulation.Options()
    while let a = args.first {
        args.removeFirst()
        func value() -> String { guard let v = args.first else { usage() }; args.removeFirst(); return v }
        switch a {
        case "--seed": o.seed = UInt64(value()) ?? 1
        case "--link": o.linkMBps = Double(value()) ?? o.linkMBps
        case "--rtt": o.rttMs = Double(value()) ?? o.rttMs
        case "--mbps": o.videoMbps = Double(value()) ?? o.videoMbps
        case "--threads": o.threads = Int(value())
        case "--cold": o.cold = true
        case "--degrade":
            let p = value().split(separator: "@")
            guard p.count == 2, let at = Double(p[1]) else { usage() }
            o.degrade = (String(p[0]), at)
        default: usage()
        }
    }
    return o
}

if CommandLine.arguments.dropFirst().first == "sim" {
    let o = parseSim(Array(CommandLine.arguments.dropFirst(2)))
    let done = DispatchSemaphore(value: 0)
    Task {
        defer { done.signal() }
        do { try await Simulation.run(o) } catch { print("sim failed: \(error)"); exit(1) }
    }
    done.wait()
    exit(0)
}

let options = parse()
let semaphore = DispatchSemaphore(value: 0)
Task {
    defer { semaphore.signal() }
    do {
        let total = try await probeLength(options)
        let length = min(total, options.megabytes * 1024 * 1024)
        print("url host: \(options.url.host ?? "?")  file: \(total) bytes  fetching: \(length) bytes  relay=\(CDN.isRelay(options.url)) akamai=\(CDN.isAkamai(options.url))")
        for strategy in options.strategies {
            print("[\(strategy)]")
            let go = options.raw ? runRaw : run
            do { report("1 worker", try await go(options, strategy, 1, length)) }
            catch { print(masked("  1 worker failed: \(error)")) }
            do { report("\(options.threads) workers", try await go(options, strategy, options.threads, length)) }
            catch { print(masked("  \(options.threads) workers failed: \(error)")) }
        }
        print("""

        conns = distinct (local port, remote) pairs that delivered bytes. h2 on 'shared' typically shows 1.
        Cross-check: `nettop -p $(pgrep btr-bench) -m tcp` while it runs, or Proxyman's connection column.
        """)
    } catch {
        print(masked("probe failed: \(error)"))
        exit(1)
    }
}
semaphore.wait()
