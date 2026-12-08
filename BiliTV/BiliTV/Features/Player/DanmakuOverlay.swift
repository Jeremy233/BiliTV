import UIKit
import AVFoundation
import BiliKit

/// Danmaku renderer driven by Core Animation.
///
/// The container layer's local time follows the video (`speed` = playback rate, `timeOffset` =
/// current item time). Every comment is a bitmap layer whose animation has `beginTime` = the
/// comment's own start, so the render server moves it in lock-step with the clock, with no
/// per-frame work in the app. Pause, rate and seek only touch the container's timing.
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

    #if DEBUG
    // UI tests read from here how many comments are up and whether they can be seen:
    // `player.danmakuView`, "12 shown". (`player.danmaku` is the live room's 弹幕 button.)
    override var isAccessibilityElement: Bool { get { true } set {} }
    override var accessibilityIdentifier: String? { get { "player.danmakuView" } set {} }
    override var accessibilityValue: String? {
        get { "\(container.sublayers?.count ?? 0) \(isHidden || alpha < 0.5 ? "hidden" : "shown")" }
        set {}
    }
    #endif
}

/// Lays danmaku out over a video. (A live room has its own, `LiveDanmakuLayer`.)
///
/// `init(settings:loadSegment:)`, then `attach(to:)` the player; `reload(loadSegment:)` when the
/// part changes. Put `view` over the picture and call `detach()` when done.
@MainActor
final class DanmakuController {
    private struct Active {
        let layer: CALayer
        let end: Double
        /// The bottom of the comment on screen.
        let bottom: CGFloat
    }

    let view = DanmakuView()
    private(set) var settings: DanmakuSettings
    private var loadSegment: @Sendable (Int) async throws -> [Danmaku]
    /// The account's block list (keywords and users); nil lets everything through.
    var isBlocked: ((Danmaku) -> Bool)?

    private weak var player: AVPlayer?
    private var timeObserver: Any?
    private var rateObservation: NSKeyValueObservation?
    private var statusObservation: NSKeyValueObservation?

    /// Loaded segments (1-based index → comments sorted by time).
    private var segments: [Int: [Danmaku]] = [:]
    private var loading: Set<Int> = []
    private var failed: [Int: Date] = [:]
    /// How many times a segment came back empty.
    private var emptyAnswers: [Int: Int] = [:]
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

    /// While subtitles are on, danmaku keep out of the band they show in (with `avoidSubtitles`). On
    /// or off with the track, not with each line: a line coming or going used to lay everything out
    /// again and took every comment off the screen. When the area does change, only the lanes do,
    /// and only the comments reaching into the band go (`relayoutIfNeeded`).
    var subtitlesOn = false {
        didSet { if subtitlesOn != oldValue { relayoutIfNeeded() } }
    }

    static let fixedDuration = 4.0
    static let lookahead = 0.4
    /// The lowest the danmaku area reaches while subtitles show, as a fraction of the height.
    static let subtitleBandTop = 0.74

