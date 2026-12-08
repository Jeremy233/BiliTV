import AVFoundation
import Observation
import UIKit
import BiliKit

/// 人像防挡 (SPEC 6.14): on a part whose video has a person mask, danmaku pass behind the people in
/// the picture. An invisible subview of the danmaku view that masks the view's `container` with the
/// mask frame of the moment, so only the danmaku are masked: the subtitles and the transport bar
/// are elsewhere.
///
/// A display link of its own follows the picture's clock (the item's timebase, read with the
/// CoreMedia calls rather than the item's getters): each refresh it works out the video time the
/// next screen shows, at the playback rate, and puts that moment's frame in the mask. Fetching,
/// decoding and drawing frames happen off the main thread in ``DanmakuMaskTrack``; a refresh is a
/// lookup and, when the frame changes, a contents swap. When there is no frame for the moment (no
/// mask, not loaded yet after a seek, the data ended) the danmaku are simply not masked.
@MainActor
final class DanmakuMaskView: UIView {
    /// A new item began in the player (`PlaybackSession.begin`): follow its part.
    static func begin(on danmaku: DanmakuView, player: AVPlayer, aid: Int?, cid: Int?) {
        let view = danmaku.subviews.lazy.compactMap { $0 as? DanmakuMaskView }.first ?? DanmakuMaskView(in: danmaku)
        view.begin(item: player.currentItem, aid: aid, cid: cid)
    }

    /// The player is closing: stop watching its item before the item can go. An item freed while
    /// it is still key-value observed ends the app.
    static func end(on danmaku: DanmakuView) {
        for view in danmaku.subviews.compactMap({ $0 as? DanmakuMaskView }) { view.end() }
    }

    private func end() {
        videoObservation?.invalidate()
        videoObservation = nil
        item = nil
        timebase = nil
        track = nil
        link?.invalidate()
        link = nil
        show(nil)
    }

    private weak var danmaku: DanmakuView?
    private var track: DanmakuMaskTrack?
    private weak var item: AVPlayerItem?
    private var timebase: CMTimebase?
    /// The video's size, once the item knows it.
    private var video = CGSize.zero
    private var videoObservation: NSKeyValueObservation?
    private var link: CADisplayLink?
    /// The container's mask: the frame's bitmap over the picture, opaque bands around it.
    private let maskLayer = CALayer()
    private let frameLayer = CALayer()
    private let bandsLayer = CAShapeLayer()
    private var shown: CGImage?
    private var layoutKey: [CGFloat] = []
    #if DEBUG
    /// `-danmakuMaskShow`: a light veil over the picture except where the mask's people are, for
    /// screenshots and for checking the mask against the people in a video.
    private let preview: CALayer? = LaunchOptions.flag("-danmakuMaskShow") ? CALayer() : nil
    private var lastReport = CACurrentMediaTime()
    private var lastLog = CACurrentMediaTime()
    #endif

    private init(in danmaku: DanmakuView) {
        self.danmaku = danmaku
        super.init(frame: danmaku.bounds)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        isUserInteractionEnabled = false
        backgroundColor = .clear
        let still = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "path": NSNull()]
        [maskLayer, frameLayer, bandsLayer].forEach { $0.actions = still }
        frameLayer.contentsGravity = .resize
        bandsLayer.fillRule = .evenOdd
        bandsLayer.fillColor = UIColor.black.cgColor
        maskLayer.addSublayer(bandsLayer)
        maskLayer.addSublayer(frameLayer)
        #if DEBUG
        // UI tests read what the mask is doing from here.
        isAccessibilityElement = true
        accessibilityIdentifier = "player.danmakuMask"
        if let preview {
            preview.actions = still
            preview.contentsGravity = .resize
            preview.opacity = 0.6
            layer.addSublayer(preview)
        }
        #endif
        danmaku.addSubview(self)
        observeSettings()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func begin(item: AVPlayerItem?, aid: Int?, cid: Int?) {
        if item !== self.item {
            self.item = item
            timebase = nil
            video = .zero
            videoObservation = item?.observe(\.presentationSize, options: [.initial, .new]) { [weak self] item, _ in
                let size = item.presentationSize
                DispatchQueue.main.async { self?.video = size }
            }
        }
        // Another quality of the same part, a retry or new stream addresses: keep what is loaded.
        guard track?.cid != cid || track?.aid != aid else { return }
        if let aid, let cid, cid > 0 {
            track = DanmakuMaskTrack(aid: aid, cid: cid, service: DanmakuMaskSource.current)
        } else {
            track = nil
        }
        show(nil)
        update()
    }

