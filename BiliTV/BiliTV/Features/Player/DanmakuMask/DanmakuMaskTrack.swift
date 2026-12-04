import CoreGraphics
import Foundation
import QuartzCore
import BiliKit

/// The mask of one part, fetched, decoded and drawn off the main thread, a little ahead of the
/// playhead. The main thread only looks things up: the display link asks for the frame to show at a
/// moment (``image(at:)``) and says where playback is (``follow(_:rate:)``), which hands the worker
/// the next stretch to draw when the drawn frames run short. Nothing is fetched until the first
/// ``follow(_:rate:)``, so a part played with 人像防挡 off costs no request.
@MainActor
final class DanmakuMaskTrack {
    enum Phase: String {
        /// Created, nothing asked for yet.
        case idle
        /// Reading the mask's address and the file's index.
        case loading
        case ready
        /// The part has no mask, or it could not be read: danmaku stay unmasked.
        case unavailable
    }

    let aid: Int
    let cid: Int
    private(set) var phase = Phase.idle
    /// The frames' viewBox, the picture's proportions; 16:9 until the first frame is drawn.
    private(set) var viewBox = CGRect(x: 0, y: 0, width: 320, height: 180)
    let stats = DanmakuMaskStats()

    private let worker: DanmakuMaskWorker
    private var frameDuration = 1.0 / 30
    /// Drawn frames from the one showing now, in time order.
    private var drawn: [DanmakuMaskWorker.Drawn] = []
    private var batch: Task<Void, Never>?
    /// Where the last batch found nothing to draw (the data has ended, or its segment failed):
    /// asked again only once playback leaves this stretch.
    private var nothingIn: ClosedRange<Double>?

    /// Seconds of video drawn ahead at normal speed.
    static let ahead = 0.6

    init(aid: Int, cid: Int, service: any DanmakuMaskService) {
        self.aid = aid
        self.cid = cid
        worker = DanmakuMaskWorker(service: service)
    }

    deinit {
        batch?.cancel()
        let worker = worker
        Task { await worker.stop() }
    }

    /// The frame to show at video time `t`, if it is drawn.
    func image(at t: Double) -> CGImage? {
        let ms = t * 1000
        guard let i = drawn.lastIndex(where: { Double($0.time) <= ms }), ms < Double(drawn[i].time) + frameDuration * 1500 else {
            return nil
        }
        return drawn[i].image
    }

    /// Playback is at video time `t`, moving at `rate`: start loading, let go of frames that are
    /// behind, and have the next ones drawn before they are needed.
    func follow(_ t: Double, rate: Double) {
        switch phase {
        case .idle:
            open()
            return
        case .loading, .unavailable: return
        case .ready: break
        }
        let ms = t * 1000
        if let first = drawn.first, let last = drawn.last,
           ms < Double(first.time) - 250 || ms > Double(last.time) + frameDuration * 1500 {
            // A seek, or drawing fell behind: what is drawn belongs elsewhere.
            drawn = []
            batch?.cancel()
            batch = nil
        }
        // Keep the frame showing now and those after it.
        if let i = drawn.lastIndex(where: { Double($0.time) <= ms }), i > 0 { drawn.removeFirst(i) }
        if let nothingIn, nothingIn.contains(t) { return }
        let ahead = Self.ahead * max(1, rate)
        let drawnUntil = drawn.last.map { Double($0.time) / 1000 } ?? t - 1
        guard batch == nil, drawnUntil - t < ahead / 2 else { return }
        let start = drawn.last.map { Double($0.time) / 1000 } ?? t
        let after = drawn.last?.time
        let end = t + ahead
        batch = Task { [weak self, worker] in
            let result = await worker.draw(from: start, after: after, until: end, rate: rate)
            guard let self, !Task.isCancelled else { return }
            self.batch = nil
            self.stats.add(result)
            let newest = self.drawn.last?.time ?? .min
            let fresh = result.frames.filter { $0.time > newest }
            guard !fresh.isEmpty else {
                self.nothingIn = start...end
                return
            }
            self.nothingIn = nil
            self.drawn += fresh
            if let box = result.viewBox { self.viewBox = box }
        }
    }

