import Foundation

// Ported from Bilibili-thread-ripper (MIT, © 2026 Bilibili-thread-ripper contributors),
// https://github.com/MrTangLuyao/Bilibili-thread-ripper — see THIRD-PARTY-NOTICES.md.

/// 自动线程数 — port of BTR `createAutoConcurrency` (idm-downloader.js).
///
/// Starts at 8 threads and climbs the ladder towards 64 on signs the download does not keep
/// up (stall, a low buffer that stops growing while bytes arrive, a slow first byte while every
/// slot is busy). Every step up is a 10 s trial; without a throughput gain it is taken back and
/// that level rests 90 s. 412/429 steps back and hard-caps for 180 s. Each new session starts
/// with at least 16 threads and steps back down once 15 s ahead.
/// Not thread-safe: owned by `Downloader`.
public final class AutoConcurrency {
    public static let ladder = [8, 12, 16, 24, 32, 48, 64]
    static let startupLevel = 2
    static let startupComfortSeconds = 15.0
    static let startupMaxMs = 30_000.0
    static let stepCooldownMs = 2_500.0
    static let trialMs = 10_000.0
    static let windowMs = 5_000.0
    static let bucketMs = 250.0
    static let restMs = 90_000.0
    static let pushbackRestMs = 180_000.0
    static let lowBufferSeconds = 6.0
    static let pressureMs = 1_000.0
    static let activityMs = 1_500.0

    struct Trial { var from: Int; var level: Int; var at: Double; var baseline: Double; var stalled: Bool }
    struct Rest { var until: Double; var hard: Bool; var noGain = false }
    struct Startup { var base: Int; var until: Double }

    let now: MillisecondClock
    public private(set) var level = 0
    public private(set) var reason = "起步"
    public private(set) var steps = 0
    var changedAt: Double = -.infinity
    var trial: Trial?
    var resting: [Int: Rest] = [:]
    var buckets: [(at: Double, bytes: Int)] = []
    var lastActivityAt = -Double.infinity
    var saturated = false
    var saturatedSince: Double = 0
    var saturatedSpans: [(from: Double, to: Double)] = []
    var aheadSamples: [(at: Double, ahead: Double)] = []
    var pressureSince: Double = 0
    var startup: Startup?
    public var onChange: ((_ threads: Int, _ previous: Int, _ reason: String) -> Void)?

    public init(now: @escaping MillisecondClock = systemMilliseconds) { self.now = now }

    public var threads: Int { Self.ladder[level] }

    private func pruneBuckets(_ at: Double) {
        while let first = buckets.first, at - first.at > Self.windowMs { buckets.removeFirst() }
    }

    /// Bytes/s over the window from completed pieces only.
    public func throughput(_ at: Double? = nil) -> Double {
        let at = at ?? now()
        pruneBuckets(at)
        guard let first = buckets.first, let last = buckets.last else { return 0 }
        let bytes = buckets.reduce(0) { $0 + $1.bytes }
        return Double(bytes) * 1000 / max(1000, last.at - first.at + Self.bucketMs)
    }

    /// Share of the window during which every slot was busy and pieces were queued.
    public func saturation(_ at: Double? = nil) -> Double {
        let at = at ?? now()
        let from = at - Self.windowMs
        saturatedSpans.removeAll { $0.to <= from }
        var busy = saturatedSpans.reduce(0.0) { $0 + max(0, $1.to - max($1.from, from)) }
        if saturated { busy += max(0, at - max(saturatedSince, from)) }
        return min(1, busy / Self.windowMs)
    }

    private func restingAt(_ level: Int, _ at: Double) -> Rest? {
        guard let rest = resting[level] else { return nil }
        if rest.until <= at { resting[level] = nil; return nil }
        return rest
    }

    private func setLevel(_ newLevel: Int, _ why: String, trial newTrial: Trial?) {
        let previous = threads
        level = newLevel
        changedAt = now()
        reason = why
        steps += 1
        trial = newTrial
        pressureSince = 0
        onChange?(threads, previous, why)
    }

    @discardableResult
    func stepUp(_ why: String, strong: Bool) -> Bool {
        let at = now()
        if at - changedAt < Self.stepCooldownMs { return false }
        if restingAt(level, at)?.hard == true { return false }
        // BiliTV: one trial at a time. Weak signals used to stack 16→24→32→64 within seconds,
        // so no trial was ever judged; on a bandwidth-bound link that only split it thinner.
        if !strong && trial != nil { return false }
        var next = level + 1
        while next < Self.ladder.count {
            guard let rest = restingAt(next, at) else { break }
            // A level measured as not faster stays off-limits even to a stall (BiliTV).
            if rest.hard || rest.noGain || !strong { return false }
            next += 1
        }
        if next >= Self.ladder.count { return false }
        setLevel(next, why, trial: Trial(from: level, level: next, at: at, baseline: throughput(at), stalled: false))
        startup = nil
        return true
    }

