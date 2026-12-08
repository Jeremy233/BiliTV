import SwiftUI
import Observation
import simd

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
/// The light is a smooth field of colour: twelve colours sampled from the focused cover
/// (`ImagePipeline.ambientColours(for:)`), evened to one brightness, spread over the screen and
/// fading to black toward the bottom, so lower rows sit on darkness. A change of light moves each of
/// the twelve colours to its new value. Cross-dissolving blurred covers, as before, showed two
/// pictures at once halfway through, and several when focus moved quickly: a muddy double exposure.
/// A field of colour has no shapes to double, and a change that arrives halfway through another
/// carries on from the colours on screen.
///
/// Core Animation draws all of it (`AmbientFieldView`): the field is a picture of a few dozen pixels
/// stretched over the screen, and a change is that picture replaced thirty times a second. As a
/// SwiftUI `MeshGradient` whose colours animated, every frame of every change (1.6 s, after every
/// rest of focus) was drawn again at 4K: the page's whole graph was updated on the main thread for
/// each frame, and the main thread then waited for a free 4K surface, so focus moved at half the
/// frame rate while the light changed (measured on the Apple TV, 2026-12-06).
struct AmbientBackdrop: View {
    /// 0…1. Use about 0.6 behind a hero and 0.35 behind dense grids.
    var intensity: Double = 0.45

    @Environment(AmbientLight.self) private var light: AmbientLight?
    /// Nil once the light has been cleared: everything fades to the dark background.
    @State private var colours: [SIMD3<Float>]?

    var body: some View {
        AmbientFieldLayer(colours: colours, intensity: intensity)
            .task(id: light?.source) { await follow(light?.source) }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func follow(_ source: AmbientLight.Source?) async {
        guard let source else {
            colours = nil
            return
        }
        var next = AmbientField.flat(source.tint)
        if let url = source.imageURL, let sampled = await ImagePipeline.shared.ambientColours(for: url) { next = sampled }
        guard !Task.isCancelled else { return }
        colours = next
    }
}

/// The geometry of the ambient field: four columns by three rows of colours over the screen.
enum AmbientField {
    static let columns = 4
    static let rows = 3
    static let points: [SIMD2<Float>] = (0..<rows).flatMap { row in
        (0..<columns).map { column in SIMD2(Float(column) / Float(columns - 1), Float(row) / Float(rows - 1)) }
    }

    /// The light changing with focus: slow, so the room never flickers. Its strength changing as
    /// focus crosses into or out of a hero is quicker.
    static let changeDuration: CFTimeInterval = 1.6
    static let intensityDuration: CFTimeInterval = 0.6

    /// A field of one colour, for a source without artwork, at the evened brightness.
    static func flat(_ tint: Color) -> [SIMD3<Float>] {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(tint).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        UIColor(hue: h, saturation: min(max(s, 0.35), 0.55), brightness: 0.55, alpha: 1).getRed(&red, green: &green, blue: &blue, alpha: &a)
        return Array(repeating: SIMD3(Float(red), Float(green), Float(blue)), count: columns * rows)
    }

    /// The size of the picture the field is drawn into, before it is stretched over the screen. The
    /// field is smooth: at 120 screen pixels to one of these, no step can be seen.
    static let width = 32
    static let height = 18

    /// For each column of the picture, the first of the four colours it mixes and their weights: a
    /// smooth curve through the colours of a row (Catmull-Rom, the ends repeated).
    private static let across = weights(count: columns, samples: width)
    /// The same down the picture, through the rows.
    private static let down = weights(count: rows, samples: height)
    /// How much light is left at each row of the picture under the fade to black toward the bottom.
    private static let light: [Float] = (0..<height).map { 1 - shade(at: (Float($0) + 0.5) / Float(height)) }

    private static func weights(count: Int, samples: Int) -> [(first: Int, w: (Float, Float, Float, Float))] {
        (0..<samples).map { sample in
            let t = (Float(sample) + 0.5) / Float(samples) * Float(count - 1)
            let i = min(max(Int(t.rounded(.down)), 0), count - 2)
            let f = min(max(t - Float(i), 0), 1)
            return (i - 1, ((-f + 2 * f * f - f * f * f) / 2, (2 - 5 * f * f + 3 * f * f * f) / 2,
                            (f + 4 * f * f - 3 * f * f * f) / 2, (-f * f + f * f * f) / 2))
        }
    }

