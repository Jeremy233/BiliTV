import SwiftUI
import UIKit

/// The artwork of a lockup drawn by UIKit: the picture, the chips on it and the progress line, in one
/// platform view. To SwiftUI the whole cover is one view.
///
/// It sits in the label of a focusable button, and at every move of focus SwiftUI checks again
/// everything inside every focusable button on the page (ARCHITECTURE, "Focus"). Built from SwiftUI
/// views (an image with its loading state, two chips, a progress bar, a clip) each cover was a dozen
/// views to check; this one is one.
///
///     CoverArtwork(url: model.coverURL, size: CGSize(width: 410, height: 231), radius: 16,
///                  topLeading: model.badge, bottomTrailing: model.durationText, progress: model.progress)
struct CoverArtwork: UIViewRepresentable {
    let url: URL?
    let size: CGSize
    /// Corner radius; half the side for a circle.
    var radius: CGFloat = Theme.Metrics.coverRadius
    /// Longest side, in pixels, to decode to.
    var maxPixel = 840
    var topLeading: String? = nil
    /// Draws the top-left chip in the accent colour: for "直播中" only.
    var topLeadingIsLive = false
    var topTrailing: String? = nil
    var bottomTrailing: String? = nil
    /// Watched fraction, 0…1, along the bottom edge.
    var progress: Double? = nil
    /// An accent dot at the top right: something new (a followed season with a new episode).
    var dot = false
    /// The live ring of an avatar: the picture inside a still accent ring (SPEC 3.1).
    var ring = false
    /// Called on the main actor when the picture arrives.
    var onLoad: ((LoadedImage) -> Void)? = nil

    func makeUIView(context: Context) -> CoverArtworkView { CoverArtworkView() }

    func updateUIView(_ view: CoverArtworkView, context: Context) {
        view.onLoad = onLoad
        view.show(CoverArtworkView.Content(url: url, maxPixel: maxPixel, radius: radius, topLeading: topLeading,
                                           topLeadingIsLive: topLeadingIsLive, topTrailing: topTrailing,
                                           bottomTrailing: bottomTrailing, progress: progress, dot: dot, ring: ring))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: CoverArtworkView, context: Context) -> CGSize? { size }
}

/// See `CoverArtwork`.
final class CoverArtworkView: UIView {
    struct Content: Equatable {
        var url: URL?
        var maxPixel: Int
        var radius: CGFloat
        var topLeading: String?
        var topLeadingIsLive: Bool
        var topTrailing: String?
        var bottomTrailing: String?
        var progress: Double?
        var dot: Bool
        var ring: Bool
    }

    var onLoad: ((LoadedImage) -> Void)?