    private func startupLevelAt(_ at: Double) -> Int {
        if restingAt(level, at)?.hard == true { return level }
        var l = level
        while l < Self.startupLevel && restingAt(l + 1, at)?.hard != true { l += 1 }
        return l
    }

    @discardableResult
    private func stepDown(_ target: Int, restLevel: Int, _ why: String, restMs: Double, hard: Bool, noGain: Bool = false) -> Bool {
        resting[restLevel] = Rest(until: now() + restMs, hard: hard, noGain: noGain)
        if target >= level { return false }
        setLevel(target, why, trial: nil)
        return true
    }

    private func judgeTrial(_ at: Double) {
        guard let t = trial, at - t.at >= Self.trialMs else { return }
        trial = nil
        if t.stalled || saturation(at) < 0.6 || t.baseline <= 0 { return }
        if throughput(at) < t.baseline {
            stepDown(t.from, restLevel: t.level, "\(Self.ladder[t.level]) 线程没有比 \(Self.ladder[t.from]) 线程更快", restMs: Self.restMs, hard: false, noGain: true)
        }
    }

    /// A piece arrived whole.
    public func delivered(_ bytes: Int, at: Double? = nil) {
        let at = at ?? now()
        if let last = buckets.last, at - last.at < Self.bucketMs { buckets[buckets.count - 1].bytes += bytes }
        else { buckets.append((at, bytes)) }
        pruneBuckets(at)
        judgeTrial(at)
    }

    /// Bytes are flowing on some connection.
    public func activity(at: Double? = nil) { lastActivityAt = at ?? now() }

    /// Connection slot state whenever it changes.
    public func demand(active: Int, limit: Int, queued: Int, at: Double? = nil) {
        let at = at ?? now()
        let s = active >= limit && queued > 0
        if s == saturated { return }
        if saturated { saturatedSpans.append((saturatedSince, at)) }
        saturated = s
        saturatedSince = at
        _ = saturation(at)
    }

    /// The player stalled: more threads at once.
    @discardableResult
    public func stall(_ why: String = "播放卡了一下") -> Bool {
        trial?.stalled = true
        return stepUp(why, strong: true)
    }

    /// Buffer ahead of the playhead, a few times a second while playing.
    @discardableResult
    public func buffer(ahead: Double, playing: Bool, at: Double? = nil) -> Bool {
        let at = at ?? now()
        aheadSamples.append((at, ahead))
        while let first = aheadSamples.first, at - first.at > Self.pressureMs + Self.bucketMs { aheadSamples.removeFirst() }
        if let start = startup {
            if at >= start.until { startup = nil }
            else if ahead >= Self.startupComfortSeconds && at - changedAt >= Self.stepCooldownMs {
                if level > start.base { setLevel(level - 1, "开头已经跟上，线程数降到 \(Self.ladder[level - 1])", trial: nil) }
                if level <= start.base { startup = nil }
            }
        }
        let earlier = aheadSamples.first { at - $0.at >= Self.pressureMs }
        let downloading = at - lastActivityAt < Self.activityMs
        let pressed = playing && downloading && ahead < Self.lowBufferSeconds && earlier.map { ahead <= $0.ahead + 0.05 } == true
        if !pressed { pressureSince = 0; return false }
        if pressureSince == 0 { pressureSince = at; return false }
        if at - pressureSince < Self.pressureMs { return false }
        pressureSince = 0
        return stepUp("缓冲跟不上播放", strong: false)
    }

    /// A connection waited too long for its first byte while every slot was busy.
    @discardableResult
    public func slow() -> Bool { saturation() >= 0.6 ? stepUp("连接排队等太久", strong: false) : false }

    /// The server refused the load (412 / 429).
    @discardableResult
    public func pushback(status: Int) -> Bool {
        stepDown(max(0, level - 1), restLevel: level, "服务器返回 \(status)", restMs: Self.pushbackRestMs, hard: true)
    }

    /// A new playback session (new video or seek outside the buffer).
    public func newSession() {
        let at = now()
        aheadSamples.removeAll(); pressureSince = 0; trial = nil; buckets.removeAll(); saturatedSpans.removeAll()
        if saturated { saturatedSince = at }
        let base = startup?.base ?? level
        let target = startupLevelAt(at)
        if target > level { setLevel(target, "开头先用 \(Self.ladder[target]) 线程", trial: nil) }
        startup = level > base ? Startup(base: base, until: at + Self.startupMaxMs) : nil
    }

    public func reset() {
        level = 0; changedAt = -.infinity; reason = "起步"; steps = 0; trial = nil; resting.removeAll(); buckets.removeAll()
        lastActivityAt = -.infinity; saturated = false; saturatedSince = 0; saturatedSpans.removeAll()
        aheadSamples.removeAll(); pressureSince = 0; startup = nil
    }
}