    private func open() {
        phase = .loading
        let aid = aid, cid = cid
        Task { [weak self, worker] in
            let fps = await worker.open(aid: aid, cid: cid)
            guard let self else { return }
            if let fps {
                self.frameDuration = 1 / Double(max(1, fps))
                self.phase = .ready
            } else {
                self.phase = .unavailable
            }
        }
    }
}

/// Fetches, decodes and draws, off the main thread. Keeps the decoded segments around the playhead
/// (the one playing, the next one shortly before it starts) and loads each at most once at a time.
actor DanmakuMaskWorker {
    struct Drawn: Sendable {
        /// Milliseconds from the start of the part.
        let time: Int
        let image: CGImage
    }

    struct Batch: Sendable {
        var frames: [Drawn] = []
        var viewBox: CGRect?
        /// Seconds spent drawing these frames.
        var drawSeconds = 0.0
        /// Segments decoded so far for this part, and the seconds that took in all.
        var segmentsDecoded = 0
        var decodeSeconds = 0.0
    }

    /// Bitmap pixels per viewBox unit: 480×270 for the usual 320×180, a third of the screen's
    /// points. Edges come out soft, which suits danmaku passing behind someone.
    static let pixelsPerUnit = 1.5
    /// Seconds before a segment starts that it is fetched, at normal speed.
    static let prefetch = 4.0

    private let service: any DanmakuMaskService
    private var url: URL?
    private var timeline: DanmakuMaskTimeline?
    private var segments: [Int: [DanmakuMaskFrame]] = [:]
    private var loads: [Int: Task<(frames: [DanmakuMaskFrame], seconds: Double)?, Never>] = [:]
    private var failed: [Int: ContinuousClock.Instant] = [:]
    private var stopped = false
    private var segmentsDecoded = 0
    private var decodeSeconds = 0.0

    init(service: any DanmakuMaskService) {
        self.service = service
    }

    /// Reads the part's mask address and the file's index; returns the mask's frame rate, or nil
    /// when the part has none or it cannot be read.
    func open(aid: Int, cid: Int) async -> Int? {
        do {
            guard let info = try await service.mask(aid: aid, cid: cid) else { return nil }
            // One request covers the header and the index of a part up to 40 minutes long.
            var head = try await service.bytes(info.url, from: 0, to: 4096)
            let length = try DanmakuMaskIndex.length(header: head)
            if head.count < length { head = try await service.bytes(info.url, from: 0, to: length) }
            timeline = DanmakuMaskTimeline(index: try DanmakuMaskIndex(head), fps: info.fps)
            url = info.url
            return info.fps
        } catch {
            if !(error is CancellationError) { print("[DanmakuMask] no mask for cid \(cid): \(error)") }
            return nil
        }
    }

    /// Draws the frames from the one showing at `start` (or, with `after`, those that come after
    /// that frame time) up to `end`, across segments, and gets the segments ahead loading.
    func draw(from start: Double, after: Int?, until end: Double, rate: Double) async -> Batch {
        var batch = Batch()
        guard let timeline, !stopped else { return batch }
        let clock = ContinuousClock()
        var t = start
        // Before the first segment's start (real files start at 0) the first segment is the one.
        while t <= end, !Task.isCancelled, let s = timeline.index.segment(at: t) ?? (timeline.index.segments.isEmpty ? nil : 0) {
            guard let frames = await segment(s) else { break }
            var k = after.map { a in frames.firstIndex { $0.time > a } ?? frames.count }
                ?? timeline.frame(at: t, in: frames) ?? frames.firstIndex { Double($0.time) >= t * 1000 } ?? frames.count
            while k < frames.count, Double(frames[k].time) <= end * 1000, !Task.isCancelled {
                let shape = frames[k].shape
                let began = clock.now
                if let image = shape.image(width: Int(shape.viewBox.width * Self.pixelsPerUnit), height: Int(shape.viewBox.height * Self.pixelsPerUnit)) {
                    batch.drawSeconds += (clock.now - began).seconds
                    batch.frames.append(Drawn(time: frames[k].time, image: image))
                    batch.viewBox = shape.viewBox
                }
                k += 1
            }
            // On into the next segment, if the stretch goes past this one.
            guard s + 1 < timeline.index.segments.count else { break }
            t = Double(timeline.index.segments[s + 1].start) / 1000
        }
        keepSegments(around: start, end: end, rate: rate)
        batch.segmentsDecoded = segmentsDecoded
        batch.decodeSeconds = decodeSeconds
        return batch
    }

    /// Lets go of everything; a batch in progress returns what it has.
    func stop() {
        stopped = true
        loads.values.forEach { $0.cancel() }
        loads = [:]
        segments = [:]
    }

    /// The decoded frames of segment `s`, fetched and decoded first if need be.
    private func segment(_ s: Int) async -> [DanmakuMaskFrame]? {
        if let frames = segments[s] { return frames }
        return await load(s).value?.frames
    }

    private func load(_ s: Int) -> Task<(frames: [DanmakuMaskFrame], seconds: Double)?, Never> {
        if let running = loads[s] { return running }
        let task: Task<(frames: [DanmakuMaskFrame], seconds: Double)?, Never>
        if stopped || failed[s].map({ ContinuousClock.now - $0 < .seconds(15) }) == true {
            task = Task { nil }
        } else if let url, let segment = timeline?.index.segments[s] {
            let service = service
            task = Task.detached(priority: .userInitiated) {
                do {
                    let data = try await service.bytes(url, from: segment.offset, to: segment.end)
                    let clock = ContinuousClock()
                    let began = clock.now
                    let frames = try DanmakuMaskDecoder.frames(inSegment: data)
                    return (frames, (clock.now - began).seconds)
                } catch {
                    if !(error is CancellationError) { print("[DanmakuMask] segment \(s) failed: \(error)") }
                    return nil
                }
            }
        } else {
            task = Task { nil }
        }
        loads[s] = task
        Task { await finish(s, task) }
        return task
    }

    private func finish(_ s: Int, _ task: Task<(frames: [DanmakuMaskFrame], seconds: Double)?, Never>) async {
        let result = await task.value
        guard loads[s] == task, !stopped else { return }
        loads[s] = nil
        guard let result else {
            failed[s] = .now
            return
        }
        segments[s] = result.frames
        segmentsDecoded += 1
        decodeSeconds += result.seconds
    }

    /// Starts loading what playback reaches soon, and forgets segments it has left.
    private func keepSegments(around start: Double, end: Double, rate: Double) {
        guard let timeline else { return }
        let wanted = Set(timeline.segmentsNeeded(at: start, lookahead: 0) + timeline.segmentsNeeded(at: end, lookahead: Self.prefetch * max(1, rate)))
        for s in wanted where segments[s] == nil { _ = load(s) }
        for s in segments.keys where !wanted.contains(s) { segments[s] = nil }
    }
}

