import Foundation

// Ported from Bilibili-thread-ripper (MIT, © 2026 Bilibili-thread-ripper contributors),
// https://github.com/MrTangLuyao/Bilibili-thread-ripper — see THIRD-PARTY-NOTICES.md.
// Priming (`prime`) and audio first are derived from BiliFast (GPL-3.0, https://github.com/KaiC5504/BiliFast,
// ripper_session.dart and ripper_config.dart) — see THIRD_PARTY_NOTICES.md.

// Port of BTR src/idm-downloader.js as a Swift actor.
//
// A range is split into pieces (RangeCore.splitRange), pieces are spread over CDN nodes by
// measured speed (assignPrimaries), each piece runs through up to 3 rounds of candidates, a
// second copy ("hedge") starts only when the first is close to stalling, and a failed attempt
// that already received ≥32 KiB is resumed instead of restarted. Every network request holds a
// slot of a 3-class priority semaphore (urgent / startup / normal, with aging), and each slot
// maps to a worker index so per-worker transports open one TCP connection per slot.

/// Queue class. A class never waits behind a lower one.
public enum RequestPriority: Int, Comparable, Sendable, CaseIterable {
    /// AVPlayer is blocked on this request (or init/index metadata).
    case urgent = 0
    /// The first segments of a session.
    case startup = 1
    /// Prefetch.
    case normal = 2
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public struct DownloaderSettings: Sendable {
    /// Fixed thread count when `autoConcurrency` is off. BTR allows 4/8/16/32/64/128.
    public var concurrency = 8
    /// 自动线程数: follow `AutoConcurrency` (8 → 64).
    public var autoConcurrency = true
    public var minChunkBytes = 64 * 1024
    public var firstByteTimeoutMs = 5_500.0
    public var stallTimeoutMs = 4_000.0
    public var attemptTimeoutMs = 15_000.0
    public var hedgeDelayMs = 900.0
    /// Byte cap of the per-video memory (LRU range cache, cleared by `newVideo()`). BTR
    /// 2026.12.1.1 keeps up to 256 MB per video so seeking back is served from memory.
    public var cacheBytes = BTRSettings.defaultMemoryLimitBytes
    /// 音频加速: off → audio ranges are one piece on one connection, no startup race.
    public var audioAcceleration = true
    public var headers: [String: String] = defaultBilibiliHeaders
    /// BTR default: mainland.
    public var mode: CDNMode = .mainland
    public var customHosts: [String] = []
    public var hostConfig: CDNHostConfig = .builtIn
    /// BTR off (A/B baseline): see `Downloader.passthroughFetch`.
    public var passthrough = false
    public init() {}
}

public struct FetchResult: Sendable {
    public let data: Data
    /// Total file length from Content-Range, when known.
    public let total: Int?
    public let hosts: [String]
    public let pieceCount: Int
    public let fromCache: Bool
}

public struct DownloaderStats: Sendable {
    public var bytesPerSecond: Double
    public var totalBytes: Int
    public var activeRequests: Int
    public var queuedRequests: Int
    public var concurrencyLimit: Int
    public var autoReason: String
    /// Distinct TCP connections that carried data in the last 5 s.
    public var activeConnections: Int
    public var recentConnections: [ConnectionInfo]
    public var nodes: [CDNNodeStatus]
    public var cacheBytes: Int
    public var cacheHits: Int
    public var hedges: Int
    public var retries: Int
    /// Bytes received by attempts that did not deliver (lost hedge races, failures).
    public var wastedBytes: Int = 0
    /// Transfers that had to open a new connection (TCP + TLS) instead of reusing one, since the downloader began.
    public var connectionsOpened: Int = 0
    /// Distinct connections (local port and remote) that delivered data, since the downloader began.
    public var distinctConnections: Int = 0
}

public actor Downloader {
    // BTR constants.
    public static let pieceRounds = 3
    public static let pieceRetryWindowMs = 25_000.0
    public static let resumeMinBytes = 32 * 1024
    public static let hedgeSlackMs = 1_500.0
    public static let hedgePace = 0.6
    public static let hedgeFaster = 1.5
    public static let queueAgingPerMs = 20.0 / 900.0
    public static let speedSampleMinBytes = 48 * 1024
    /// BiliTV: audio ranges up to this size are fetched as one piece.
    public static let audioWholeBytes = 256 * 1024
    /// BiliTV: added to an audio range's queue priority (a player read / a prefetch). 100 outweighs a video piece's
    /// rank, a deadline's +12 and several seconds of aging.
    static let audioReadBoost = 100.0
    static let audioPrefetchBoost = 5.0
    static func roundPauseMs(_ round: Int) -> Double { min(2_000, 500 * pow(2, Double(round - 1))) }

    public nonisolated let transport: RangeTransport
    public private(set) var settings: DownloaderSettings
    let clock: MillisecondClock
    public let auto: AutoConcurrency
    let cache: RangeCache
    public let bans: BanList
    private var resolvers: [String: CDNResolver] = [:]
    private var audioIDs = Set<String>()
    /// BiliTV: node speeds kept across videos and launches (nil: every video starts blind, as BTR).
    let memory: NodeMemory?

    public init(transport: RangeTransport = URLSessionTransport(strategy: .perWorker), settings: DownloaderSettings = .init(),
                clock: @escaping MillisecondClock = systemMilliseconds, memory: NodeMemory? = nil) {
        self.transport = transport
        self.settings = settings
        self.clock = clock
        self.auto = AutoConcurrency(now: clock)
        self.bans = BanList(now: clock)
        self.cache = RangeCache(limitBytes: settings.cacheBytes)
        self.limit = settings.autoConcurrency ? auto.threads : settings.concurrency
        self.memory = memory
        self.ttfbMs = memory?.typicalFirstByteMs() ?? 0
    }

    /// Build from the user-facing settings.
    public init(settings: BTRSettings, transport: RangeTransport = URLSessionTransport(strategy: .perWorker),
                clock: @escaping MillisecondClock = systemMilliseconds, memory: NodeMemory? = nil) {
        self.init(transport: transport, settings: settings.downloaderSettings, clock: clock, memory: memory)
    }

    // MARK: Resources

    /// Register a representation under an id (e.g. "v-30120" / "a-30280").
    /// `isAudio` lets 音频加速 = off fetch this track without multi-threading.
    public func register(id: String, source: MediaSource, isAudio: Bool = false) {
        if isAudio { audioIDs.insert(id) } else { audioIDs.remove(id) }
        let memory = self.memory
        resolvers[id] = CDNResolver(source: source, mode: settings.mode, customHosts: settings.customHosts,
                                    hosts: settings.hostConfig, bans: bans, now: clock,
                                    priors: { memory?.prior(host: $0)?.bytesPerSecond ?? 0 })
    }

    /// Drop cached bytes down to `bytes` (least recently used first), e.g. on a memory warning.
    public func trimCache(toBytes bytes: Int = 0) {
        let keep = cache.limit
        cache.limit = max(0, bytes)
        cache.limit = keep
    }

    public var cacheSize: Int { cache.size }

    /// BiliTV: playback ended. Stops what is still downloading (prefetches past the playhead went on
    /// after the player closed) and gives the video's memory back: without this, up to `cacheBytes`
    /// of the last video stayed held until the next one started.
    public func endVideo() {
        prefetchQueue.removeAll()
        windows.removeAll()
        for d in Array(inflight.values) { cancel(d) }
        cache.clear()
        memory?.saveIfDue(force: true)
    }

    /// A new video: ban list, cache and resolvers start over; auto concurrency opens a session.
    public func newVideo() {
        bans.reset()
        cache.clear()
        resolvers.removeAll()
        audioIDs.removeAll()
        prefetchQueue.removeAll()
        windows.removeAll()
        // BiliTV: the last video's downloads would only hold connections the new one needs.
        for d in Array(inflight.values) { cancel(d) }
        if let memory {
            memory.saveIfDue(force: true)
            memory.refreshNetwork()
            if ttfbMs == 0 { ttfbMs = memory.typicalFirstByteMs() }
        }
        newSession()
    }

    /// New playback session (start or seek outside the buffer).
    public func newSession() {
        prefetchQueue.removeAll() // a jump: queued ranges belong to the old position
        if settings.autoConcurrency { auto.newSession(); applyLimit() }
    }

    /// Apply user-facing settings at runtime (keeps timeouts and headers).
    public func apply(_ s: BTRSettings) { update { s.apply(to: &$0) } }

    public func update(_ mutate: (inout DownloaderSettings) -> Void) {
        mutate(&settings)
        cache.limit = settings.cacheBytes
        for r in resolvers.values { r.mode = settings.mode; r.customHosts = settings.customHosts }
        applyLimit()
    }

    /// The player stalled.
    public func reportStall() { if settings.autoConcurrency { auto.stall(); applyLimit() } }
    /// Seconds buffered ahead of the playhead.
    public func reportBuffer(ahead: Double, playing: Bool) {
        if settings.autoConcurrency { auto.buffer(ahead: ahead, playing: playing); applyLimit() }
    }

    func resolver(_ id: String) throws -> CDNResolver {
        guard let r = resolvers[id] else { throw TransferFailure(.invalid, "unknown resource \(id)") }
        return r
    }

    public func nodeStatus(id: String) -> [CDNNodeStatus] { resolvers[id]?.status() ?? [] }

    // MARK: Semaphore (3-class priority queue with aging and deadline urgency)

    struct Waiter {
        let id: Int
        var queueClass: RequestPriority
        var priority: Double
        var deadline: Double?
        let queuedAt: Double
        let group: String?
        let continuation: CheckedContinuation<Int, Error>
    }

    private(set) var limit: Int
    private var active = 0
    private var busyWorkers = Set<Int>()
    private var waiters: [Waiter] = []
    private var waiterSeq = 0
    private var groupClass: [String: RequestPriority] = [:]
    private var groupDeadline: [String: Double] = [:]
    func deadline(group: String?) -> Double? { group.flatMap { groupDeadline[$0] } }

    private func applyLimit() {
        limit = max(1, min(512, settings.autoConcurrency ? auto.threads : settings.concurrency))
        drain()
    }

    private func urgency(_ deadline: Double?, _ t: Double) -> Double {
        guard let deadline else { return 0 }
        let remaining = deadline - t
        if remaining <= 0 { return 12 }
        if remaining <= 750 { return 9 }
        if remaining <= 2000 { return 6 }
        return 0
    }

    private func drain() {
        defer { if settings.autoConcurrency { auto.demand(active: active, limit: limit, queued: waiters.count) } }
        guard active < limit, !waiters.isEmpty else { return }
        let t = clock()
        func rank(_ w: Waiter) -> Double {
            let ages = w.queueClass == .normal && w.deadline != nil
            return w.priority + urgency(w.deadline, t) + (ages ? (t - w.queuedAt) * Self.queueAgingPerMs : 0)
        }
        while active < limit, !waiters.isEmpty {
            var best = 0
            for i in 1..<waiters.count {
                let a = waiters[i], b = waiters[best]
                if a.queueClass != b.queueClass { if a.queueClass < b.queueClass { best = i }; continue }
                let ra = rank(a), rb = rank(b)
                if ra != rb { if ra > rb { best = i }; continue }
                if a.id < b.id { best = i }
            }
            let w = waiters.remove(at: best)
            w.continuation.resume(returning: takeWorker())
        }
    }

    private func takeWorker() -> Int {
        active += 1
        var id = 0
        while busyWorkers.contains(id) { id += 1 }
        busyWorkers.insert(id)
        return id
    }

    func acquire(_ queueClass: RequestPriority, priority: Double, deadline: Double?, group: String?) async throws -> Int {
        try Task.checkCancellation()
        // A download's group class (raised by `promote`, lowered by `demote`) wins over the one it started with, and
        // its rank moves with it.
        let cls = group.flatMap { groupClass[$0] } ?? queueClass
        let rank = priority + Self.basePriority(cls, audio: isAudio(group)) - Self.basePriority(queueClass, audio: isAudio(group))
        if active < limit && waiters.isEmpty {
            let w = takeWorker()
            if settings.autoConcurrency { auto.demand(active: active, limit: limit, queued: 0) }
            return w
        }
        waiterSeq += 1
        let id = waiterSeq
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Int, Error>) in
                waiters.append(Waiter(id: id, queueClass: cls, priority: rank, deadline: deadline,
                                      queuedAt: clock(), group: group, continuation: c))
                drain()
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    private func cancelWaiter(_ id: Int) {
        guard let i = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: i).continuation.resume(throwing: TransferFailure(.cancelled, "queue cancelled"))
    }