    /// How much of the light the fade to black takes away at this height (0 top … 1 bottom).
    private static func shade(at y: Float) -> Float {
        let stops: [(Float, Float)] = [(0, 0.2), (0.42, 0.52), (0.78, 0.9), (1, 1)]
        for (lower, upper) in zip(stops, stops.dropFirst()) where y <= upper.0 {
            return lower.1 + (upper.1 - lower.1) * (y - lower.0) / (upper.0 - lower.0)
        }
        return 1
    }

    /// The field as it is on screen, red, green and blue for each pixel of the small picture: the
    /// twelve colours spread smoothly between their points, at `intensity`, under the fade to black
    /// toward the bottom. Nil colours are darkness.
    ///
    /// Plain loops over plain numbers: this runs on the main thread at every change of light, and
    /// written with closures and vectors it took 27 ms of a debug build's frame on the Apple TV.
    static func pixels(_ colours: [SIMD3<Float>]?, intensity: Double) -> [Float] {
        var out = [Float](repeating: 0, count: width * height * 3)
        guard let colours, colours.count == columns * rows, intensity > 0 else { return out }
        var source = [Float](repeating: 0, count: columns * rows * 3)
        for i in 0..<(columns * rows) {
            source[i * 3] = colours[i].x; source[i * 3 + 1] = colours[i].y; source[i * 3 + 2] = colours[i].z
        }
        // Each row of colours spread across first, then the rows down.
        var spread = [Float](repeating: 0, count: rows * width * 3)
        source.withUnsafeBufferPointer { source in
            spread.withUnsafeMutableBufferPointer { spread in
                for row in 0..<rows {
                    for x in 0..<width {
                        let (first, w) = across[x]
                        let c0 = (row * columns + max(first, 0)) * 3, c1 = (row * columns + first + 1) * 3
                        let c2 = (row * columns + first + 2) * 3, c3 = (row * columns + min(first + 3, columns - 1)) * 3
                        for channel in 0..<3 {
                            spread[(row * width + x) * 3 + channel] = source[c0 + channel] * w.0 + source[c1 + channel] * w.1
                                + source[c2 + channel] * w.2 + source[c3 + channel] * w.3
                        }
                    }
                }
            }
        }
        spread.withUnsafeBufferPointer { spread in
            out.withUnsafeMutableBufferPointer { out in
                for y in 0..<height {
                    let (first, w) = down[y]
                    let r0 = max(first, 0) * width * 3, r1 = (first + 1) * width * 3
                    let r2 = (first + 2) * width * 3, r3 = min(first + 3, rows - 1) * width * 3
                    let level = Float(intensity) * light[y]
                    for i in 0..<(width * 3) {
                        let value = spread[r0 + i] * w.0 + spread[r1 + i] * w.1 + spread[r2 + i] * w.2 + spread[r3 + i] * w.3
                        out[y * width * 3 + i] = min(max(value, 0), 1) * level
                    }
                }
            }
        }
        return out
    }

    /// The picture of `pixels` (see `pixels(_:intensity:)`).
    static func image(_ pixels: [Float]) -> CGImage? {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        pixels.withUnsafeBufferPointer { pixels in
            bytes.withUnsafeMutableBufferPointer { bytes in
                for i in 0..<(width * height) {
                    for channel in 0..<3 { bytes[i * 4 + channel] = UInt8(min(max(pixels[i * 3 + channel], 0), 1) * 255 + 0.5) }
                }
            }
        }
        return bytes.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
        }
    }
}

/// `AmbientFieldView` in SwiftUI.
private struct AmbientFieldLayer: UIViewRepresentable {
    let colours: [SIMD3<Float>]?
    let intensity: Double

    func makeUIView(context: Context) -> AmbientFieldView { AmbientFieldView() }

    func updateUIView(_ view: AmbientFieldView, context: Context) {
        view.show(colours, intensity: intensity)
    }
}

