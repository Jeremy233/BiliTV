import UIKit
import AVFoundation
import BiliKit

/// Danmaku renderer driven by Core Animation.
///
/// The container layer's local time is kept equal to the video time (`speed` = playback rate,
/// `timeOffset` = current item time). Every comment is a bitmap layer whose animation has
/// `beginTime` = the comment's own progress, so the render server moves it in lock-step with the
/// video — no per-frame work in the app. Pause / rate / seek only touch the container's timing.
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

@MainActor
final class DanmakuController {
    private struct Active {
        let layer: CALayer
        let mode: Danmaku.Mode
        let lane: Int
        let start: Double
        let end: Double
    }

    let view = DanmakuView()
    private(set) var settings: DanmakuSettings
    private let loadSegment: @Sendable (Int) async throws -> [Danmaku]

    private weak var player: AVPlayer?
    private var timeObserver: Any?
    private var rateObservation: NSKeyValueObservation?
    private var statusObservation: NSKeyValueObservation?

    /// Loaded segments (1-based index → comments sorted by time).
    private var segments: [Int: [Danmaku]] = [:]
    private var loading: Set<Int> = []
    private var failed: [Int: Date] = [:]
    /// Everything with progress ≤ this (video seconds) has been considered for display.
    private var emittedUntil: Double = -1
    private var lastTick: Double = -1
    private var active: [Active] = []
    /// Per lane: (start, width) of the last scrolling comment / end time of the last fixed one.
    private var scrollLanes: [(start: Double, width: CGFloat, speed: Double)?] = []
    private var topLanes: [Double] = []
    private var bottomLanes: [Double] = []
    private var laneHeight: CGFloat = 0
    private var layoutSize: CGSize = .zero

    private(set) var shownCount = 0
    private(set) var droppedCount = 0
    private var logTick = 0

    static let fixedDuration = 4.0
    static let lookahead = 0.4

    init(settings: DanmakuSettings, loadSegment: @escaping @Sendable (Int) async throws -> [Danmaku]) {
        self.settings = settings
        self.loadSegment = loadSegment
        view.container.opacity = Float(settings.opacity)
        view.isHidden = !settings.enabled
    }

    var isEnabled: Bool { settings.enabled }

