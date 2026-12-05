import UIKit
import AVFoundation
import BiliKit

/// Danmaku renderer driven by Core Animation.
///
/// The container layer's local time follows a clock: the video time for a video (`speed` = playback
/// rate, `timeOffset` = current item time), or the wall clock for a live room. Every comment is a
/// bitmap layer whose animation has `beginTime` = the comment's own start, so the render server moves
/// it in lock-step with the clock, with no per-frame work in the app. Pause, rate and seek only touch
/// the container's timing.
@MainActor
final class DanmakuView: UIView {
    let container = CALayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        container.masksToBounds = false
        layer.addSublayer(container)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        container.frame = bounds
        CATransaction.commit()
    }
}

/// Lays danmaku out over a video or a live room.
///
/// Video: `init(settings:loadSegment:)`, then `attach(to:)` the player; `reload(loadSegment:)` when
/// the part changes. Live: `init(settings:)` and hand each batch that arrives to `show(_:)`.
/// Either way, put `view` over the picture and call `detach()` when done.
@MainActor
final class DanmakuController {
    private struct Active {
        let layer: CALayer
        let end: Double
    }

    let view = DanmakuView()
    private(set) var settings: DanmakuSettings
    private var loadSegment: (@Sendable (Int) async throws -> [Danmaku])?
    /// The account's block list (keywords and users); nil lets everything through.
    var isBlocked: ((Danmaku) -> Bool)?

    private weak var player: AVPlayer?
    private var timeObserver: Any?
    private var rateObservation: NSKeyValueObservation?
    private var statusObservation: NSKeyValueObservation?
    /// Live rooms: housekeeping without a player.
    private var liveTimer: Timer?
    private let isLive: Bool

    /// Loaded segments (1-based index → comments sorted by time).
    private var segments: [Int: [Danmaku]] = [:]
    private var loading: Set<Int> = []
    private var failed: [Int: Date] = [:]
    /// Bumped by `reload`, so a segment of the previous part arriving late is dropped.
    private var generation = 0
    /// Everything with progress ≤ this (video seconds) has been considered for display.
    private var emittedUntil: Double = -1
    private var lastTick: Double = -1
    private var active: [Active] = []
    /// Per lane: (start, width, speed) of the last scrolling comment / end time of the last fixed one.
    private var scrollLanes: [(start: Double, width: CGFloat, speed: Double)?] = []
    private var topLanes: [Double] = []
    private var bottomLanes: [Double] = []
    private var laneHeight: CGFloat = 0
    private var layoutSize: CGSize = .zero
    private var layoutFraction: Double = 0

    /// While subtitles are on, danmaku keep out of the band they show in (with `avoidSubtitles`).
    /// The lanes are laid out again only if that changes the area: what is moving stays.
    var subtitlesOn = false {
        didSet { if subtitlesOn != oldValue { relayoutIfNeeded() } }
    }

    static let fixedDuration = 4.0
    static let lookahead = 0.4
    /// The lowest the danmaku area reaches while subtitles show, as a fraction of the height.
    static let subtitleBandTop = 0.74

    /// A video: comments come from 6-minute segments on the player's timeline.
    init(settings: DanmakuSettings, loadSegment: @escaping @Sendable (Int) async throws -> [Danmaku]) {
        self.settings = settings
        self.loadSegment = loadSegment
        isLive = false
        applyAppearance()
    }