    func release(_ worker: Int) {
        guard busyWorkers.remove(worker) != nil else { return }
        active = max(0, active - 1)
        drain()
    }

    /// Raise every queued and future request of `group` to at least `to` (a prefetch that
    /// AVPlayer is now waiting on becomes urgent).
    public func promote(group: String, to cls: RequestPriority, deadline: Double? = nil) {
        groupClass[group] = min(cls, groupClass[group] ?? cls)
        // BiliTV: someone now waits on this range, so its running pieces get a deadline too.
        // A prefetch has none, and without one a straggler piece on a slow node was never
        // hedged — AVPlayer then waited 14 s for a segment while later ones were done.
        if cls < .normal {
            let d = deadline ?? clock() + 3_000
            groupDeadline[group] = min(d, groupDeadline[group] ?? d)
        }
        let audio = isAudio(group)
        for i in waiters.indices where waiters[i].group == group && cls < waiters[i].queueClass {
            waiters[i].priority += Self.basePriority(cls, audio: audio) - Self.basePriority(waiters[i].queueClass, audio: audio)
            waiters[i].queueClass = cls
            if let d = groupDeadline[group], d.isFinite { waiters[i].deadline = d }
        }
        drain()
    }

    /// BiliTV: nobody waits on this download any more; it goes on as prefetch, behind every player read.
    func demote(group: String) {
        groupClass[group] = .normal
        groupDeadline[group] = .infinity
        let audio = isAudio(group)
        for i in waiters.indices where waiters[i].group == group {
            waiters[i].priority += Self.basePriority(.normal, audio: audio) - Self.basePriority(waiters[i].queueClass, audio: audio)
            waiters[i].queueClass = .normal
            waiters[i].deadline = nil
        }
    }