    func setEnabled(_ on: Bool) {
        settings.enabled = on
        UserDefaults.standard.set(on, forKey: DanmakuSettings.Keys.enabled)
        view.isHidden = !on
        clearAll()
        if on, let player { emittedUntil = player.currentTime().seconds - 2; tick() }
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

    func detach() {
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        rateObservation = nil
        statusObservation = nil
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

        logTick += 1
        if logTick % 50 == 0 {
            print("[Danmaku] t=\(Int(now)) onScreen=\(active.count) shown=\(shownCount) dropped=\(droppedCount) segments=\(segments.keys.sorted())")
        }
    }

    private func ensureSegments(around t: Double) {
        let idx = BiliClient.danmakuSegmentIndex(at: t)
        var want = [idx]
        // Prefetch the next segment 30 s before it starts.
        if t > Double(idx) * BiliClient.danmakuSegmentSeconds - 30 { want.append(idx + 1) }
        for i in want where segments[i] == nil && !loading.contains(i) {
            if let f = failed[i], Date().timeIntervalSince(f) < 15 { continue }
            loading.insert(i)
            let load = loadSegment
            Task { [weak self] in
                do {
                    let list = try await load(i)
                    self?.didLoad(i, list)
                } catch {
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
        print("[Danmaku] segment \(index): \(list.count) loaded, \(usable.count) displayable")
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
            place(list[i], now: now)
            i += 1
        }
    }

    private func relayoutIfNeeded() {
        let size = view.bounds.size
        guard size != layoutSize, size.width > 0 else { return }
        layoutSize = size
        laneHeight = (baseFontSize * 1.0 * settings.fontScale).rounded() * 1.3
        let lanes = max(1, Int((size.height * settings.area.fraction) / laneHeight))
        scrollLanes = Array(repeating: nil, count: lanes)
        topLanes = Array(repeating: -1, count: lanes)
        bottomLanes = Array(repeating: -1, count: lanes)
        clearAll()
    }

    /// Bilibili's "25" (standard) maps to this many points on a 1920-pt wide screen.
    private var baseFontSize: CGFloat { 44 * max(0.5, layoutSize.width / 1920) }

    private func place(_ d: Danmaku, now: Double) {
        guard let mode = d.displayMode else { return }
        let start = d.seconds
        // Too old to be worth showing (a fixed comment that is almost over, etc.).
        if mode != .scroll, start + Self.fixedDuration - 0.5 < now { return }
        if mode == .scroll, start + settings.scrollDuration - 1 < now { return }
        if settings.maxOnScreen > 0, active.count >= settings.maxOnScreen { droppedCount += 1; return }

        let fontSize = (baseFontSize * CGFloat(d.fontSize) / 25 * settings.fontScale).rounded()
        let image = DanmakuRenderer.render(d.content, fontSize: fontSize, color: d.color, scale: view.traitCollection.displayScale)
        guard let image else { return }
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
            guard let lane = freeScrollLane(start: start, width: w, speed: speed) else { droppedCount += 1; return }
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
            add(layer, anim: anim, mode: mode, lane: lane, start: start, end: start + dur)
        case .top, .bottom:
            let lanes = mode == .top ? topLanes : bottomLanes
            guard let lane = lanes.firstIndex(where: { $0 <= start }) else { droppedCount += 1; return }
            if mode == .top { topLanes[lane] = start + Self.fixedDuration } else { bottomLanes[lane] = start + Self.fixedDuration }
            let areaH = layoutSize.height * settings.area.fraction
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
            add(layer, anim: anim, mode: mode, lane: lane, start: start, end: start + Self.fixedDuration)
        default:
            return
        }
    }

    private func add(_ layer: CALayer, anim: CAAnimation, mode: Danmaku.Mode, lane: Int, start: Double, end: Double) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.add(anim, forKey: "d")
        view.container.addSublayer(layer)
        CATransaction.commit()
        active.append(Active(layer: layer, mode: mode, lane: lane, start: start, end: end))
        shownCount += 1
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

/// Draws one comment into a bitmap: a dark outline under the coloured fill, so text stays
/// readable on bright HDR / Dolby Vision highlights without a costly CALayer shadow.
enum DanmakuRenderer {
    static func render(_ text: String, fontSize: CGFloat, color: UInt32, scale: CGFloat) -> UIImage? {
        let s = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
        let fill = UIColor(red: CGFloat((color >> 16) & 0xFF) / 255,
                           green: CGFloat((color >> 8) & 0xFF) / 255,
                           blue: CGFloat(color & 0xFF) / 255, alpha: 1)
        // Dark text gets a light outline.
        let luma = 0.299 * Double((color >> 16) & 0xFF) + 0.587 * Double((color >> 8) & 0xFF) + 0.114 * Double(color & 0xFF)
        let outline = luma < 60 ? UIColor(white: 1, alpha: 0.8) : UIColor(white: 0, alpha: 0.85)
        let stroke = max(2, fontSize / 14)
        let size = (s as NSString).size(withAttributes: [.font: font])
        let pad = ceil(stroke)
        let canvas = CGSize(width: ceil(size.width) + pad * 2, height: ceil(size.height) + pad * 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: canvas, format: format).image { ctx in
            let p = CGPoint(x: pad, y: pad)
            ctx.cgContext.setLineJoin(.round)
            (s as NSString).draw(at: p, withAttributes: [
                .font: font, .foregroundColor: outline,
                .strokeColor: outline, .strokeWidth: stroke * 2 / fontSize * 100,   // positive = stroke only, in % of size
            ])
            (s as NSString).draw(at: p, withAttributes: [.font: font, .foregroundColor: fill])
        }
    }
}
