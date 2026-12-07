import SwiftUI
import UIKit
import BiliKit

// The only file of the live feature that touches the danmaku renderer in `Features/Player/`
// (`DanmakuView`, `DanmakuRenderer`, `DanmakuSettings`).
//
// That renderer plays comments on a video's timeline and loads them in six-minute segments; live
// comments arrive one at a time and have no timeline. Until it takes a real-time feed, this file
// schedules live comments on the wall clock in lanes of its own and borrows everything else: the
// bitmaps (font, outline, colour), the container view and the viewer's danmaku settings. To move
// live danmaku onto the shared renderer, replace the inside of `LiveDanmakuLayer` and keep its calls:
// `view`, `isEnabled`, `setEnabled(_:)`, `show(_:)`, `setPaused(_:)` and `clear()`.

/// Live danmaku on screen: scrolling comments in lanes; top and bottom comments held for four seconds.
@MainActor
final class LiveDanmakuLayer {
    let view = DanmakuView()

    private enum Placement { case scroll, top, bottom }

    /// A comment waiting for a lane: measured, and drawn only when it gets one. In a busy room most
    /// never do, and drawing each on arrival kept the main thread busy with pictures nobody saw.
    private struct Waiting {
        let measured: DanmakuRenderer.Measured
        let placement: Placement
        let arrived: CFTimeInterval
    }

    private struct Lane {
        let start: CFTimeInterval
        let width: CGFloat
        let speed: Double
    }

    private var settings = DanmakuSettings.load()
    private var waiting: [Waiting] = []
    private var onScreen: [(layer: CALayer, end: CFTimeInterval)] = []
    private var scrollLanes: [Lane?] = []
    private var topLanes: [CFTimeInterval] = []
    private var bottomLanes: [CFTimeInterval] = []
    private var laneHeight: CGFloat = 0
    private var size: CGSize = .zero
    private var sweeper: Task<Void, Never>?
    private var isPaused = false

    private static let fixedDuration = 4.0
    /// A comment that finds no free lane this long after it arrived is dropped: live chat moves on.
    private static let maxWait = 2.0
    private static let maxWaiting = 40
    private static let laneGap = 24.0

    init() {
        view.container.opacity = Float(settings.opacity)
        view.isHidden = !settings.enabled
    }

    var isEnabled: Bool { settings.enabled }

    /// Turns danmaku on or off everywhere: the setting is the one the video player uses, kept by
    /// `SettingsStore`. Written past it, the stored value and the store's drifted apart, and the
    /// store's next save put back whatever it held.
    func setEnabled(_ on: Bool) {
        settings.enabled = on
        SettingsStore.shared.danmaku.enabled = on
        view.isHidden = !on
        if !on { clear() }
    }

