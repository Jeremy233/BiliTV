import Foundation

// An emulated AVPlayer for timing the engine through the local proxy. It reads the master and media playlists, then
// the init and media segments the way AVPlayer does: one request at a time per track, video and audio side by side,
// up to a forward-buffer target. It plays in real time, reports the playhead once a second as the app does, and
// seeks by dropping its requests in flight and asking for the segment at the target. `btr-bench sim` runs it against
// a simulated CDN, `bili-play --bench` against Bilibili's.

public enum PlaybackBench {
    public struct Plan: Sendable {
        /// Where playback starts, in seconds.
        public var start: Double = 0
        /// Seek targets in seconds, in order.
        public var seeks: [Double] = []
        /// Wall seconds after the start with no forward-buffer limit: what the engine delivers when the player
        /// wants everything.
        public var fillSeconds: Double = 15
        /// Wall seconds of ordinary playback after each seek.
        public var watchSeconds: Double = 4
        /// Forward buffer the player keeps while watching.
        public var bufferTarget: Double = 30
        /// Media past the position, on both tracks, that counts as "ready".
        public var readySeconds: Double = 10
        /// A window not ready after this long is reported as not ready.
        public var timeoutSeconds: Double = 30
        public init() {}
    }

    /// Seconds from the moment the player asks for a position.
    public struct Window: Sendable {
        public var position: Double
        /// First byte of the video segment at the position.
        public var firstByte: Double?
        /// The segment at the position is in on both tracks: the first frame can show.
        public var playable: Double?
        /// `readySeconds` past the position are in on both tracks.
        public var ready: Double?
    }

    public struct Report: Sendable {
        public var playlists: Double = 0
        public var start = Window(position: 0)
        public var seeks: [Window] = []
        /// During the fill: what reached the player (cached bytes included), and what the CDN delivered.
        public var fillBytesPerSecond: Double = 0
        public var fillDownloadBytesPerSecond: Double = 0
        public var stalls = 0
        public var stallSeconds: Double = 0
        public var downloadedBytes = 0
        public var servedBytes = 0
        public var wastedBytes = 0
        public var hedges = 0
        public var retries = 0
        public var connectionsOpened = 0
        public var distinctConnections = 0

        public var lines: [String] {
            func s(_ v: Double?) -> String { v.map { String(format: "%.2f s", $0) } ?? "never" }
            func line(_ label: String, _ w: Window) -> String {
                "\(label): first byte \(s(w.firstByte)), playable \(s(w.playable)), ready \(s(w.ready))"
            }
            func mb(_ b: Int) -> String { String(format: "%.1f MB", Double(b) / 1_048_576) }
            var out = [String(format: "playlists: %.2f s", playlists),
                       line(String(format: "start at %.0f s", start.position), start)]
            for w in seeks { out.append(line(String(format: "seek to %.0f s", w.position), w)) }
            if !seeks.isEmpty {
                let med = { (k: KeyPath<Window, Double?>) in PlaybackBench.median(seeks.compactMap { $0[keyPath: k] }) }
                out.append("seek median: first byte \(s(med(\.firstByte))), playable \(s(med(\.playable))), ready \(s(med(\.ready)))")
            }
            out.append(String(format: "fill: %.2f MB/s to the player, %.2f MB/s from the CDN",
                              fillBytesPerSecond / 1_048_576, fillDownloadBytesPerSecond / 1_048_576))
            out.append(String(format: "stalls: %d (%.1f s)", stalls, stallSeconds))
            // Never served: bytes the CDN sent that never reached the player (prefetch still ahead at the end
            // included). Wasted: the part of them from copies that were cut off or lost a race.
            let waste = downloadedBytes > 0 ? Double(wastedBytes) * 100 / Double(downloadedBytes) : 0
            out.append("downloaded \(mb(downloadedBytes)), served \(mb(servedBytes)), wasted \(mb(wastedBytes)) "
                       + String(format: "(%.1f%%)", waste) + ", hedges \(hedges), retries \(retries), never served \(mb(max(0, downloadedBytes - servedBytes)))")
            out.append("connections: \(connectionsOpened) opened, \(distinctConnections) distinct")
            return out
        }
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    // MARK: Playlists