    /// A live room: no timeline; `show(_:)` sends comments across as they arrive.
    init(settings: DanmakuSettings) {
        self.settings = settings
        isLive = true
        applyAppearance()
        liveTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.liveTick() }
        }
    }

    var isEnabled: Bool { settings.enabled }

    func setEnabled(_ on: Bool) {
        var s = settings
        s.enabled = on
        apply(s)
    }

    /// Takes new settings at once: area, size, speed and filters apply to what comes next.
    func apply(_ new: DanmakuSettings) {
        let old = settings
        settings = new
        applyAppearance()
        if new.area != old.area || new.fontScale != old.fontScale || new.enabled != old.enabled
            || new.avoidSubtitles != old.avoidSubtitles {
            layoutSize = .zero
            clearAll()
            if new.enabled, !isLive, let player { emittedUntil = player.currentTime().seconds - 2; tick() }
        }
    }

    private func applyAppearance() {
        view.container.opacity = Float(settings.opacity)
        view.isHidden = !settings.enabled
    }

    // MARK: - Player binding

    func attach(to player: AVPlayer) {
        self.player = player
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        rateObservation = player.observe(\.rate, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.syncClock() }
        }
        statusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.syncClock() }
        }
        ensureSegments(around: player.currentTime().seconds)
    }

    /// Another part or video on the same player: forget the comments of the old one.
    func reload(loadSegment: @escaping @Sendable (Int) async throws -> [Danmaku]) {
        self.loadSegment = loadSegment
        generation += 1
        segments = [:]
        loading = []
        failed = [:]
        lastTick = -1
        emittedUntil = -1
        clearAll()
    }

    func detach() {
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        rateObservation = nil
        statusObservation = nil
        liveTimer?.invalidate()
        liveTimer = nil
        clearAll()
    }

    private var effectiveRate: Float {
        guard let player, player.timeControlStatus == .playing else { return 0 }
        return player.rate
    }

    /// Makes the container's local time equal the video time, running at the playback rate.
    private func syncClock() {
        guard let player else { return }
        let videoTime = player.currentTime().seconds
        guard videoTime.isFinite else { return }
        let c = view.container
        let parentNow = c.superlayer?.convertTime(CACurrentMediaTime(), from: nil) ?? CACurrentMediaTime()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        c.beginTime = parentNow
        c.timeOffset = videoTime
        c.speed = effectiveRate
        CATransaction.commit()
    }

    private var containerTime: Double {
        view.container.convertTime(CACurrentMediaTime(), from: nil)
    }

    // MARK: - Live

    /// Sends comments that just arrived across the screen, spread over the next moment so a burst
    /// does not start in one column.
    func show(_ items: [Danmaku]) {
        guard isLive, settings.enabled else { return }
        relayoutIfNeeded()
        guard layoutSize.width > 0 else { return }
        let now = containerTime
        let usable = items.filter { settings.allows($0) && !(isBlocked?($0) ?? false) }
        for (i, item) in usable.enumerated() {
            place(item, start: now + Self.lookahead + Double(i) * 0.12, now: now)
        }
    }

    private func liveTick() {
        relayoutIfNeeded()
        removeExpired(now: containerTime)
    }

    // MARK: - Tick

    private func tick() {
        guard let player else { return }
        let now = player.currentTime().seconds
        guard now.isFinite else { return }

        // Seek (or a big jump): start over from here.
        if lastTick >= 0, now < lastTick - 0.5 || now > lastTick + 2.5 {
            clearAll()
            emittedUntil = now - 2.5
        }
        lastTick = now

        // Re-lock the clock if the container drifted (stall, rate change not seen by KVO, …).
        if abs(containerTime - now) > 0.08 || view.container.speed != effectiveRate { syncClock() }

        ensureSegments(around: now)
        relayoutIfNeeded()
        removeExpired(now: now)
        guard settings.enabled, layoutSize.width > 0 else { return }

        if emittedUntil < now - 3 { emittedUntil = now - 3 }
        let until = now + Self.lookahead
        if until > emittedUntil {
            emit(from: emittedUntil, to: until, now: now)
            emittedUntil = until
        }
    }

    private func ensureSegments(around t: Double) {
        guard let load = loadSegment else { return }
        let idx = BiliClient.danmakuSegmentIndex(at: t)
        var want = [idx]
        // Prefetch the next segment 30 s before it starts.
        if t > Double(idx) * BiliClient.danmakuSegmentSeconds - 30 { want.append(idx + 1) }
        let generation = self.generation
        for i in want where segments[i] == nil && !loading.contains(i) {
            if let f = failed[i], Date().timeIntervalSince(f) < 15 { continue }
            loading.insert(i)
            Task { [weak self] in
                do {
                    let list = try await load(i)
                    guard self?.generation == generation else { return }
                    self?.didLoad(i, list)
                } catch {
                    guard self?.generation == generation else { return }
                    print("[Danmaku] segment \(i) failed: \(error)")
                    self?.loading.remove(i)
                    self?.failed[i] = Date()
                }
            }
        }
    }

    private func didLoad(_ index: Int, _ list: [Danmaku]) {
        loading.remove(index)
        let usable = list.filter { $0.displayMode != nil && $0.pool != 2 }
        segments[index] = usable
        // Catch up on what this segment would have shown in the last few seconds.
        if let now = player?.currentTime().seconds, now.isFinite, settings.enabled {
            let lo = max(now - 3, Double(index - 1) * BiliClient.danmakuSegmentSeconds)
            emitFrom(list: usable, from: lo, to: min(emittedUntil, now + Self.lookahead), now: now)
        }
    }

    // MARK: - Emission

    private func emit(from: Double, to: Double, now: Double) {
        let a = BiliClient.danmakuSegmentIndex(at: max(0, from))
        let b = BiliClient.danmakuSegmentIndex(at: to)
        for i in a...b {
            guard let list = segments[i] else { continue }
            emitFrom(list: list, from: from, to: to, now: now)
        }
    }

    /// Emits comments with `from < progress ≤ to`.
    private func emitFrom(list: [Danmaku], from: Double, to: Double, now: Double) {
        guard to > from else { return }
        let fromMs = Int32(clamping: Int64((from * 1000).rounded(.down)))
        var lo = 0, hi = list.count
        while lo < hi { let m = (lo + hi) / 2; if list[m].progressMs <= fromMs { lo = m + 1 } else { hi = m } }
        var i = lo
        while i < list.count, list[i].seconds <= to {
            let d = list[i]
            if settings.allows(d), !(isBlocked?(d) ?? false) { place(d, start: d.seconds, now: now) }
            i += 1
        }
    }

    /// The share of the height danmaku may use now.
    private var areaFraction: Double {
        let fraction = settings.area.fraction
        return subtitlesOn && settings.avoidSubtitles ? min(fraction, Self.subtitleBandTop) : fraction
    }

    private func relayoutIfNeeded() {
        let size = view.bounds.size
        guard size != layoutSize || areaFraction != layoutFraction, size.width > 0 else { return }
        layoutSize = size
        layoutFraction = areaFraction
        laneHeight = (baseFontSize * settings.fontScale * 1.75).rounded()
        let lanes = max(1, Int((size.height * areaFraction) / laneHeight))
        scrollLanes = Array(repeating: nil, count: lanes)
        topLanes = Array(repeating: -1, count: lanes)
        bottomLanes = Array(repeating: -1, count: lanes)
        clearAll()
    }

    /// Bilibili's "25" (standard size) at 100 %, on a 1920-pt wide screen. The default 125 % gives the
    /// prototype's 35 pt.
    private var baseFontSize: CGFloat { 28 * max(0.5, layoutSize.width / 1920) }

    private func place(_ d: Danmaku, start: Double, now: Double) {
        guard let mode = d.displayMode else { return }
        // Too old to be worth showing (a fixed comment that is almost over, etc.).
        if mode != .scroll, start + Self.fixedDuration - 0.5 < now { return }
        if mode == .scroll, start + settings.scrollDuration - 1 < now { return }
        if settings.maxOnScreen > 0, active.count >= settings.maxOnScreen { return }

        let fontSize = (baseFontSize * CGFloat(d.fontSize) / 25 * settings.fontScale).rounded()
        guard let image = DanmakuRenderer.render(d.content, fontSize: fontSize, color: d.color,
                                                 scale: view.traitCollection.displayScale) else { return }
        let w = image.size.width, h = image.size.height
        let W = layoutSize.width
        let dur = settings.scrollDuration

        let layer = CALayer()
        layer.contents = image.cgImage
        layer.contentsScale = image.scale
        layer.bounds = CGRect(x: 0, y: 0, width: w, height: h)
        layer.anchorPoint = CGPoint(x: 0, y: 0)

        switch mode {
        case .scroll:
            // Speed so that the whole travel (W + w) takes `dur`.
            let speed = Double(W + w) / dur
            guard let lane = freeScrollLane(start: start, width: w, speed: speed) else { return }
            scrollLanes[lane] = (start, w, speed)
            let y = CGFloat(lane) * laneHeight + (laneHeight - h) / 2
            layer.position = CGPoint(x: W, y: y)   // model value: parked off-screen right
            let anim = CABasicAnimation(keyPath: "position.x")
            anim.fromValue = W
            anim.toValue = -w
            anim.beginTime = start
            anim.duration = dur
            anim.fillMode = .both
            anim.isRemovedOnCompletion = false
            anim.timingFunction = CAMediaTimingFunction(name: .linear)
            add(layer, anim: anim, end: start + dur)
        case .top, .bottom:
            let lanes = mode == .top ? topLanes : bottomLanes
            guard let lane = lanes.firstIndex(where: { $0 <= start }) else { return }
            if mode == .top { topLanes[lane] = start + Self.fixedDuration } else { bottomLanes[lane] = start + Self.fixedDuration }
            let areaH = layoutSize.height * areaFraction
            let rowY = mode == .top ? CGFloat(lane) * laneHeight : areaH - CGFloat(lane + 1) * laneHeight
            layer.position = CGPoint(x: (W - w) / 2, y: rowY + (laneHeight - h) / 2)
            layer.opacity = 0
            let anim = CABasicAnimation(keyPath: "opacity")
            anim.fromValue = 1
            anim.toValue = 1
            anim.beginTime = start
            anim.duration = Self.fixedDuration
            anim.fillMode = .removed
            anim.isRemovedOnCompletion = false
            add(layer, anim: anim, end: start + Self.fixedDuration)
        default:
            return
        }
    }

    private func add(_ layer: CALayer, anim: CAAnimation, end: Double) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.add(anim, forKey: "d")
        view.container.addSublayer(layer)
        CATransaction.commit()
        active.append(Active(layer: layer, end: end))
    }

    /// A lane is free when the previous comment's tail has fully entered the screen by `start`
    /// and the new one (maybe faster) can't catch up with it before it leaves on the left.
    private func freeScrollLane(start: Double, width: CGFloat, speed: Double) -> Int? {
        let W = Double(layoutSize.width)
        let gap = 24.0
        for (i, prev) in scrollLanes.enumerated() {
            guard let p = prev else { return i }
            let elapsed = start - p.start
            if elapsed < 0 { continue }
            let tailEntered = p.speed * elapsed >= Double(p.width) + gap
            let prevExit = p.start + (W + Double(p.width)) / p.speed
            let newReachesLeft = start + W / speed
            if tailEntered && newReachesLeft >= prevExit { return i }
        }
        return nil
    }

    private func removeExpired(now: Double) {
        guard !active.isEmpty else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        active.removeAll { a in
            if a.end < now - 0.2 { a.layer.removeFromSuperlayer(); return true }
            return false
        }
        CATransaction.commit()
    }

    private func clearAll() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for a in active { a.layer.removeFromSuperlayer() }
        CATransaction.commit()
        active.removeAll()
        for i in scrollLanes.indices { scrollLanes[i] = nil }
        for i in topLanes.indices { topLanes[i] = -1 }
        for i in bottomLanes.indices { bottomLanes[i] = -1 }
    }
}