    func show(_ danmaku: LiveDanmaku) {
        guard settings.enabled, !isPaused else { return }
        relayoutIfNeeded()
        guard size.width > 0 else { return }
        let fontSize = (baseFontSize * settings.fontScale).rounded()
        guard let measured = DanmakuRenderer.measure(danmaku.text, fontSize: fontSize, color: danmaku.color) else { return }
        let placement: Placement = switch danmaku.mode {
        case 4: .bottom
        case 5: .top
        default: .scroll
        }
        waiting.append(Waiting(measured: measured, placement: placement, arrived: CACurrentMediaTime()))
        if waiting.count > Self.maxWaiting { waiting.removeFirst(waiting.count - Self.maxWaiting) }
        drain()
        if sweeper == nil {
            sweeper = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(250))
                    guard let self else { return }
                    if self.drain() { self.sweeper = nil; return }
                }
            }
        }
    }

    /// Freezes the comments with the picture. Playing again starts from the live edge, so the frozen
    /// comments go and new ones follow.
    func setPaused(_ paused: Bool) {
        guard paused != isPaused else { return }
        isPaused = paused
        let container = view.container
        if paused {
            let now = containerTime
            container.speed = 0
            container.timeOffset = now
        } else {
            clear()
            container.speed = 1
            container.timeOffset = 0
            container.beginTime = 0
        }
    }

    func clear() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        onScreen.forEach { $0.layer.removeFromSuperlayer() }
        CATransaction.commit()
        onScreen.removeAll()
        waiting.removeAll()
        for i in scrollLanes.indices { scrollLanes[i] = nil }
        for i in topLanes.indices { topLanes[i] = 0 }
        for i in bottomLanes.indices { bottomLanes[i] = 0 }
    }

    // MARK: - Lanes

    /// The container's clock: the media clock, except that it stands still while paused.
    private var containerTime: CFTimeInterval { view.container.convertTime(CACurrentMediaTime(), from: nil) }

    /// Bilibili's standard size ("25") on a 1920-point screen, as in the video player.
    private var baseFontSize: CGFloat { 44 * max(0.5, size.width / 1920) }

    private func relayoutIfNeeded() {
        let bounds = view.bounds.size
        guard bounds != size, bounds.width > 0 else { return }
        size = bounds
        laneHeight = (baseFontSize * settings.fontScale).rounded() * 1.3
        let count = max(1, Int(size.height * settings.area.fraction / laneHeight))
        scrollLanes = Array(repeating: nil, count: count)
        topLanes = Array(repeating: 0, count: count)
        bottomLanes = Array(repeating: 0, count: count)
        clear()
    }

    /// Places what fits, drops what waited too long and removes what has left the screen.
    /// True when nothing is left to look after.
    @discardableResult
    private func drain() -> Bool {
        let now = containerTime
        CATransaction.begin(); CATransaction.setDisableActions(true)
        onScreen.removeAll { item in
            guard item.end < now - 0.2 else { return false }
            item.layer.removeFromSuperlayer()
            return true
        }
        CATransaction.commit()
        guard !isPaused else { return false }
        let wallClock = CACurrentMediaTime()
        waiting = waiting.filter { item in
            wallClock - item.arrived <= Self.maxWait && !place(item, at: now)
        }
        return waiting.isEmpty && onScreen.isEmpty
    }

    private func place(_ item: Waiting, at now: CFTimeInterval) -> Bool {
        if settings.maxOnScreen > 0, onScreen.count >= settings.maxOnScreen { return false }
        let w = item.measured.size.width, h = item.measured.size.height
        let position: CGPoint
        let animation: CABasicAnimation
        let end: CFTimeInterval

        switch item.placement {
        case .scroll:
            // Every comment crosses in the same time, as in the video player: long ones move faster.
            let duration = settings.scrollDuration
            let speed = Double(size.width + w) / duration
            guard let lane = freeScrollLane(at: now, width: w, speed: speed) else { return false }
            scrollLanes[lane] = Lane(start: now, width: w, speed: speed)
            position = CGPoint(x: size.width, y: CGFloat(lane) * laneHeight + (laneHeight - h) / 2)
            animation = CABasicAnimation(keyPath: "position.x")
            animation.fromValue = size.width
            animation.toValue = -w
            animation.duration = duration
            animation.fillMode = .both
            animation.timingFunction = CAMediaTimingFunction(name: .linear)
            end = now + duration
        case .top, .bottom:
            let lanes = item.placement == .top ? topLanes : bottomLanes
            guard let lane = lanes.firstIndex(where: { $0 <= now }) else { return false }
            if item.placement == .top { topLanes[lane] = now + Self.fixedDuration } else { bottomLanes[lane] = now + Self.fixedDuration }
            let area = size.height * settings.area.fraction
            let row = item.placement == .top ? CGFloat(lane) * laneHeight : area - CGFloat(lane + 1) * laneHeight
            position = CGPoint(x: (size.width - w) / 2, y: row + (laneHeight - h) / 2)
            animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = 1
            animation.toValue = 1
            animation.duration = Self.fixedDuration
            animation.fillMode = .removed
            end = now + Self.fixedDuration
        }

        // It has a lane: now the picture and its layer are worth making.
        let image = DanmakuRenderer.draw(item.measured, scale: view.traitCollection.displayScale)
        let layer = CALayer()
        layer.contents = image.cgImage
        layer.contentsScale = image.scale
        layer.bounds = CGRect(x: 0, y: 0, width: w, height: h)
        layer.anchorPoint = .zero
        layer.position = position
        if item.placement != .scroll { layer.opacity = 0 }
        animation.beginTime = now
        animation.isRemovedOnCompletion = false
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.add(animation, forKey: "live")
        view.container.addSublayer(layer)
        CATransaction.commit()
        onScreen.append((layer, end))
        return true
    }

    /// A lane is free when the previous comment's tail is in and the new one cannot catch it up.
    private func freeScrollLane(at now: CFTimeInterval, width: CGFloat, speed: Double) -> Int? {
        let screen = Double(size.width)
        for (i, previous) in scrollLanes.enumerated() {
            guard let p = previous else { return i }
            let elapsed = now - p.start
            let tailIn = p.speed * elapsed >= Double(p.width) + Self.laneGap
            let previousLeaves = p.start + (screen + Double(p.width)) / p.speed
            if tailIn && now + screen / speed >= previousLeaves { return i }
        }
        return nil
    }
}

/// Hosts the danmaku view of a ``LiveDanmakuLayer`` in SwiftUI.
struct LiveDanmakuOverlay: UIViewRepresentable {
    let danmaku: LiveDanmakuLayer

    func makeUIView(context: Context) -> DanmakuView { danmaku.view }
    func updateUIView(_ view: DanmakuView, context: Context) {}
}