/// What the mask costs, for the debug build's log and its accessibility value.
@MainActor
final class DanmakuMaskStats {
    private(set) var refreshes = 0
    private(set) var refreshSeconds = 0.0
    private(set) var slowestRefresh = 0.0
    private(set) var framesDrawn = 0
    private(set) var drawSeconds = 0.0
    private(set) var segmentsDecoded = 0
    private(set) var decodeSeconds = 0.0

    func refresh(_ seconds: Double) {
        refreshes += 1
        refreshSeconds += seconds
        slowestRefresh = max(slowestRefresh, seconds)
    }

    func add(_ batch: DanmakuMaskWorker.Batch) {
        framesDrawn += batch.frames.count
        drawSeconds += batch.drawSeconds
        segmentsDecoded = batch.segmentsDecoded
        decodeSeconds = batch.decodeSeconds
    }

    /// "main 0.004 ms (max 0.021) · draw 0.31 ms ×412 · decode 24 ms ×2".
    var summary: String {
        func ms(_ total: Double, _ count: Int) -> String { count > 0 ? String(format: "%.3f ms", total * 1000 / Double(count)) : "–" }
        return "main \(ms(refreshSeconds, refreshes)) (max \(String(format: "%.3f", slowestRefresh * 1000))) · "
            + "draw \(ms(drawSeconds, framesDrawn)) ×\(framesDrawn) · decode \(ms(decodeSeconds, segmentsDecoded)) ×\(segmentsDecoded)"
    }
}

private extension Duration {
    var seconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}