    struct Segment: Equatable { var start: Double; var duration: Double; var range: ByteRange }
    struct Track: Equatable { var media: URL; var initRange: ByteRange; var segments: [Segment] }

    /// The first variant's video playlist and its audio group's default rendition (AVPlayer starts on the first
    /// variant it can play).
    static func variant(master: String, base: URL) -> (video: URL, audio: URL?)? {
        let lines = master.components(separatedBy: "\n")
        guard let i = lines.firstIndex(where: { $0.hasPrefix("#EXT-X-STREAM-INF:") }), i + 1 < lines.count,
              let video = URL(string: lines[i + 1], relativeTo: base) else { return nil }
        let group = attribute("AUDIO", in: lines[i])
        let renditions = lines.filter { $0.hasPrefix("#EXT-X-MEDIA:") && $0.contains("TYPE=AUDIO") && attribute("GROUP-ID", in: $0) == group }
        let pick = renditions.first { $0.contains("DEFAULT=YES") } ?? renditions.first
        let audio = pick.flatMap { attribute("URI", in: $0) }.flatMap { URL(string: $0, relativeTo: base) }
        return (video.absoluteURL, audio?.absoluteURL)
    }

    static func attribute(_ name: String, in line: String) -> String? {
        guard let r = line.range(of: "\(name)=\"") else { return nil }
        let rest = line[r.upperBound...]
        return rest.firstIndex(of: "\"").map { String(rest[..<$0]) }
    }

    /// `length@offset`.
    static func byteRange(_ s: String) -> ByteRange? {
        let p = s.split(separator: "@").compactMap { Int($0) }
        guard p.count == 2, p[0] > 0 else { return nil }
        return ByteRange(start: p[1], length: p[0])
    }

    static func track(playlist: String, base: URL) -> Track? {
        var media: URL?, initRange: ByteRange?, segments: [Segment] = []
        var duration: Double?, range: ByteRange?, time = 0.0
        for line in playlist.components(separatedBy: "\n") {
            if line.hasPrefix("#EXT-X-MAP:") {
                media = attribute("URI", in: line).flatMap { URL(string: $0, relativeTo: base) }
                initRange = attribute("BYTERANGE", in: line).flatMap(byteRange)
            } else if line.hasPrefix("#EXTINF:") {
                duration = Double(line.dropFirst(8).split(separator: ",").first ?? "")
            } else if line.hasPrefix("#EXT-X-BYTERANGE:") {
                range = byteRange(String(line.dropFirst(17)))
            } else if !line.isEmpty, !line.hasPrefix("#"), let d = duration, let r = range {
                segments.append(Segment(start: time, duration: d, range: r))
                time += d
                duration = nil; range = nil
            }
        }
        guard let media, let initRange, !segments.isEmpty else { return nil }
        return Track(media: media.absoluteURL, initRange: initRange, segments: segments)
    }

    // MARK: Run

    /// Plays `master` by `plan`. `playback` receives the playhead as the app sends it (once a second and after a
    /// seek); `stats` is read before and after for the downloader's counters.
    public static func run(master: URL, plan: Plan, playback: @escaping @Sendable (Double, Double) async -> Void,
                           stats: @escaping @Sendable () async -> ProxyStats) async throws -> Report {
        let before = await stats()
        let player = EmulatedPlayer(plan: plan, playback: playback, stats: stats)
        var report = try await player.run(master: master)
        let after = await stats()
        let d0 = before.downloader, d1 = after.downloader
        report.servedBytes = after.bytesServed - before.bytesServed
        report.downloadedBytes = (d1?.totalBytes ?? 0) - (d0?.totalBytes ?? 0)
        report.wastedBytes = (d1?.wastedBytes ?? 0) - (d0?.wastedBytes ?? 0)
        report.hedges = (d1?.hedges ?? 0) - (d0?.hedges ?? 0)
        report.retries = (d1?.retries ?? 0) - (d0?.retries ?? 0)
        report.connectionsOpened = (d1?.connectionsOpened ?? 0) - (d0?.connectionsOpened ?? 0)
        report.distinctConnections = (d1?.distinctConnections ?? 0) - (d0?.distinctConnections ?? 0)
        return report
    }
}

/// The player's state: the playhead, each track's buffer, and the requests in flight.
final class EmulatedPlayer: @unchecked Sendable {
    typealias Track = PlaybackBench.Track
    let plan: PlaybackBench.Plan
    let playback: @Sendable (Double, Double) async -> Void
    let stats: @Sendable () async -> ProxyStats
    let transport = URLSessionTransport(strategy: .shared(maxConnectionsPerHost: 6))
    private let lock = NSLock()
    private var tracks: [Track] = []
    /// Per track: next segment to ask for, and how far it is buffered (seconds).
    private var next: [Int] = [], buffered: [Double] = []
    /// Bytes of finished segments plus those of requests in flight.
    private var finishedBytes = 0
    private var live: [ObjectIdentifier: ByteRecorder] = [:]
    private var position = 0.0, playing = false, target = 0.0
    private var stallStarted: Double?
    private(set) var stalls = 0, stallSeconds = 0.0
    /// First byte of the video segment at the latest position.
    private var firstByteAt: Double?