    private let picture = CALayer()
    private let track = CALayer()
    private let bar = CALayer()
    private let dotLayer = CALayer()
    private let ringLayer = CAShapeLayer()
    private let topLeadingChip = Chip()
    private let topTrailingChip = Chip()
    private let bottomTrailingChip = Chip()
    private var content: Content?
    private var loading: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        backgroundColor = UIColor(white: 1, alpha: 0.06)
        layer.masksToBounds = true
        layer.cornerCurve = .continuous
        picture.contentsGravity = .resizeAspectFill
        picture.masksToBounds = true
        layer.addSublayer(picture)
        track.backgroundColor = UIColor(white: 1, alpha: 0.24).cgColor
        bar.backgroundColor = UIColor(Theme.Palette.accent).cgColor
        layer.addSublayer(track)
        layer.addSublayer(bar)
        dotLayer.backgroundColor = UIColor(Theme.Palette.accent).cgColor
        layer.addSublayer(dotLayer)
        ringLayer.fillColor = nil
        ringLayer.strokeColor = UIColor(Theme.Palette.accent).cgColor
        ringLayer.lineWidth = 5
        layer.addSublayer(ringLayer)
        for chip in [topLeadingChip, topTrailingChip, bottomTrailingChip] { addSubview(chip) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ next: Content) {
        guard next != content else { return }
        let urlChanged = next.url != content?.url || next.maxPixel != content?.maxPixel
        content = next
        layer.cornerRadius = next.radius
        // A ringed avatar has no placeholder square behind it: the ring is on the clear edge.
        backgroundColor = next.ring ? .clear : UIColor(white: 1, alpha: 0.06)
        topLeadingChip.set(next.topLeading, prominent: next.topLeadingIsLive)
        topTrailingChip.set(next.topTrailing, prominent: false)
        bottomTrailingChip.set(next.bottomTrailing, prominent: false)
        if urlChanged { load(next.url, maxPixel: next.maxPixel) }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let ring = content?.ring == true
        picture.frame = ring ? bounds.insetBy(dx: 11, dy: 11) : bounds
        picture.cornerRadius = ring ? picture.frame.width / 2 : 0
        picture.backgroundColor = ring ? UIColor(white: 1, alpha: 0.06).cgColor : nil
        ringLayer.isHidden = !ring
        ringLayer.path = ring ? UIBezierPath(ovalIn: bounds.insetBy(dx: 2.5, dy: 2.5)).cgPath : nil
        dotLayer.isHidden = content?.dot != true
        dotLayer.frame = CGRect(x: bounds.width - 14 - 18, y: 14, width: 18, height: 18)
        dotLayer.cornerRadius = 9
        if let progress = content?.progress {
            let line = CGRect(x: 0, y: bounds.height - 5, width: bounds.width, height: 5)
            track.frame = line
            bar.frame = CGRect(x: 0, y: line.minY, width: bounds.width * min(1, max(0, progress)), height: 5)
            track.isHidden = false
            bar.isHidden = false
        } else {
            track.isHidden = true
            bar.isHidden = true
        }
        CATransaction.commit()
        let inset: CGFloat = 12
        topLeadingChip.sizeToFit()
        topLeadingChip.frame.origin = CGPoint(x: inset, y: inset)
        topTrailingChip.sizeToFit()
        topTrailingChip.frame.origin = CGPoint(x: bounds.width - inset + 2 - topTrailingChip.frame.width, y: inset - 2)
        bottomTrailingChip.sizeToFit()
        bottomTrailingChip.frame.origin = CGPoint(x: bounds.width - inset - bottomTrailingChip.frame.width,
                                                  y: bounds.height - inset - bottomTrailingChip.frame.height)
    }

    /// A picture in memory shows at once; one that has to load fades in over the placeholder.
    private func load(_ url: URL?, maxPixel: Int) {
        loading?.cancel()
        guard let url else {
            picture.contents = nil
            return
        }
        if let cached = ImagePipeline.shared.cached(for: url, maxPixel: maxPixel) {
            setPicture(cached, fade: false, report: false)
            // Told after the update that made this view, never in it.
            loading = Task { [weak self] in self?.onLoad?(cached) }
            return
        }
        // While a new address loads, the picture it replaces stays.
        loading = Task { [weak self] in
            let result = await ImagePipeline.shared.image(for: url, maxPixel: maxPixel)
            guard let self, !Task.isCancelled, self.content?.url == url, let result else { return }
            setPicture(result, fade: picture.contents == nil, report: true)
        }
    }

    private func setPicture(_ loaded: LoadedImage, fade: Bool, report: Bool) {
        CATransaction.begin()
        if fade {
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.2
            transition.timingFunction = CAMediaTimingFunction(name: .easeOut)
            picture.add(transition, forKey: "fade")
        } else {
            CATransaction.setDisableActions(true)
        }
        picture.contents = loaded.image.cgImage
        CATransaction.commit()
        if report { onLoad?(loaded) }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        picture.contentsScale = window?.screen.scale ?? 2
    }
}

/// A chip on artwork (`TagLabel` in UIKit): white on a dark capsule, or dark on the accent.
private final class Chip: UILabel {
    private static let font = UIFont.monospacedDigitSystemFont(ofSize: 22, weight: .semibold)

    override init(frame: CGRect) {
        super.init(frame: frame)
        font = Self.font
        textAlignment = .center
        layer.masksToBounds = true
        layer.cornerCurve = .continuous
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func set(_ text: String?, prominent: Bool) {
        isHidden = text == nil
        guard let text else { return }
        self.text = text
        textColor = prominent ? UIColor(Theme.Palette.onAccent) : .white
        backgroundColor = prominent ? UIColor(Theme.Palette.accent) : UIColor(white: 0, alpha: 0.6)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let text = super.sizeThatFits(size)
        return CGSize(width: ceil(text.width) + 24, height: 34)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }
}