    /// Whether to mask now: the setting and danmaku are on, the player is on screen, and the part
    /// may have a mask. With 人像防挡 off nothing is fetched and no display link runs.
    private var isActive: Bool {
        let settings = SettingsStore.shared.danmaku
        return settings.enabled && settings.avoidPeople && window != nil && track != nil && track?.phase != .unavailable
    }

    private func update() {
        if isActive {
            guard link == nil else { return }
            let link = CADisplayLink(target: DanmakuMaskLinkTarget(self), selector: #selector(DanmakuMaskLinkTarget.step(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
        } else {
            link?.invalidate()
            link = nil
            show(nil)
        }
        report()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        update()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutKey = []
    }

    /// Any change to the danmaku settings, from 设置 or from the player's menu.
    private func observeSettings() {
        withObservationTracking {
            _ = SettingsStore.shared.danmaku
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                self?.update()
                self?.observeSettings()
            }
        }
    }

    // MARK: - Each refresh

    fileprivate func step(_ link: CADisplayLink) {
        let began = CACurrentMediaTime()
        guard let track, track.phase != .unavailable else {
            update()
            return
        }
        // The item gets its timebase once it is attached to the player; a closed session has no item.
        if item == nil { timebase = nil } else if timebase == nil { timebase = item?.timebase }
        guard let timebase, danmaku?.isHidden == false else {
            show(nil)
            return
        }
        let now = CMTimebaseGetTime(timebase).seconds
        guard now.isFinite else {
            show(nil)
            return
        }
        // 0 while paused or waiting for data.
        let rate = CMTimebaseGetRate(timebase)
        let t = DanmakuMaskTimeline.time(now, rate: rate, delay: max(0, link.targetTimestamp - began))
        track.follow(t, rate: rate)
        layOut(viewBox: track.viewBox)
        show(track.image(at: t))
        track.stats.refresh(CACurrentMediaTime() - began)
        #if DEBUG
        if began - lastReport > 1 {
            lastReport = began
            report()
        }
        if began - lastLog > 10 {
            lastLog = began
            print("[DanmakuMask] cid \(track.cid): \(track.stats.summary)")
        }
        #endif
    }

    /// Masks the container with `image`, or takes the mask off.
    private func show(_ image: CGImage?) {
        guard image !== shown else { return }
        let masking = (image == nil) != (shown == nil)
        shown = image
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frameLayer.contents = image
        if masking { danmaku?.container.mask = image == nil ? nil : maskLayer }
        #if DEBUG
        preview?.contents = image
        #endif
        CATransaction.commit()
        if masking { report() }
    }

    /// The picture is the video aspect-fitted into the player's view; the mask's viewBox is fitted
    /// into the picture (SVG's `xMidYMid meet`). Danmaku outside it, over letterbox bands, stay.
    private func layOut(viewBox: CGRect) {
        guard let danmaku, let overlay = danmaku.superview else { return }
        let key = [bounds.width, bounds.height, video.width, video.height, viewBox.width, viewBox.height]
        guard key != layoutKey else { return }
        layoutKey = key
        let screen = overlay.bounds
        let picture = convert(video.width > 0 && video.height > 0 ? AVMakeRect(aspectRatio: video, insideRect: screen) : screen, from: overlay)
        let frame = AVMakeRect(aspectRatio: viewBox.size, insideRect: picture)
        let bands = CGMutablePath()
        bands.addRect(danmaku.container.bounds)
        // A point of overlap with the bitmap, so no seam shows between the two.
        bands.addRect(frame.insetBy(dx: 1, dy: 1))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskLayer.frame = danmaku.container.bounds
        bandsLayer.frame = maskLayer.bounds
        bandsLayer.path = bands
        frameLayer.frame = frame
        #if DEBUG
        preview?.frame = frame
        #endif
        CATransaction.commit()
    }

    /// The debug build's accessibility value: what the mask is doing, and what it costs.
    private func report() {
        #if DEBUG
        let settings = SettingsStore.shared.danmaku
        let state = !(settings.enabled && settings.avoidPeople) ? "off" : shown != nil ? "masking" : track?.phase.rawValue ?? "unavailable"
        accessibilityValue = track.map { "\(state) · \($0.stats.summary)" } ?? state
        #endif
    }
}

/// The display link's target, so the link (which keeps its target) does not keep the view.
private final class DanmakuMaskLinkTarget: NSObject {
    private weak var view: DanmakuMaskView?

    init(_ view: DanmakuMaskView) { self.view = view }

    @objc func step(_ link: CADisplayLink) {
        MainActor.assumeIsolated {
            if let view { view.step(link) } else { link.invalidate() }
        }
    }
}