    init(plan: PlaybackBench.Plan, playback: @escaping @Sendable (Double, Double) async -> Void,
         stats: @escaping @Sendable () async -> ProxyStats) {
        self.plan = plan; self.playback = playback; self.stats = stats
    }

    func get(_ url: URL) async throws -> String {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw TransferFailure(.invalid, "playlist \(url.path)") }
        return String(decoding: data, as: UTF8.self)
    }

    func run(master: URL) async throws -> PlaybackBench.Report {
        defer { transport.invalidate() }
        var report = PlaybackBench.Report()
        let t0 = systemMilliseconds()
        guard let variant = PlaybackBench.variant(master: try await get(master), base: master) else {
            throw TransferFailure(.invalid, "no variant in master playlist")
        }
        var loaded: [Track] = []
        for url in [variant.video] + (variant.audio.map { [$0] } ?? []) {
            guard let t = PlaybackBench.track(playlist: try await get(url), base: url) else {
                throw TransferFailure(.invalid, "unreadable playlist \(url.path)")
            }
            loaded.append(t)
        }
        lock.withLock { tracks = loaded; next = loaded.map { _ in 0 }; buffered = loaded.map { _ in 0 } }
        report.playlists = (systemMilliseconds() - t0) / 1000
        let clock = Task { await self.tick() }
        defer { clock.cancel() }
        // The init segments, as AVPlayer reads them before the first media segment.
        try await withThrowingTaskGroup(of: Void.self) { g in
            for t in loaded { g.addTask { _ = try await self.fetch(t.media, t.initRange) } }
            try await g.waitForAll()
        }
        report.start = await window(at: plan.start, askedAt: t0, bufferTarget: .infinity)
        // Fill: no forward-buffer limit, so the player asks for the next segment as soon as one is in.
        let fillFrom = systemMilliseconds(), bytesFrom = received()
        let downloadedFrom = await stats().downloader?.totalBytes ?? 0
        try await Task.sleep(nanoseconds: UInt64(plan.fillSeconds * 1e9))
        let fillMs = max(1, systemMilliseconds() - fillFrom)
        report.fillBytesPerSecond = Double(received() - bytesFrom) * 1000 / fillMs
        report.fillDownloadBytesPerSecond = Double((await stats().downloader?.totalBytes ?? 0) - downloadedFrom) * 1000 / fillMs
        for s in plan.seeks {
            report.seeks.append(await window(at: s, askedAt: systemMilliseconds(), bufferTarget: plan.bufferTarget))
            try await Task.sleep(nanoseconds: UInt64(plan.watchSeconds * 1e9))
        }
        await stop()
        lock.withLock {
            if let s = stallStarted { stallSeconds += (systemMilliseconds() - s) / 1000; stallStarted = nil }
            report.stalls = stalls; report.stallSeconds = stallSeconds
        }
        return report
    }

    private var loops: [Task<Void, Never>] = []

    private func stop() async {
        let running = lock.withLock { let l = loops; loops = []; return l }
        running.forEach { $0.cancel() }
        for t in running { await t.value }
    }