    /// A range's queue rank before its piece index: by class, and audio first within a class (BiliTV, after BiliFast
    /// `audioFirst`): its segments are a few hundred KiB, and at Dolby Vision bitrates an audio read queued behind
    /// video pieces runs the audio buffer dry.
    static func basePriority(_ cls: RequestPriority, audio: Bool) -> Double {
        (cls == .urgent ? 100 : cls == .startup ? 120 : 50) + (audio ? (cls == .normal ? audioPrefetchBoost : audioReadBoost) : 0)
    }

    /// Whether a queue group ("id|range") downloads an audio file.
    private func isAudio(_ group: String?) -> Bool {
        guard let group, let bar = group.firstIndex(of: "|") else { return false }
        return audioIDs.contains(String(group[..<bar]))
    }

    // MARK: Metering & stats

    private var connectionBps: Double = 0
    private var pieceMs: Double = 0
    /// BiliTV: smoothed time to first byte. On a congested link it includes queueing, so a
    /// hedge fired before ~2× this just duplicates a request that is about to deliver.
    private var ttfbMs: Double = 0
    private var hedgesInFlight = 0
    private var finishedBytes = 0
    private var liveRecorders: [ObjectIdentifier: ByteRecorder] = [:]
    private var speedSamples: [(t: Double, bytes: Int)] = []
    private var connectionsSeen: [String: (info: ConnectionInfo, at: Double)] = [:]
    private var cacheHits = 0, hedges = 0, retries = 0, wastedBytes = 0
    private var connectionsOpened = 0
    private var allConnections = Set<String>()

    /// Counts the connection a finished transfer used.
    private func note(_ connection: ConnectionInfo?) {
        guard let c = connection else { return }
        connectionsSeen[c.key] = (c, clock())
        if !c.reused { connectionsOpened += 1 }
        allConnections.insert(c.key)
    }

    private func recordMeter(bytes: Int, elapsedMs: Double) {
        guard bytes >= Self.speedSampleMinBytes, elapsedMs > 0 else { return }
        let bps = Double(bytes) * 1000 / elapsedMs
        connectionBps = connectionBps > 0 ? connectionBps * 0.7 + bps * 0.3 : bps
        pieceMs = pieceMs > 0 ? pieceMs * 0.7 + elapsedMs * 0.3 : elapsedMs
    }

    /// A sub-chunk should keep its connection busy for a good part of a second; 64 KiB floor
    /// while speed is unknown, ≤1 MiB, and at least one piece per node.
    func adaptiveMinChunk(rangeLength: Int, pieceLimit: Int, hostCount: Int) -> Int {
        guard connectionBps > 0 else { return settings.minChunkBytes }
        let target = Int(connectionBps * 0.6 / 65536) * 65536
        let spread = Int((Double(rangeLength) / Double(max(1, min(max(4, hostCount), pieceLimit)))).rounded(.up))
        return max(settings.minChunkBytes, min(1024 * 1024, target, spread))
    }

    func hedgeDelayMs(startup: Bool, hasDeadline: Bool) -> Double {
        let measured = pieceMs > 0 ? max(250, min(settings.hedgeDelayMs, (pieceMs * 1.5).rounded())) : settings.hedgeDelayMs
        let btr = startup ? min(hasDeadline ? 200 : 250, measured) : measured
        // BiliTV: never earlier than 2× the observed first-byte time (capped at 3 s). BTR's
        // 200 ms startup delay hedged every piece on the Apple TV, where TTFB is 0.4–0.9 s.
        return max(btr, min(3_000, ttfbMs * 2))
    }

    /// BiliTV: at most `limit / 8` (≥ 1) hedge copies at a time. A hedge only helps when one
    /// node is slow; on a bandwidth-bound link every copy halves someone else's share.
    func claimHedge(force: Bool = false) -> Bool {
        guard force || hedgesInFlight < max(1, limit / 8) else { return false }
        hedgesInFlight += 1
        hedges += 1
        return true
    }
    func releaseHedge() { hedgesInFlight = max(0, hedgesInFlight - 1) }

    public func stats() -> DownloaderStats {
        let t = clock()
        let live = liveRecorders.values.reduce(0) { $0 + $1.count }
        let total = finishedBytes + live
        speedSamples.append((t, total))
        // Keep the newest sample older than 3 s as the base, so callers polling less often
        // than every 3 s still get a rate (they used to always see 0).
        while speedSamples.count > 2 && t - speedSamples[1].t > 3_000 { speedSamples.removeFirst() }
        var bps = 0.0
        if let first = speedSamples.first, t - first.t > 200 { bps = Double(total - first.bytes) * 1000 / (t - first.t) }
        connectionsSeen = connectionsSeen.filter { t - $0.value.at < 5_000 }
        var byHost: [String: CDNNodeStatus] = [:]
        for r in resolvers.values {
            for s in r.status() {
                if let old = byHost[s.host], old.bytesPerSecond >= s.bytesPerSecond, old.state != .untested { continue }
                byHost[s.host] = s
            }
        }
        return DownloaderStats(
            bytesPerSecond: bps, totalBytes: total, activeRequests: active, queuedRequests: waiters.count,
            concurrencyLimit: limit, autoReason: settings.autoConcurrency ? auto.reason : "手动",
            activeConnections: connectionsSeen.count + 0,
            recentConnections: connectionsSeen.values.map(\.info).sorted { ($0.localPort ?? 0) < ($1.localPort ?? 0) },
            nodes: byHost.values.sorted { $0.host < $1.host }, cacheBytes: cache.size, cacheHits: cacheHits,
            hedges: hedges, retries: retries, wastedBytes: wastedBytes,
            connectionsOpened: connectionsOpened, distinctConnections: allConnections.count)
    }

    // MARK: One attempt

    struct AttemptError: Error { let failure: TransferFailure; let partial: Data }

    final class TimeoutReason: @unchecked Sendable {
        private let lock = NSLock(); private var _value: String?
        var value: String? { lock.lock(); defer { lock.unlock() }; return _value }
        func set(_ v: String) { lock.lock(); if _value == nil { _value = v }; lock.unlock() }
    }