/// The ambient field on screen: a small picture stretched over the view with linear filtering, with
/// fine grain over it. The grain is a small tile of noise repeated at 5 %: texture, and it breaks up
/// the colour steps a TV shows in a slow gradient.
///
/// A change starts from what is on screen now and goes in steps, thirty a second, each a new picture
/// (`step()`). It is not an animation the render server runs. The field lies under everything, so
/// each frame of its change has the whole 4K screen composed again; an animation in the render
/// server did that sixty times a second for 1.6 s whatever else went on, and a move of focus during
/// it took a frame longer (4 frames for 3 in the grid of 首页, measured on the Apple TV, 2026-12-06).
/// Steps from the main thread wait while the main thread is busy with a move, which nobody sees in a
/// change this slow, and at thirty a second cost a move nothing that could be measured.
final class AmbientFieldView: UIView {
    private let field = CALayer()
    private let grain = CALayer()
    private var colours: [SIMD3<Float>]?
    private var intensity = 0.0
    /// The change under way: from these pixels to those, since `began`, over `duration`.
    private var from = AmbientField.pixels(nil, intensity: 0)
    private var to = AmbientField.pixels(nil, intensity: 0)
    private var began: CFTimeInterval = 0
    private var duration: CFTimeInterval = 0
    /// Ticks while a change is under way.
    private var steps: CADisplayLink?
    private static let stepsPerSecond: Float = 30

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .black
        field.contentsGravity = .resize
        field.magnificationFilter = .linear
        field.isOpaque = true
        field.contents = AmbientField.image(to)
        layer.addSublayer(field)
        grain.backgroundColor = UIColor(patternImage: Self.tile).cgColor
        grain.opacity = 0.05
        layer.addSublayer(grain)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        field.frame = bounds
        grain.frame = bounds
        CATransaction.commit()
    }

    func show(_ colours: [SIMD3<Float>]?, intensity: Double) {
        guard colours != self.colours || intensity != self.intensity else { return }
        // New colours take their time; the same light growing stronger or weaker is quicker.
        let time = colours != self.colours ? AmbientField.changeDuration : AmbientField.intensityDuration
        self.colours = colours
        self.intensity = intensity
        let now = CACurrentMediaTime()
        from = current(at: now)
        to = AmbientField.pixels(colours, intensity: intensity)
        began = now
        duration = time
        guard steps == nil else { return }
        // Off screen there is nobody to see the change: it is done at once.
        guard window != nil else { return finish() }
        let steps = CADisplayLink(target: self, selector: #selector(step))
        steps.preferredFrameRateRange = CAFrameRateRange(minimum: Self.stepsPerSecond, maximum: Self.stepsPerSecond,
                                                         preferred: Self.stepsPerSecond)
        steps.add(to: .main, forMode: .common)
        self.steps = steps
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // The display link holds this view: a change does not outlive the view's time on screen.
        if window == nil { finish() }
    }

    @objc private func step() {
        let now = CACurrentMediaTime()
        guard now < began + duration else { return finish() }
        draw(current(at: now))
    }

    /// Ends the change under way with its last picture.
    private func finish() {
        steps?.invalidate()
        steps = nil
        duration = 0
        draw(to)
    }

    private func draw(_ pixels: [Float]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        field.contents = AmbientField.image(pixels)
        CATransaction.commit()
    }

    /// The pixels on screen at `time`: part of the way through a change, a mix of its two ends.
    private func current(at time: CFTimeInterval) -> [Float] {
        guard duration > 0, time < began + duration else { return to }
        let progress = Self.easeInOut(Float((time - began) / duration))
        var mixed = from
        to.withUnsafeBufferPointer { to in
            mixed.withUnsafeMutableBufferPointer { mixed in
                for i in 0..<mixed.count { mixed[i] += (to[i] - mixed[i]) * progress }
            }
        }
        return mixed
    }

    /// Ease-in-ease-out, the cubic Bézier (0.42, 0) (0.58, 1) of Core Animation's curve of that name, at `x`.
    private static func easeInOut(_ x: Float) -> Float {
        func bezier(_ t: Float, _ a: Float, _ b: Float) -> Float { 3 * (1 - t) * (1 - t) * t * a + 3 * (1 - t) * t * t * b + t * t * t }
        var low: Float = 0, high: Float = 1
        for _ in 0..<16 {
            let middle = (low + high) / 2
            if bezier(middle, 0.42, 0.58) < x { low = middle } else { high = middle }
        }
        return bezier((low + high) / 2, 0, 1)
    }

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

extension View {
    /// Draws the ambient light behind this screen, edge to edge.
    func ambientBackground(intensity: Double = 0.45) -> some View {
        background { AmbientBackdrop(intensity: intensity) }
    }
}
