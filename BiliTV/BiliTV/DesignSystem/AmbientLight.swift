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
/// A change of light is a true cross-fade: each new light fades in over the ones before it, which
/// stay until they are covered. (Swapping one layer for another by identity dropped the old light
/// in a single frame, and the whole screen blinked to black on every move of focus.)
struct AmbientBackdrop: View {
    /// 0…1. Use about 0.6 behind a hero and 0.35 behind dense grids.
    var intensity: Double = 0.45

    private struct Layer: Identifiable {
        let id: Int
        let source: AmbientLight.Source
    }

    @Environment(AmbientLight.self) private var light: AmbientLight?
    /// Oldest first; the last one is the current light, the others are still being covered by it.
    @State private var layers: [Layer] = []
    @State private var serial = 0
    /// False once the light has been cleared: everything fades to the dark background.
    @State private var isLit = false

    var body: some View {
        ZStack {
            Theme.Palette.background
            ZStack {
                ForEach(layers) { layer in
                    // Once a light is fully in, the ones beneath it are covered and can go.
                    AmbientLayer(source: layer.source) { layers.removeAll { $0.id < layer.id } }
                }
            }
            .opacity(isLit ? intensity : 0)
            // Fade to black toward the bottom so lower rows sit on darkness, as in the prototype.
            LinearGradient(stops: [.init(color: .black.opacity(0.2), location: 0),
                                   .init(color: .black.opacity(0.52), location: 0.42),
                                   .init(color: .black.opacity(0.9), location: 0.78),
                                   .init(color: .black, location: 1)],
                           startPoint: .top, endPoint: .bottom)
            // Fine grain over the whole room: texture, and it breaks up the colour steps a TV shows
            // in a slow gradient.
            Grain()
        }
        .onChange(of: light?.source, initial: true) { _, source in show(source) }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func show(_ source: AmbientLight.Source?) {
        guard let source else {
            withAnimation(Theme.Motion.ambient) { isLit = false }
            return
        }
        // Lights from before a clear are invisible by now.
        if !isLit { layers = [] }
        if layers.last?.source != source {
            serial += 1
            layers.append(Layer(id: serial, source: source))
        }
        if !isLit { withAnimation(Theme.Motion.ambient) { isLit = true } }
    }
}

/// One light: the artwork, blurred and evened ahead of time (`ImagePipeline.backdrop(for:)`), with
/// a soft wash of its colour, opaque, fading in once it has arrived. It loads the artwork itself
/// rather than through `RemoteImage`, whose placeholder would show as a grey flash.
private struct AmbientLayer: View {
    let source: AmbientLight.Source
    /// Called when the light has fully faded in.
    let onArrival: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?
    @State private var isIn = false

    var body: some View {
        ZStack {
            // A base that is opaque for certain, so removing the covered lights changes nothing on screen.
            Color.black
            if let image { StretchedImage(image: image, drifts: !reduceMotion) }
            RadialGradient(colors: [Self.even(source.tint).opacity(0.28), .clear],
                           center: UnitPoint(x: 0.68, y: 0.3), startRadius: 0, endRadius: 760)
        }
        .clipped()
        .opacity(isIn ? 1 : 0)
        .task {
            if let url = source.imageURL {
                image = await ImagePipeline.shared.backdrop(for: url)
            }
            withAnimation(Theme.Motion.ambient, completionCriteria: .removed) { isIn = true } completion: { onArrival() }
        }
    }

    /// The tint at one brightness and a moderate saturation, like the backdrop under it, so the wash
    /// changes colour from cover to cover but never how bright it is.
    private static func even(_ tint: Color) -> Color {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(tint).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return Color(hue: h, saturation: min(max(s, 0.35), 0.55), brightness: 0.85)
    }
}

/// A small picture stretched over the whole screen with linear filtering. SwiftUI's `Image` scaled
/// that far draws each pixel as a square block, whatever its interpolation.
///
/// `drifts` moves the picture very slowly (a scale and a shift there and back over a minute), so a
/// room that is not changing still feels alive. Core Animation runs it in the render server: it
/// costs the main thread nothing. Every light shares one clock, so a light fading in over another
/// is at the same point of the drift.
private struct StretchedImage: UIViewRepresentable {
    let image: UIImage
    let drifts: Bool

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

    /// The start of the drift's clock, shared by every light.
    private static let epoch = CACurrentMediaTime()

    func makeUIView(context: Context) -> View {
        let view = View()
        if drifts {
            let drift = CABasicAnimation(keyPath: "transform")
            drift.fromValue = CATransform3DIdentity
            drift.toValue = CATransform3DConcat(CATransform3DMakeScale(1.08, 1.08, 1), CATransform3DMakeTranslation(-30, 12, 0))
            drift.duration = 30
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