    /// Acquire a slot, ask `begin()` what is already held (resume base), fetch the rest with
    /// first-byte / stall / total timeouts. Returns the whole piece (base + new bytes).
    func attempt(piece: ByteRange, url: URL, resolverID: String, queueClass: RequestPriority, priority: Double,
                 deadline: Double?, group: String?, begin: @Sendable (ByteRecorder) -> Data,
                 total outTotal: TotalBox) async throws -> Data {
        let worker: Int
        // The group's current deadline: raised by a join; infinite once nobody waits, which the queue treats as none.
        let due = self.deadline(group: group) ?? deadline
        do { worker = try await acquire(queueClass, priority: priority, deadline: due?.isFinite == true ? due : nil, group: group) }
        catch { throw AttemptError(failure: TransferFailure(.cancelled, "queue"), partial: Data()) }
        defer { release(worker) }
        let recorder = ByteRecorder(clock: clock)
        let base = begin(recorder)
        let ask = ByteRange(start: piece.start + base.count, end: piece.end)
        let resolver = try self.resolver(resolverID)
        let key = ObjectIdentifier(recorder)
        liveRecorders[key] = recorder
        let startedAt = clock()
        let request = TransportRequest(url: url, range: ask, worker: worker, headers: settings.headers)
        let transport = self.transport
        let fetch = Task { try await transport.fetch(request, into: recorder) }
        let reason = TimeoutReason()
        let (fb, st, tot, clock) = (settings.firstByteTimeoutMs, settings.stallTimeoutMs, settings.attemptTimeoutMs, self.clock)
        let watchdog = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000)
                let t = clock()
                if recorder.count == 0 && t - startedAt > fb { reason.set("CDN 首字节超时") }
                else if recorder.count > 0 && t - recorder.lastProgressAt > st { reason.set("CDN 子块停止传输") }
                else if t - startedAt > tot { reason.set("CDN 子块总耗时超限") }
                if reason.value != nil { fetch.cancel(); return }
            }
        }
        defer {
            watchdog.cancel()
            liveRecorders[key] = nil
            finishedBytes += recorder.count
        }
        do {
            let response = try await withTaskCancellationHandler { try await fetch.value } onCancel: { fetch.cancel() }
            let body = recorder.data()
            guard body.count == ask.length else {
                throw TransferFailure(.invalid, "子块长度不符：\(body.count)/\(ask.length)")
            }
            let elapsed = max(1, clock() - startedAt)
            recordMeter(bytes: body.count, elapsedMs: elapsed)
            let firstByte = recorder.firstByteAt.map { max(0, $0 - startedAt) }
            if let v = firstByte { ttfbMs = ttfbMs > 0 ? ttfbMs * 0.8 + v * 0.2 : v }
            let measured = body.count >= Self.speedSampleMinBytes
            resolver.success(url, bps: measured ? Double(body.count) * 1000 / elapsed : 0)
            if let memory {
                memory.record(host: CDN.host(of: url), bps: measured ? resolver.speed(url) : nil, firstByteMs: firstByte)
                memory.saveIfDue()
            }
            note(response.connection)
            if let t = response.contentRange.total { outTotal.set(t) }
            if settings.autoConcurrency { auto.activity() }
            return base.isEmpty ? body : base + body
        } catch {
            var failure = (error as? TransferFailure) ?? TransferFailure(.network, "\(error)")
            if let r = reason.value { failure = TransferFailure(.timeout, r) }
            else if Task.isCancelled { failure = TransferFailure(.cancelled, "cancelled") }
            let got = recorder.count
            wastedBytes += got
            if failure.isCancelled && got >= Self.speedSampleMinBytes {
                resolver.sample(url, bps: Double(got) * 1000 / max(1, clock() - startedAt))
            }
            // BiliTV: a remembered node that fails with nothing sent, without having delivered in this video, is
            // remembered slower (a node that delivered and then times out is more likely queued than dead).
            if let memory, !failure.isCancelled, got == 0, !(400..<500).contains(failure.status ?? 0), !resolver.hasDelivered(url) {
                memory.recordFailure(host: CDN.host(of: url))
            }
            resolver.failure(url, error: failure, receivedBytes: got)
            if settings.autoConcurrency {
                if failure.status == 412 || failure.status == 429 { auto.pushback(status: failure.status!); applyLimit() }
                else if failure.kind == .timeout && got == 0 { auto.slow(); applyLimit() }
            }
            throw AttemptError(failure: failure, partial: base + recorder.data())
        }
    }

    final class TotalBox: @unchecked Sendable {
        private let lock = NSLock(); private var values: [Int] = []
        func set(_ v: Int) { lock.lock(); values.append(v); lock.unlock() }
        var all: [Int] { lock.lock(); defer { lock.unlock() }; return values }
    }

    // MARK: One piece (rounds × candidate pairs, hedging, resume)

    /// Bounded early-hedge budget per range (BTR createEarlyHedge).
    final class EarlyHedge: @unchecked Sendable {
        private let lock = NSLock()
        private var stale: Int
        init(limit: Int) { stale = max(1, limit) }
        func claimStale() -> Bool { lock.lock(); defer { lock.unlock() }; if stale <= 0 { return false }; stale -= 1; return true }
    }

    /// Shared by the first copy and its hedge.
    final class RaceState: @unchecked Sendable {
        private let lock = NSLock()
        var firstRecorder: ByteRecorder?
        var firstBase = Data()
        var firstStartedAt: Double?
        var firstFailed = false
        var seenBytes = 0
        var seenAt: Double = 0
        func with<T>(_ body: (RaceState) -> T) -> T { lock.lock(); defer { lock.unlock() }; return body(self) }
    }

    final class Prefix: @unchecked Sendable {
        private let lock = NSLock(); private var _data = Data()
        var data: Data { lock.lock(); defer { lock.unlock() }; return _data }
        func keep(_ d: Data, pieceLength: Int) { lock.lock(); if d.count > _data.count && d.count < pieceLength { _data = d }; lock.unlock() }
    }

    func pieceCandidates(pieceIndex: Int, resolver: CDNResolver, preferred: [URL], round: Int) -> [URL] {
        let off = preferred.isEmpty ? 0 : round % preferred.count
        let rotated = Array(preferred[off...] + preferred[..<off])
        let rescue = resolver.rescueCandidates().filter { !rotated.contains($0) }
        let rest = (Array(rotated.dropFirst()) + rescue).sorted { resolver.speed($0) > resolver.speed($1) }
        var candidates = rotated.isEmpty ? rest : [rotated[0]] + rest
        for url in resolver.ordered(pieceIndex: pieceIndex) where !candidates.contains(url) { candidates.append(url) }
        return candidates
    }

    /// BTR hedgeDue: should the second copy start now?
    nonisolated static func hedgeDue(state: RaceState, delayMs: Double, deadline: Double?, copyBps: Double,
                                     connectionBps: Double, pieceLength: Int, now: Double, rescue: EarlyHedge?) -> Bool {
        state.with { s in
            guard let started = s.firstStartedAt, let rec = s.firstRecorder else { return false }
            let ran = now - started
            let got = rec.count
            if got != s.seenBytes { s.seenBytes = got; s.seenAt = now }
            if ran < delayMs { return false }
            // No data yet, or nothing new for a whole delay: close to stalling.
            if got == 0 || now - s.seenAt >= delayMs { return true }
            guard let deadline else { return false } // no deadline: only stalls warrant a copy
            let rate = Double(got) * 1000 / ran
            let remaining = Double(max(0, pieceLength - s.firstBase.count - got))
            let finish = now + remaining * 1000 / rate
            if finish <= deadline - hedgeSlackMs { return false }
            if copyBps > rate * hedgeFaster { return true }
            if !(connectionBps > 0) || rate < connectionBps * hedgePace { return true }
            if !(copyBps > 0) { return true }
            return finish > deadline && (rescue?.claimStale() ?? false)
        }
    }

    enum Outcome: Sendable { case won(Data), lost(AttemptError?), skipped }

    func downloadPiece(_ piece: RangePiece, resolverID: String, preferred: [URL], queueClass: RequestPriority,
                       priority: Double, deadline: Double?, group: String?, earlyHedge: EarlyHedge?,
                       total: TotalBox) async throws -> (Data, URL) {
        let resolver = try self.resolver(resolverID)
        let startedAt = clock()
        let prefix = Prefix()
        var lastError: TransferFailure?
        for round in 0..<Self.pieceRounds {
            if round > 0 {
                if clock() - startedAt > Self.pieceRetryWindowMs { break }
                retries += 1
                try await Task.sleep(nanoseconds: UInt64(Self.roundPauseMs(round) * 1e6))
            }
            let candidates = pieceCandidates(pieceIndex: piece.index, resolver: resolver, preferred: preferred, round: round)
            let maxTries = min(8, candidates.count)
            var tried = Set<URL>()
            while tried.count < maxTries {
                try Task.checkCancellation()
                let untried = candidates.filter { !tried.contains($0) }
                let open = untried.filter(resolver.allows)
                let pair = Array((open.isEmpty ? untried : open).prefix(2))
                guard let first = pair.first else { break }
                pair.forEach { tried.insert($0) }
                // BiliTV: prefetch only (nobody waits on it): a banned node on probation runs alongside the first copy.
                let prefetch = (group.flatMap { groupClass[$0] } ?? queueClass) == .normal
                let trial = prefetch && round == 0 && tried.count <= 2 ? resolver.probationCandidate() : nil
                do {
                    let data = try await race(piece: piece, first: first, hedge: trial ?? (pair.count > 1 ? pair[1] : nil),
                                              hedgeAtOnce: trial != nil, resolverID: resolverID,
                                              queueClass: queueClass, priority: priority, deadline: deadline, group: group,
                                              prefix: prefix, earlyHedge: earlyHedge, total: total)
                    if settings.autoConcurrency { auto.delivered(piece.length); applyLimit() }
                    return data
                } catch let e as AttemptError {
                    lastError = e.failure
                    if Task.isCancelled { throw TransferFailure(.cancelled, "cancelled") }
                }
            }
        }
        throw lastError ?? TransferFailure(.network, "没有可用 CDN")
    }

    private func race(piece: RangePiece, first: URL, hedge: URL?, hedgeAtOnce: Bool = false, resolverID: String, queueClass: RequestPriority,
                      priority: Double, deadline: Double?, group: String?, prefix: Prefix, earlyHedge: EarlyHedge?,
                      total: TotalBox) async throws -> (Data, URL) {
        let state = RaceState()
        let pieceLength = piece.length
        let delay = hedgeDelayMs(startup: queueClass <= .startup, hasDeadline: deadline != nil)
        let connBps = connectionBps
        let resolver = try self.resolver(resolverID)
        let copyBps = hedge.map { resolver.speed($0) } ?? 0
        let clock = self.clock
        let resumeMin = Self.resumeMinBytes

        return try await withThrowingTaskGroup(of: (Int, Outcome).self) { group_ in
            group_.addTask {
                do {
                    let d = try await self.attempt(
                        piece: piece.range, url: first, resolverID: resolverID, queueClass: queueClass, priority: priority,
                        deadline: deadline, group: group, begin: { rec in
                            let held = prefix.data
                            let base = held.count >= resumeMin ? held : Data()
                            state.with { s in s.firstRecorder = rec; s.firstBase = base; s.firstStartedAt = clock(); s.seenAt = clock() }
                            return base
                        }, total: total)
                    return (0, .won(d))
                } catch let e as AttemptError {
                    prefix.keep(e.partial, pieceLength: pieceLength)
                    state.with { $0.firstFailed = true }
                    return (0, .lost(e))
                } catch { state.with { $0.firstFailed = true }; return (0, .lost(nil)) }
            }
            if let hedge {
                group_.addTask {
                    // Wait until the first copy is close to stalling (or failed).
                    while !hedgeAtOnce {
                        if Task.isCancelled { return (1, .skipped) }
                        try? await Task.sleep(nanoseconds: 50_000_000)
                        if state.with({ $0.firstFailed }) { break }
                        // The group's current deadline wins: raised by a join, infinite once nobody waits.
                        let due = await self.deadline(group: group) ?? deadline
                        if Self.hedgeDue(state: state, delayMs: delay, deadline: due, copyBps: copyBps, connectionBps: connBps,
                                         pieceLength: pieceLength, now: clock(), rescue: earlyHedge) { break }
                    }
                    if Task.isCancelled { return (1, .skipped) }
                    // Wait for a hedge slot; give up on hedging once the first copy is done.
                    // (A first copy that failed outright is replaced at once, budget or not.)
                    while !(await self.claimHedge(force: hedgeAtOnce || state.with { $0.firstFailed })) {
                        if Task.isCancelled { return (1, .skipped) }
                        try? await Task.sleep(nanoseconds: 100_000_000)
                    }
                    defer { Task { await self.releaseHedge() } }
                    do {
                        let d = try await self.attempt(
                            piece: piece.range, url: hedge, resolverID: resolverID, queueClass: queueClass, priority: priority + 20,
                            deadline: deadline, group: group, begin: { _ in
                                var base = prefix.data
                                if base.count < resumeMin { base = Data() }
                                let live: Data = state.with { s in s.firstRecorder.map { s.firstBase + $0.data() } ?? Data() }
                                if live.count >= resumeMin && live.count > base.count { base = live }
                                return base.count >= pieceLength ? Data() : base
                            }, total: total)
                        return (1, .won(d))
                    } catch let e as AttemptError {
                        prefix.keep(e.partial, pieceLength: pieceLength)
                        return (1, .lost(e))
                    } catch { return (1, .lost(nil)) }
                }
            }
            var lastError: AttemptError?
            for try await (index, outcome) in group_ {
                switch outcome {
                case let .won(d):
                    group_.cancelAll()
                    return (d, index == 0 ? first : hedge!)
                case let .lost(e): if let e { lastError = e }
                case .skipped: break
                }
            }
            throw lastError ?? AttemptError(failure: TransferFailure(.network, "no attempt"), partial: Data())
        }
    }


    // MARK: Piece assignment

    private var assignTurn = 0
    private var trialWaited: [String: Int] = [:]
    private var trialCursor: [String: Int] = [:]

    /// Spread `count` pieces over `urls` weighted by measured speed (BTR assignPrimaries).
    func assignPrimaries(_ urlsIn: [URL], resolverID: String, resolver: CDNResolver, count countIn: Int) -> [URL] {
        guard !urlsIn.isEmpty, countIn > 0 else { return [] }
        if urlsIn.count == 1 { return Array(repeating: urlsIn[0], count: countIn) }
        var urls = urlsIn, count = countIn
        let turn = assignTurn
        assignTurn = (assignTurn + 1) % 4096
        var known = urls.map { max(0, resolver.speed($0)) }
        if !known.contains(where: { $0 > 0 }) { return (0..<count).map { urls[($0 + turn) % urls.count] } }
        let top = known.max()!
        let eligible = urls.indices.filter { known[$0] == 0 || known[$0] >= top / 12 }.map { urls[$0] }
        if !eligible.isEmpty && eligible.count < urls.count { urls = eligible; known = urls.map { max(0, resolver.speed($0)) } }
        let unknown = urls.indices.filter { known[$0] == 0 }.map { urls[$0] }
        var trials = min(unknown.count * 2, count / 4)
        if trials == 0 && !unknown.isEmpty && count >= 2 {
            trialWaited[resolverID, default: 0] += 1
            if trialWaited[resolverID]! >= 4 { trials = 1 }
        }
        if trials > 0 { trialWaited[resolverID] = 0 }
        if !unknown.isEmpty {
            urls = urls.indices.filter { known[$0] > 0 }.map { urls[$0] }
            known = urls.map { max(0, resolver.speed($0)) }
            count -= trials
        }
        let weights = known.map { max($0, top * 0.05) }
        let totalWeight = weights.reduce(0, +)
        var credit = Array(repeating: 0.0, count: urls.count)
        let order = urls.indices.map { ($0 + turn) % urls.count }
        var primaries: [URL] = []
        for _ in 0..<max(0, count) {
            var best = order[0]
            for i in order { credit[i] += weights[i]; if credit[i] > credit[best] { best = i } }
            credit[best] -= totalWeight
            primaries.append(urls[best])
        }
        let cursor = trialCursor[resolverID, default: 0]
        for i in 0..<trials { primaries.append(unknown[(i + cursor) % unknown.count]) }
        trialCursor[resolverID] = (cursor + trials) % 4096
        return primaries
    }

    // MARK: Ranges

    /// BiliTV: in-order bytes of one in-flight download, fanned out to every caller. A caller
    /// that joins late (AVPlayer asking for a segment that is being prefetched, or re-asking
    /// after it dropped a connection) gets what has already arrived at once, then each piece
    /// as it lands — it used to get nothing until the whole range was done.
    final class Broadcast: @unchecked Sendable {
        typealias Chunk = (offset: Int, data: Data, total: Int?)
        private let lock = NSLock()
        private var prefix = Data()
        private var total: Int?
        private var finished = false
        private var subscribers: [Int: AsyncStream<Chunk>.Continuation] = [:]
        private var nextID = 0

        func subscribe() -> AsyncStream<Chunk> {
            AsyncStream { c in
                lock.lock(); defer { lock.unlock() }
                if !prefix.isEmpty { c.yield((0, prefix, total)) }
                if finished { c.finish(); return }
                let id = nextID; nextID += 1
                subscribers[id] = c
                c.onTermination = { [weak self] _ in self?.drop(id) }
            }
        }
        private func drop(_ id: Int) { lock.lock(); subscribers[id] = nil; lock.unlock() }
        func publish(offset: Int, data: Data, total: Int?) {
            lock.lock(); defer { lock.unlock() }
            guard !finished, offset == prefix.count else { return }
            prefix.append(data)
            if let total { self.total = total }
            for c in subscribers.values { c.yield((offset, data, total ?? self.total)) }
        }
        func finish() {
            lock.lock(); let subs = subscribers.values; subscribers.removeAll(); finished = true; lock.unlock()
            subs.forEach { $0.finish() }
        }
    }

    /// BiliTV: one download in flight, shared by everyone who asked for its range.
    final class Inflight: @unchecked Sendable {
        let id: String
        let range: ByteRange
        /// Its queue group.
        let key: String
        let broadcast = Broadcast()
        var task: Task<FetchResult, Error>!
        /// Player reads following it (actor-isolated); prefetch and prime do not count.
        var readers = 0
        init(id: String, range: ByteRange, key: String) { self.id = id; self.range = range; self.key = key }
    }
    private var inflight: [String: Inflight] = [:]
    /// BiliTV: per resource, what playback needs as of its latest segment request (`retarget`).
    private var windows: [String: ByteRange] = [:]

    /// Cached bytes, if fully held.
    public func cached(id: String, range: ByteRange) -> FetchResult? {
        guard let r = resolvers[id], let hit = cache.get(r.source.fileKey, start: range.start, end: range.end) else { return nil }
        cacheHits += 1
        return FetchResult(data: hit.bytes, total: hit.total, hosts: [], pieceCount: 0, fromCache: true)
    }

    /// Download `range` of resource `id`. Identical concurrent requests share one download
    /// (a later, more urgent caller promotes it). `onPiece` receives the bytes in order as
    /// pieces complete (offset relative to `range.start`) — use it to stream to the player.
    /// A caller that is cancelled leaves at once (see `leave`).
    public func fetch(id: String, range: ByteRange, priority: RequestPriority, deadline: Double? = nil,
                      onPiece: (@Sendable (_ offset: Int, _ data: Data, _ total: Int?) async -> Void)? = nil) async throws -> FetchResult {
        try await fetch(id: id, range: range, priority: priority, deadline: deadline, reader: true, onPiece: onPiece)
    }

    /// `reader`: the caller waits for the bytes (a player read); prefetch is not a reader.
    func fetch(id: String, range: ByteRange, priority: RequestPriority, deadline: Double?, reader: Bool,
               onPiece: (@Sendable (Int, Data, Int?) async -> Void)?) async throws -> FetchResult {
        if settings.passthrough { return try await passthroughFetch(id: id, range: range, onPiece: onPiece) }
        if let hit = cached(id: id, range: range) {
            if priority != .normal { BTRLog.log("fetch \(id) \(range) \(priority) cache") }
            await onPiece?(0, hit.data, hit.total)
            return hit
        }
        let key = "\(id)|\(range)"
        let entry: Inflight, slice: ByteRange?
        if let existing = inflight[key] {
            if priority != .normal { BTRLog.log("fetch \(id) \(range) \(priority) join") }
            promote(group: key, to: priority, deadline: deadline)
            entry = existing; slice = nil
        } else if let existing = inflight.values.first(where: { $0.id == id && $0.range.contains(range) }) {
            // BiliTV: a range inside one already downloading (AVPlayer re-asking for the rest of a
            // segment after dropping a slow connection) joins it instead of fetching the bytes twice.
            if priority != .normal { BTRLog.log("fetch \(id) \(range) \(priority) join-within \(existing.range)") }
            promote(group: existing.key, to: priority, deadline: deadline)
            entry = existing; slice = range
        } else {
            if priority != .normal {
                let overlap = inflight.values.filter { $0.id == id }.count
                BTRLog.log("fetch \(id) \(range) \(priority) new (inflight same id: \(overlap))")
            }
            entry = start(id: id, range: range, priority: priority, deadline: deadline, key: key)
            slice = nil
        }
        if reader { entry.readers += 1 }
        do {
            let result = try await Self.follow(entry, slice: slice, onPiece: onPiece)
            leave(entry, reader: reader, abandoned: false)
            return result
        } catch {
            let abandoned = Task.isCancelled
            leave(entry, reader: reader, abandoned: abandoned)
            throw abandoned ? TransferFailure(.cancelled, "cancelled") : error
        }
    }

    private func start(id: String, range: ByteRange, priority: RequestPriority, deadline: Double?, key: String) -> Inflight {
        let entry = Inflight(id: id, range: range, key: key)
        groupClass[key] = priority
        let broadcast = entry.broadcast
        entry.task = Task {
            defer { broadcast.finish() }
            do {
                let result = try await self.download(id: id, range: range, priority: priority, deadline: deadline, group: key) { offset, data, total in
                    broadcast.publish(offset: offset, data: data, total: total)
                }
                self.finished(entry)
                return result
            } catch {
                self.finished(entry)
                throw error
            }
        }
        inflight[key] = entry
        return entry
    }

    private func finished(_ entry: Inflight) {
        guard inflight[entry.key] === entry else { return }
        inflight[entry.key] = nil; groupClass[entry.key] = nil; groupDeadline[entry.key] = nil
    }

    /// Stops a download nobody needs and forgets it at once: a request that comes after it starts a new download
    /// instead of joining one that is unwinding (and would hand it the cancellation).
    private func cancel(_ entry: Inflight) {
        finished(entry)
        entry.task.cancel()
    }

    /// BiliTV: a caller stopped following `entry`. When the last player read walks away (AVPlayer hung up: a seek,
    /// a switch), the download stops if it lies outside its resource's window, and otherwise goes on as prefetch:
    /// it used to finish at urgent priority, ahead of the seek's own requests.
    private func leave(_ entry: Inflight, reader: Bool, abandoned: Bool) {
        guard reader else { return }
        entry.readers -= 1
        guard abandoned, entry.readers == 0, inflight[entry.key] === entry else { return }
        if let keep = windows[entry.id], !keep.overlaps(entry.range) { cancel(entry) } else { demote(group: entry.key) }
    }

    /// BiliTV: of resource `id` playback needs only `keep` from now on (the proxy's window at the segment just asked
    /// for). Queued prefetch outside it is dropped, and downloads outside it that no player reads stop.
    public func retarget(id: String, keep: ByteRange) {
        windows[id] = keep
        prefetchQueue[id]?.removeAll { !keep.overlaps($0) }
        for d in Array(inflight.values) where d.id == id && d.readers == 0 && !keep.overlaps(d.range) { cancel(d) }
    }

    /// Stream an in-flight download's bytes to `onPiece` as they land, then return its result. A cancelled caller
    /// leaves at once; the download goes on for the others. With `slice`, only that part of the entry's range is
    /// passed on (offsets relative to `slice`).
    private static func follow(_ entry: Inflight, slice: ByteRange? = nil,
                               onPiece: (@Sendable (Int, Data, Int?) async -> Void)?) async throws -> FetchResult {
        let base = entry.range.start
        for await c in entry.broadcast.subscribe() {
            guard let onPiece else { continue }
            guard let slice else { await onPiece(c.offset, c.data, c.total); continue }
            let from = max(base + c.offset, slice.start), to = min(base + c.offset + c.data.count - 1, slice.end)
            guard from <= to else { continue }
            let lo = from - (base + c.offset)
            await onPiece(from - slice.start, c.data.subdata(in: lo..<(lo + to - from + 1)), c.total)
        }
        try Task.checkCancellation()
        let result = try await entry.task.value
        guard let slice else { return result }
        let d = result.data.subdata(in: (slice.start - base)..<(slice.end - base + 1))
        return FetchResult(data: d, total: result.total, hosts: result.hosts, pieceCount: result.pieceCount, fromCache: result.fromCache)
    }

    /// BiliTV: prefetches running at once per resource. BTR started every range in the window
    /// together; on a bandwidth-bound link (Apple TV ~2.7 MB/s) the segment AVPlayer needed next
    /// then got ~1/3 of it (7–12 s per segment at startup → stalls). Two in order keep the link
    /// busy (a range already uses up to `limit` connections) and the nearest one first.
    public static let prefetchParallelism = 2
    private var prefetchQueue: [String: [ByteRange]] = [:]
    private var prefetchRunning: [String: Int] = [:]

    /// BiliTV (after BiliFast `primeStart`): start the segment playback opens on as AVPlayer's first read of it would
    /// (startup class), before it asks; its read then joins the download. A prime nobody reads is stopped by the
    /// first jump elsewhere (`retarget`).
    public func prime(id: String, range: ByteRange) {
        guard !settings.passthrough, cached(id: id, range: range) == nil, inflight["\(id)|\(range)"] == nil else { return }
        // Playback starts here: the session's connection boost comes first, or a cold engine splits the start for 8
        // connections instead of 16 (the proxy's first request would only start the session after).
        newSession()
        let deadline = clock() + 2_000
        Task { _ = try? await self.fetch(id: id, range: range, priority: .startup, deadline: deadline, reader: false, onPiece: nil) }
    }

    /// Download into the cache (normal priority), queued per resource in request order.
    public func prefetch(id: String, range: ByteRange) {
        guard !settings.passthrough else { return }
        guard cached(id: id, range: range) == nil, inflight["\(id)|\(range)"] == nil,
              prefetchQueue[id]?.contains(range) != true else { return }
        prefetchQueue[id, default: []].append(range)
        pumpPrefetch(id)
    }

    private func pumpPrefetch(_ id: String) {
        while prefetchRunning[id, default: 0] < Self.prefetchParallelism, var queue = prefetchQueue[id], !queue.isEmpty {
            let range = queue.removeFirst()
            prefetchQueue[id] = queue
            guard cached(id: id, range: range) == nil, inflight["\(id)|\(range)"] == nil else { continue }
            prefetchRunning[id, default: 0] += 1
            Task {
                _ = try? await self.fetch(id: id, range: range, priority: .normal, deadline: nil, reader: false, onPiece: nil)
                self.prefetchDone(id)
            }
        }
    }

    private func prefetchDone(_ id: String) {
        prefetchRunning[id] = max(0, prefetchRunning[id, default: 1] - 1)
        pumpPrefetch(id)
    }

    /// Small metadata ranges (init + sidx): race the first 3 startup candidates with 0 / 120 /
    /// 300 ms stagger, 3 rounds (BTR downloadStartupRange).
    public func fetchMeta(id: String, range: ByteRange) async throws -> FetchResult {
        if let hit = cached(id: id, range: range) { return hit }
        if settings.passthrough {
            let r = try await passthroughFetch(id: id, range: range, onPiece: nil)
            if let t = r.total, let res = resolvers[id] { cache.put(res.source.fileKey, start: range.start, bytes: r.data, total: t) }
            return r
        }
        let resolver = try self.resolver(id)
        let startedAt = clock()
        var lastError: TransferFailure?
        for round in 0..<Self.pieceRounds {
            if round > 0 {
                if clock() - startedAt > Self.pieceRetryWindowMs { break }
                try await Task.sleep(nanoseconds: UInt64(Self.roundPauseMs(round) * 1e6))
            }
            var candidates = Array(resolver.startupCandidates().prefix(3))
            if candidates.isEmpty && round > 0 { candidates = Array(resolver.ordered(pieceIndex: round).prefix(3)) }
            if candidates.isEmpty { break }
            let total = TotalBox()
            do {
                let (data, url) = try await withThrowingTaskGroup(of: (Data, URL)?.self) { g in
                    for (i, url) in candidates.enumerated() {
                        g.addTask {
                            let wait = [0, 120, 300][min(i, 2)]
                            if wait > 0 { try await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000) }
                            do {
                                let d = try await self.attempt(piece: range, url: url, resolverID: id, queueClass: .urgent, priority: 220,
                                                               deadline: nil, group: nil, begin: { _ in Data() }, total: total)
                                return (d, url)
                            } catch let e as AttemptError { throw e.failure }
                        }
                    }
                    var last: Error?
                    while true {
                        do {
                            guard let r = try await g.next() else { break }
                            if let r { g.cancelAll(); return r }
                        } catch { last = error }
                    }
                    throw last ?? TransferFailure(.network, "no candidate")
                }
                if let t = total.all.first { cache.put(resolver.source.fileKey, start: range.start, bytes: data, total: t) }
                return FetchResult(data: data, total: total.all.first, hosts: [CDN.host(of: url)], pieceCount: 1, fromCache: false)
            } catch {
                if Task.isCancelled { throw TransferFailure(.cancelled, "cancelled") }
                lastError = (error as? TransferFailure) ?? TransferFailure(.network, "\(error)")
            }
        }
        throw lastError ?? TransferFailure(.network, "没有可用 CDN")
    }

    // MARK: Pass-through (BTR off)

    private var passthroughWorkers: [String: Int] = [:]

    /// The A/B baseline, what a normal player does: one ordinary HTTP request for the range to
    /// Bilibili's own base URL, streamed to the caller as bytes arrive; a backup URL only after a
    /// failure (resuming after the bytes already passed on). One connection per resource, no
    /// host swapping, splitting, hedging, timeouts beyond URLSession's, prefetch or caching.
    func passthroughFetch(id: String, range: ByteRange,
                          onPiece: (@Sendable (Int, Data, Int?) async -> Void)?) async throws -> FetchResult {
        let resolver = try self.resolver(id)
        let urls = CDN.unique(([resolver.source.primary] + resolver.source.backups.map { Optional($0) }).compactMap { $0 })
        let worker = passthroughWorkers[id] ?? { let w = 10_000 + passthroughWorkers.count; passthroughWorkers[id] = w; return w }()
        var out = Data(capacity: range.length), total: Int?, hosts: [String] = []
        var lastError: Error = TransferFailure(.network, "no URL")
        for url in urls {
            // A URL that failed after passing on every byte leaves nothing to ask the next one for.
            if out.count >= range.length {
                return FetchResult(data: out.prefix(range.length), total: total, hosts: hosts, pieceCount: 1, fromCache: false)
            }
            let ask = ByteRange(start: range.start + out.count, end: range.end)
            let recorder = ByteRecorder(clock: clock)
            let key = ObjectIdentifier(recorder)
            liveRecorders[key] = recorder
            let request = TransportRequest(url: url, range: ask, worker: worker, headers: settings.headers)
            let transport = self.transport
            let base = out.count
            let pump = Task { () -> Int in
                var sent = 0
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 50_000_000)
                    let d = recorder.data(from: sent)
                    if !d.isEmpty { await onPiece?(base + sent, d, nil); sent += d.count }
                }
                return sent
            }
            do {
                let response = try await withTaskCancellationHandler {
                    try await transport.fetch(request, into: recorder)
                } onCancel: { pump.cancel() }
                pump.cancel()
                let sent = await pump.value
                let rest = recorder.data(from: sent)
                total = response.contentRange.total ?? total
                note(response.connection)
                if !rest.isEmpty { await onPiece?(base + sent, rest, total) }
                out.append(recorder.data())
                liveRecorders[key] = nil; finishedBytes += recorder.count
                hosts.append(CDN.host(of: url))
                if out.count == range.length {
                    return FetchResult(data: out, total: total, hosts: hosts, pieceCount: 1, fromCache: false)
                }
                lastError = TransferFailure(.invalid, "short body \(out.count)/\(range.length)")
            } catch {
                pump.cancel()
                let sent = await pump.value
                // Keep exactly what the caller already has, so the next URL resumes after it.
                out.append(recorder.data().prefix(sent))
                liveRecorders[key] = nil; finishedBytes += recorder.count; wastedBytes += recorder.count - sent
                lastError = error
                if Task.isCancelled { throw TransferFailure(.cancelled, "cancelled") }
                BTRLog.log("passthrough \(id) \(CDN.host(of: url)) failed after \(sent) B: \(error)")
            }
        }
        throw lastError
    }

    private func download(id: String, range: ByteRange, priority: RequestPriority, deadline: Double?, group: String,
                          onPiece: @escaping @Sendable (Int, Data, Int?) -> Void) async throws -> FetchResult {
        let resolver = try self.resolver(id)
        // 音频加速 off: one piece over one connection, and no startup class (BTR maxConcurrency 1, startup false).
        let audio = audioIDs.contains(id)
        let plain = audio && !settings.audioAcceleration
        let priority = plain && priority == .startup ? RequestPriority.urgent : priority
        if plain, let g = groupClass[group], priority < g { groupClass[group] = priority }
        // BiliTV: a small audio range is one request; split, each piece paid its own first byte.
        let concurrency = plain || (audio && range.length <= Self.audioWholeBytes) ? 1 : limit
        let rescueReserve = concurrency >= 8 ? min(8, max(1, Int((Double(concurrency) / 8).rounded(.up)))) : 0
        let pieceConcurrency = priority == .startup ? max(1, min(22, concurrency)) : max(1, concurrency - rescueReserve)
        let preferred = CDN.unique(resolver.rangeCandidates())
        let minChunk = adaptiveMinChunk(rangeLength: range.length, pieceLimit: pieceConcurrency, hostCount: preferred.count)
        let pieces = RangeCore.splitRangeRamped(range, concurrency: pieceConcurrency, minChunkBytes: minChunk)
        let primaries = assignPrimaries(preferred, resolverID: id, resolver: resolver, count: pieces.count)
        let earlyHedge = EarlyHedge(limit: rescueReserve)
        let total = TotalBox()
        let basePriority = Self.basePriority(priority, audio: audio)

        var results: [Int: (Data, URL)] = [:]
        var next = 0
        try await withThrowingTaskGroup(of: (Int, Data, URL).self) { g in
            for piece in pieces {
                let primary = primaries.indices.contains(piece.index) ? primaries[piece.index] : nil
                let pref = primary.map { p in [p] + preferred.filter { $0 != p } } ?? preferred
                g.addTask {
                    let (d, u) = try await self.downloadPiece(piece, resolverID: id, preferred: pref, queueClass: priority,
                                                              priority: basePriority - Double(min(20, piece.index)),
                                                              deadline: deadline, group: group, earlyHedge: earlyHedge, total: total)
                    return (piece.index, d, u)
                }
            }
            for try await (index, data, url) in g {
                results[index] = (data, url)
                while let (d, _) = results[next] {
                    onPiece(pieces[next].start - range.start, d, total.all.first)
                    next += 1
                }
            }
        }
        let totals = Set(total.all)
        if totals.count > 1 { throw TransferFailure(.invalid, "不同 CDN 返回的文件总长度不一致") }
        let data = try RangeCore.concatChunks(pieces.map { results[$0.index]!.0 }, expectedLength: range.length)
        if let t = totals.first { cache.put(resolver.source.fileKey, start: range.start, bytes: data, total: t) }
        return FetchResult(data: data, total: totals.first, hosts: Array(Set(results.values.map { CDN.host(of: $0.1) })).sorted(),
                           pieceCount: pieces.count, fromCache: false)
    }
}
