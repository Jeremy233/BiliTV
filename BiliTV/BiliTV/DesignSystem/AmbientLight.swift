import SwiftUI
import Observation

/// The light the focused artwork casts on the screen.
///
/// The interface itself has no colour: everything on screen is lit by the item in focus. Lockups
/// report themselves here when they gain focus, and ``AmbientBackdrop`` cross-fades to their
/// artwork and tint. One instance per app, in the environment.
@MainActor @Observable
final class AmbientLight {
    struct Source: Equatable {
        var imageURL: URL?
        var tint: Color
    }

    private(set) var source: Source?
    @ObservationIgnored private var pending: Task<Void, Never>?

    /// Called by a lockup when it gains focus. Fast focus travel is debounced so the room does not flicker.
    func focus(imageURL: URL?, tint: Color?) {
        let next = Source(imageURL: imageURL, tint: tint ?? Theme.Palette.accent)
        guard next != source else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: Theme.Motion.ambientDelay)
            guard !Task.isCancelled else { return }
            self?.source = next
        }
    }

    /// Back to darkness, for screens without artwork.
    func clear() {
        pending?.cancel()
        source = nil
    }
}

/// Full-screen backdrop that shows the ambient light. Put it behind a screen's content with
/// ``SwiftUICore/View/ambientBackground(intensity:)``.
///
/// The light is a smooth field of colour: a mesh gradient through twelve colours sampled from the
/// focused cover (`ImagePipeline.ambientColours(for:)`), evened to one brightness. A change of light
/// moves each of the twelve colours to its new value. Cross-dissolving blurred covers, as before,
/// showed two pictures at once halfway through, and several when focus moved quickly: a muddy
/// double exposure. A field of colour has no shapes to double, and a change that arrives halfway
/// through another carries on from the colours on screen.
struct AmbientBackdrop: View {
    /// 0…1. Use about 0.6 behind a hero and 0.35 behind dense grids.
    var intensity: Double = 0.45

    @Environment(AmbientLight.self) private var light: AmbientLight?
    @State private var colours = AmbientField.dark
    /// False once the light has been cleared: everything fades to the dark background.
    @State private var isLit = false

    var body: some View {
        ZStack {
            Theme.Palette.background
            MeshGradient(width: AmbientField.columns, height: AmbientField.rows, points: AmbientField.points,
                         colors: colours, smoothsColors: true)
                .opacity(isLit ? intensity : 0)
            // Fade to black toward the bottom so lower rows sit on darkness.
            LinearGradient(stops: [.init(color: .black.opacity(0.2), location: 0),
                                   .init(color: .black.opacity(0.52), location: 0.42),
                                   .init(color: .black.opacity(0.9), location: 0.78),
                                   .init(color: .black, location: 1)],
                           startPoint: .top, endPoint: .bottom)
            // Fine grain over the whole room: texture, and it breaks up the colour steps a TV shows
            // in a slow gradient.
            Grain()
        }
        .task(id: light?.source) { await follow(light?.source) }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func follow(_ source: AmbientLight.Source?) async {
        guard let source else {
            withAnimation(Theme.Motion.ambient) { isLit = false }
            return
        }
        var next = AmbientField.flat(source.tint)
        if let url = source.imageURL, let sampled = await ImagePipeline.shared.ambientColours(for: url) {
            next = sampled.map { Color(red: Double($0.x), green: Double($0.y), blue: Double($0.z)) }
        }
        guard !Task.isCancelled else { return }
        if isLit {
            withAnimation(Theme.Motion.ambient) { colours = next }
        } else {
            // Out of darkness the field fades in as a whole, already in its colours.
            colours = next
            withAnimation(Theme.Motion.ambient) { isLit = true }
        }
    }
}

/// The geometry of the ambient field: four columns by three rows of colours over the screen.
enum AmbientField {
    static let columns = 4
    static let rows = 3
    static let points: [SIMD2<Float>] = (0..<rows).flatMap { row in
        (0..<columns).map { column in SIMD2(Float(column) / Float(columns - 1), Float(row) / Float(rows - 1)) }
    }
    static let dark = Array(repeating: Color.black, count: columns * rows)

    /// A field of one colour, for a source without artwork, at the evened brightness.
    static func flat(_ tint: Color) -> [Color] {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(tint).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return Array(repeating: Color(hue: h, saturation: min(max(s, 0.35), 0.55), brightness: 0.55), count: columns * rows)
    }
}

/// A picture filling its frame with linear filtering. SwiftUI's `Image` stretched far (a 320-pixel
/// backdrop over a 4K screen) draws each pixel as a square block, whatever its interpolation.
///
/// `drifts` moves the picture very slowly (`scale` and `shift` there and back over `period`
/// seconds), so a room that is not changing still feels alive. Core Animation runs it in the render
/// server: it costs the main thread nothing. Every drifting picture shares one clock, so a light or a
/// hero fading in over another is at the same point of the drift.
struct DriftingImage: UIViewRepresentable {
    let image: UIImage
    var drifts = true
    var scale: CGFloat = 1.08
    var shift = CGSize(width: -30, height: 12)
    var period: CFTimeInterval = 30

    final class View: UIView {
        let picture = CALayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            clipsToBounds = true
            picture.contentsGravity = .resizeAspectFill
            picture.magnificationFilter = .linear
            layer.addSublayer(picture)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.frame = bounds
            CATransaction.commit()
        }
    }

    /// The start of the drift's clock, shared by every drifting picture.
    private static let epoch = CACurrentMediaTime()

    func makeUIView(context: Context) -> View {
        let view = View()
        if drifts {
            let drift = CABasicAnimation(keyPath: "transform")
            drift.fromValue = CATransform3DIdentity
            drift.toValue = CATransform3DConcat(CATransform3DMakeScale(scale, scale, 1),
                                                CATransform3DMakeTranslation(shift.width, shift.height, 0))
            drift.duration = period
            drift.autoreverses = true
            drift.repeatCount = .infinity
            drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            drift.beginTime = Self.epoch
            drift.isRemovedOnCompletion = false
            view.picture.add(drift, forKey: "drift")
        }
        return view
    }

    func updateUIView(_ view: View, context: Context) {
        view.picture.contents = image.cgImage
    }
}

/// Fine film grain over the ambient light: a small tile of noise repeated over the screen at 5 %.
private struct Grain: UIViewRepresentable {
    private static let tile: UIImage = {
        let size = 128
        var noise = [UInt8](repeating: 255, count: size * size * 4)
        var seed: UInt64 = 0x9E3779B97F4A7C15
        for i in 0..<(size * size) {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let v = UInt8(truncatingIfNeeded: seed >> 56)
            noise[i * 4] = v; noise[i * 4 + 1] = v; noise[i * 4 + 2] = v
        }
        let scale = UITraitCollection.current.displayScale
        guard let context = CGContext(data: &noise, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let image = context.makeImage() else { return UIImage() }
        return UIImage(cgImage: image, scale: max(scale, 1), orientation: .up)
    }()

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = UIColor(patternImage: Self.tile)
        view.alpha = 0.05
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

extension View {
    /// Draws the ambient light behind this screen, edge to edge.
    func ambientBackground(intensity: Double = 0.45) -> some View {
        background { AmbientBackdrop(intensity: intensity) }
    }
}