/// Draws one comment into a bitmap (SPEC 6.14): the system font at medium weight (苹方 for Chinese)
/// in the comment's colour over a soft dark shadow, no outline. The shadow is drawn into the
/// bitmap once, so it costs nothing while the comment travels.
enum DanmakuRenderer {
    static func render(_ text: String, fontSize: CGFloat, color: UInt32, scale: CGFloat) -> UIImage? {
        let s = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        let font = UIFont.systemFont(ofSize: fontSize, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: fill(color)]
        let size = (s as NSString).size(withAttributes: attributes)
        // Two shadows: a close one that keeps the edges of the letters on white snow or an HDR
        // highlight, and a wide, faint one that lifts the line off busy pictures.
        let near = max(1.5, fontSize / 18), far = max(4, fontSize / 5)
        let pad = ceil(far + near)
        let canvas = CGSize(width: ceil(size.width) + pad * 2, height: ceil(size.height) + pad * 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: canvas, format: format).image { ctx in
            let cg = ctx.cgContext
            let origin = CGPoint(x: pad, y: pad)
            cg.setShadow(offset: CGSize(width: 0, height: near / 2), blur: far, color: UIColor(white: 0, alpha: 0.45).cgColor)
            (s as NSString).draw(at: origin, withAttributes: attributes)
            cg.setShadow(offset: CGSize(width: 0, height: near / 2), blur: near * 2, color: UIColor(white: 0, alpha: 0.7).cgColor)
            (s as NSString).draw(at: origin, withAttributes: attributes)
        }
    }

    /// The comment's own colour. Near-black would vanish into its dark shadow, so it draws white.
    private static func fill(_ color: UInt32) -> UIColor {
        let r = Double((color >> 16) & 0xFF), g = Double((color >> 8) & 0xFF), b = Double(color & 0xFF)
        guard 0.299 * r + 0.587 * g + 0.114 * b >= 60 else { return .white }
        return UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }
}