    /// Comments come from 6-minute segments on the player's timeline.
    init(settings: DanmakuSettings, loadSegment: @escaping @Sendable (Int) async throws -> [Danmaku]) {
        self.settings = settings
        self.loadSegment = loadSegment
        applyAppearance()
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
            if new.enabled, let player { emittedUntil = player.currentTime().seconds - 2; tick() }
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
        emptyAnswers = [:]
        lastTick = -1
        emittedUntil = -1
        clearAll()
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

        // Seek (or a big jump): start over from here. Forward, the time of a tick or two at the
        // playback rate does not count: at 2× a hitch of the main thread looked like a seek.
        let rate = max(1, Double(player.rate))
        if lastTick >= 0, now < lastTick - 0.5 || now > lastTick + 2.5 * rate {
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

    /// With danmaku off nothing is fetched: turning them on fetches the segment then.
    private func ensureSegments(around t: Double) {
        guard settings.enabled else { return }
        let load = loadSegment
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
        // An empty answer may be a refusal dressed as success: ask twice more, 15 s apart, before
        // taking it. Kept at once, it left six minutes of the part without danmaku.
        if list.isEmpty, emptyAnswers[index, default: 0] < 2 {
            emptyAnswers[index, default: 0] += 1
            failed[index] = Date()
            return
        }
        // Reverse (6) and advanced (7) comments are not drawn, so they are not kept either.
        let usable = list.filter { Self.isShown($0.displayMode) && $0.pool != 2 }
        segments[index] = usable
        // Catch up on what this segment would have shown in the last few seconds.
        if let now = player?.currentTime().seconds, now.isFinite, settings.enabled {
            let lo = max(now - 3, Double(index - 1) * BiliClient.danmakuSegmentSeconds)
            emitFrom(list: usable, from: lo, to: min(emittedUntil, now + Self.lookahead), now: now)
        }
    }

    private static func isShown(_ mode: Danmaku.Mode?) -> Bool {
        mode == .scroll || mode == .top || mode == .bottom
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
        guard size.width > 0 else { return }
        if size != layoutSize {
            // A new size: everything is laid out again from scratch.
            layoutSize = size
            layoutFraction = areaFraction
            laneHeight = (baseFontSize * settings.fontScale * 1.75).rounded()
            let lanes = laneCount
            scrollLanes = Array(repeating: nil, count: lanes)
            topLanes = Array(repeating: -1, count: lanes)
            bottomLanes = Array(repeating: -1, count: lanes)
            clearAll()
        } else if areaFraction != layoutFraction {
            // Only the area: the comments on screen stay, but those reaching into a band that is
            // no longer theirs go, and the lanes follow the new height. The bottom lanes count up
            // from the area's bottom edge, which moved: they start over.
            layoutFraction = areaFraction
            let lanes = laneCount
            scrollLanes = Array(scrollLanes.prefix(lanes)) + Array(repeating: nil, count: max(0, lanes - scrollLanes.count))
            topLanes = Array(topLanes.prefix(lanes)) + Array(repeating: -1, count: max(0, lanes - topLanes.count))
            bottomLanes = Array(repeating: -1, count: lanes)
            removeBelow(layoutSize.height * areaFraction)
        }
    }

    private var laneCount: Int { max(1, Int((layoutSize.height * areaFraction) / laneHeight)) }

    /// Bilibili's "25" (standard size) at 100 %, on a 1920-pt wide screen. The default 125 % gives the
    /// prototype's 35 pt.
    private var baseFontSize: CGFloat { 28 * max(0.5, layoutSize.width / 1920) }

    private func place(_ d: Danmaku, start: Double, now: Double) {
        guard let mode = d.displayMode, Self.isShown(mode) else { return }
        // Too old to be worth showing (a fixed comment that is almost over, etc.).
        if mode != .scroll, start + Self.fixedDuration - 0.5 < now { return }
        if mode == .scroll, start + settings.scrollDuration - 1 < now { return }
        if settings.maxOnScreen > 0, active.count >= settings.maxOnScreen { return }

        let fontSize = (baseFontSize * CGFloat(d.fontSize) / 25 * settings.fontScale).rounded()
        // Measured first and drawn only once it has a lane. At a dense moment most comments find
        // none, and the drawing (the text twice, each with a shadow) is the expensive part: after a
        // seek it used to be done for every comment of the last seconds in one turn of the main thread.
        guard let measured = DanmakuRenderer.measure(d.content, fontSize: fontSize, color: d.color) else { return }
        let w = measured.size.width, h = measured.size.height
        let W = layoutSize.width
        let dur = settings.scrollDuration

        let position: CGPoint
        let anim: CABasicAnimation
        let end: Double
        switch mode {
        case .scroll:
            // Speed so that the whole travel (W + w) takes `dur`.
            let speed = Double(W + w) / dur
            guard let lane = freeScrollLane(start: start, width: w, speed: speed) else { return }
            scrollLanes[lane] = (start, w, speed)
            let y = CGFloat(lane) * laneHeight + (laneHeight - h) / 2
            position = CGPoint(x: W, y: y)   // model value: parked off-screen right
            anim = CABasicAnimation(keyPath: "position.x")
            anim.fromValue = W
            anim.toValue = -w
            anim.beginTime = start
            anim.duration = dur
            anim.fillMode = .both
            anim.isRemovedOnCompletion = false
            anim.timingFunction = CAMediaTimingFunction(name: .linear)
            end = start + dur
        default:
            let lanes = mode == .top ? topLanes : bottomLanes
            guard let lane = lanes.firstIndex(where: { $0 <= start }) else { return }
            if mode == .top { topLanes[lane] = start + Self.fixedDuration } else { bottomLanes[lane] = start + Self.fixedDuration }
            let areaH = layoutSize.height * areaFraction
            let rowY = mode == .top ? CGFloat(lane) * laneHeight : areaH - CGFloat(lane + 1) * laneHeight
            position = CGPoint(x: (W - w) / 2, y: rowY + (laneHeight - h) / 2)
            anim = CABasicAnimation(keyPath: "opacity")
            anim.fromValue = 1
            anim.toValue = 1
            anim.beginTime = start
            anim.duration = Self.fixedDuration
            anim.fillMode = .removed
            anim.isRemovedOnCompletion = false
            end = start + Self.fixedDuration
        }

        let image = DanmakuRenderer.draw(measured, scale: view.traitCollection.displayScale)
        let layer = CALayer()
        layer.contents = image.cgImage
        layer.contentsScale = image.scale
        layer.bounds = CGRect(x: 0, y: 0, width: w, height: h)
        layer.anchorPoint = CGPoint(x: 0, y: 0)
        layer.position = position
        // A fixed comment is only seen while its animation holds it at full opacity.
        if mode != .scroll { layer.opacity = 0 }
        add(layer, anim: anim, end: end, bottom: position.y + h)
    }

    private func add(_ layer: CALayer, anim: CAAnimation, end: Double, bottom: CGFloat) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.add(anim, forKey: "d")
        view.container.addSublayer(layer)
        CATransaction.commit()
        active.append(Active(layer: layer, end: end, bottom: bottom))
    }

    /// Takes off the comments that reach below `y`, and only those.
    private func removeBelow(_ y: CGFloat) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        active.removeAll { a in
            guard a.bottom > y else { return false }
            a.layer.removeFromSuperlayer()
            return true
        }
        CATransaction.commit()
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
/// Measuring and drawing are apart: a comment is measured to find it a lane, and drawn only if it
/// gets one.
enum DanmakuRenderer {
    /// A comment that has been measured and not drawn yet. Finding it a lane needs only its size.
    struct Measured {
        fileprivate let text: String
        fileprivate let attributes: [NSAttributedString.Key: Any]
        fileprivate let near: CGFloat
        fileprivate let far: CGFloat
        fileprivate let pad: CGFloat
        /// In points, shadows included: the size of the picture `draw` makes.
        let size: CGSize
    }

    static func measure(_ text: String, fontSize: CGFloat, color: UInt32) -> Measured? {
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
        return Measured(text: s, attributes: attributes, near: near, far: far, pad: pad, size: canvas)
    }

    static func draw(_ m: Measured, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        // Comment colours are plain sRGB. Left to itself the renderer may pick an extended-range
        // bitmap on a wide-colour display: twice the memory per comment, for nothing.
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: m.size, format: format).image { ctx in
            let cg = ctx.cgContext
            let origin = CGPoint(x: m.pad, y: m.pad)
            let text = m.text as NSString
            cg.setShadow(offset: CGSize(width: 0, height: m.near / 2), blur: m.far, color: UIColor(white: 0, alpha: 0.45).cgColor)
            text.draw(at: origin, withAttributes: m.attributes)
            cg.setShadow(offset: CGSize(width: 0, height: m.near / 2), blur: m.near * 2, color: UIColor(white: 0, alpha: 0.7).cgColor)
            text.draw(at: origin, withAttributes: m.attributes)
        }
    }

    /// The comment's own colour. Near-black would vanish into its dark shadow, so it draws white.
    private static func fill(_ color: UInt32) -> UIColor {
        let r = Double((color >> 16) & 0xFF), g = Double((color >> 8) & 0xFF), b = Double(color & 0xFF)
        guard 0.299 * r + 0.587 * g + 0.114 * b >= 60 else { return .white }
        return UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }
}