    /// Jump to `seconds` (dropping the requests in flight) and time the window there.
    private func window(at seconds: Double, askedAt: Double, bufferTarget: Double) async -> PlaybackBench.Window {
        await stop()
        let indices: [Int] = lock.withLock {
            position = seconds; playing = false; target = bufferTarget; firstByteAt = nil
            if let s = stallStarted { stallSeconds += (systemMilliseconds() - s) / 1000; stallStarted = nil }
            for i in tracks.indices {
                let at = tracks[i].segments.lastIndex { $0.start <= seconds } ?? 0
                next[i] = at; buffered[i] = tracks[i].segments[at].start
            }
            return Array(tracks.indices)
        }
        await playback(seconds, 1)
        lock.withLock { loops = indices.map { i in Task { await self.loop(i) } } }
        var w = PlaybackBench.Window(position: seconds)
        let deadline = askedAt + plan.timeoutSeconds * 1000
        while systemMilliseconds() < deadline {
            let (first, ends) = lock.withLock { (firstByteAt, buffered) }
            let now = (systemMilliseconds() - askedAt) / 1000
            if w.firstByte == nil, let f = first { w.firstByte = (f - askedAt) / 1000 }
            let minEnd = ends.min() ?? 0
            if w.playable == nil, minEnd > seconds { w.playable = now; lock.withLock { playing = true } }
            if w.ready == nil, minEnd >= seconds + plan.readySeconds { w.ready = now }
            if w.ready != nil { break }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return w
    }

    /// One track: the next segment while the buffer is short of the target.
    private func loop(_ i: Int) async {
        while !Task.isCancelled {
            let job: (URL, ByteRange, Double, Bool)? = lock.withLock {
                let t = tracks[i]
                guard next[i] < t.segments.count, buffered[i] - position < target else { return nil }
                let s = t.segments[next[i]]
                return (t.media, s.range, s.start + s.duration, i == 0 && s.start <= position)
            }
            guard let (url, range, end, first) = job else {
                try? await Task.sleep(nanoseconds: 50_000_000)
                continue
            }
            do {
                _ = try await fetch(url, range) { at in if first { self.lock.withLock { if self.firstByteAt == nil { self.firstByteAt = at } } } }
                lock.withLock { buffered[i] = end; next[i] += 1 }
            } catch {
                if Task.isCancelled { return }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
    }

    /// The playhead: moves in real time while playing, stalls when a track runs dry, and is reported once a second.
    private func tick() async {
        var last = systemMilliseconds(), reported = last
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 50_000_000)
            let now = systemMilliseconds()
            let report: Double? = lock.withLock {
                let end = buffered.min() ?? 0
                if playing {
                    position = min(position + (now - last) / 1000, end)
                    if position >= end - 0.01, let t = tracks.first, next[0] < t.segments.count {
                        playing = false; stalls += 1; stallStarted = now
                    }
                } else if let s = stallStarted, end >= position + 1 {
                    stallSeconds += (now - s) / 1000; stallStarted = nil; playing = true
                }
                last = now
                guard now - reported >= 1000 else { return nil }
                reported = now
                return position
            }
            if let p = report { await playback(p, 1) }
        }
    }

    private func received() -> Int { lock.withLock { finishedBytes + live.values.reduce(0) { $0 + $1.count } } }

    /// One byte-range GET to the proxy; `firstByte` gets the time of the first body byte.
    @discardableResult
    func fetch(_ url: URL, _ range: ByteRange, firstByte: (@Sendable (Double) -> Void)? = nil) async throws -> Int {
        let recorder = ByteRecorder()
        let key = ObjectIdentifier(recorder)
        lock.withLock { live[key] = recorder }
        defer { lock.withLock { live[key] = nil; finishedBytes += recorder.count } }
        let watcher = firstByte.map { report in
            Task {
                while !Task.isCancelled {
                    if let at = recorder.firstByteAt { report(at); return }
                    try? await Task.sleep(nanoseconds: 5_000_000)
                }
            }
        }
        defer { watcher?.cancel() }
        _ = try await transport.fetch(TransportRequest(url: url, range: range, worker: 0), into: recorder)
        if let at = recorder.firstByteAt { firstByte?(at) }
        return recorder.count
    }
}
