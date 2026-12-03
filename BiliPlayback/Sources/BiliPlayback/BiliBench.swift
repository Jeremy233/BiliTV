import BiliKit
import BTRCore
import Foundation

/// One measured playback of a public video, read-only: three API requests 2.5 s apart (nav for the WBI keys, view,
/// playurl), then BTRCore's `PlaybackBench` plays it through the local proxy: start, a fill phase, and seeks to
/// seeded positions. Anonymous unless the caller passes a client (the app's logged-in one gets 4K, HDR and Dolby
/// Vision). For `bili-play --bench` on a Mac, and a debug build of the app on the Apple TV.
public enum BiliBench {
    public struct Options: Sendable {
        public var settings = BTRSettings.defaults
        public var quality = Quality.dolbyVision.rawValue
        /// Picks the seek positions: another seed reads parts of the file the CDN has not just served.
        public var seed: UInt64 = 1
        public var seeks = 3
        public var start: Double = 0
        public var fillSeconds = 12.0
        public var watchSeconds = 3.0
        /// With three seeks the run stays under a minute: 6 s of API pauses, prepare, then at most 7 + 12 + 3 × (7 + 3) s.
        public var windowTimeout = 7.0
        public init() {}
    }

    public enum Stop: Error, CustomStringConvertible {
        case riskControl(String)
        public var description: String { if case let .riskControl(s) = self { return "stopped: \(s); wait 10 minutes" }; return "" }
    }

    static let pause: UInt64 = 2_500_000_000

    /// Rethrows a 412 or a risk-control code as `Stop`, so the caller stops calling the host.
    static func guarded<T>(_ what: String, _ call: () async throws -> T) async throws -> T {
        do { return try await call() } catch let e as BiliError {
            switch e {
            case .http(412): throw Stop.riskControl("\(what): HTTP 412")
            case let .api(code, _) where [-352, -412, -799].contains(code): throw Stop.riskControl("\(what): code \(code)")
            case .riskControl: throw Stop.riskControl("\(what): v_voucher")
            default: throw e
            }
        }
    }

    /// Seek targets: `count` seeded positions between 10% and 90% of `duration`, each in a different part of it.
    static func positions(count: Int, duration: Double, seed: UInt64) -> [Double] {
        var state = seed &* 0x9E37_79B9_7F4A_7C15 | 1
        return (0..<count).map { i in
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            let slot = 0.8 / Double(count)
            let f = 0.1 + slot * (Double(i) + Double(state % 1000) / 1000)
            return (f * duration).rounded()
        }
    }

    public static func run(bvid: String, page: Int = 1, options: Options, client: BiliClient? = nil,
                           log: @escaping @Sendable (String) -> Void) async throws -> PlaybackBench.Report {
        let client = client ?? BiliClient(persistence: MemoryCookiePersistence())
        _ = try await guarded("nav") { try await client.nav() }
        try await Task.sleep(nanoseconds: pause)
        let view = try await guarded("view") { try await client.view(bvid: bvid) }
        try await Task.sleep(nanoseconds: pause)
        let cid = view.pages?.first { $0.page == page }?.cid ?? view.cid
        let play = try await guarded("playurl") { try await client.fetchPlayURL(bvid: bvid, cid: cid) }
        let player = BiliPlayer(client: client, settings: options.settings)
        defer { player.stop() }
        let started = Date()
        let p = try await player.prepare(view: view, play: play, page: page, selection: StreamSelection(quality: options.quality),
                                         startPosition: options.start)
        log(String(format: "prepare: %.2f s (sidx and init, both tracks)", Date().timeIntervalSince(started)))
        log("video: qn=\(p.video.id) \(p.video.codecs) \(p.video.width ?? 0)x\(p.video.height ?? 0) \(p.video.bandwidth / 1000) kbps, offered \(p.availableQualities)")
        for a in p.audio { log("audio: \(a.id) \(a.codecs) \(a.bandwidth / 1000) kbps") }
        var plan = PlaybackBench.Plan()
        plan.start = options.start
        plan.seeks = positions(count: options.seeks, duration: p.duration, seed: options.seed)
        plan.fillSeconds = options.fillSeconds
        plan.watchSeconds = options.watchSeconds
        plan.timeoutSeconds = options.windowTimeout
        let report = try await PlaybackBench.run(master: p.masterURL, plan: plan,
                                                 playback: { await player.updatePlayback(position: $0, rate: $1) },
                                                 stats: { await player.stats() })
        if let d = await player.stats().downloader {
            for n in d.nodes { log(String(format: "node %@ %@ %.2f MB/s", n.host, n.state.rawValue, n.bytesPerSecond / 1_048_576)) }
            if d.autoReason.contains("412") { log("CDN answered 412 (\(d.autoReason)): stop measuring for 10 minutes") }
        }
        return report
    }
}
