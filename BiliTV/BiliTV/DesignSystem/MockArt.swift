import SwiftUI
import UIKit

/// Procedural placeholder artwork for the mock catalog, so `-useMocks` screens look intentional.
///
/// URLs: `mock://cover/<n>` (16:9), `mock://poster/<n>` (2:3), `mock://avatar/<n>` (1:1).
/// Bilibili's size suffix (`@672w_378h_1c.webp`) may follow the number and is ignored.
enum MockArt {
    private struct Scene {
        let sky: [UInt32]
        let sun: (x: Double, y: Double, r: Double, color: UInt32)?
        /// Ridges, far to near: top colour, bottom colour, base line and amplitude as fractions of the height.
        let ridges: [(UInt32, UInt32, Double, Double)]
        /// Horizon, top colour, bottom colour, reflection colour.
        var water: (Double, UInt32, UInt32, UInt32)? = nil
        var stars = 0
    }

    private static let scenes: [Scene] = [
        Scene(sky: [0x1B1B3A, 0x6E2F5E, 0xE8825A, 0xF6C177], sun: (0.62, 0.60, 0.085, 0xFFE0A8),
              ridges: [(0x3A2550, 0x2A1B3D, 0.66, 0.10), (0x241634, 0x1A1028, 0.705, 0.06)],
              water: (0.70, 0x4A2E58, 0x0E0A1C, 0xFFD9A0)),
        Scene(sky: [0x0E2A47, 0x2F6F8F, 0x9FD3DC, 0xE8F4F2], sun: (0.28, 0.30, 0.06, 0xFFFFFF),
              ridges: [(0x5E8FA3, 0x3F6F85, 0.52, 0.16), (0x2F5568, 0x1F3C4C, 0.66, 0.14), (0x14303D, 0x0B1D26, 0.82, 0.10)]),
        Scene(sky: [0x2B1326, 0x8E3B2E, 0xE98A3C, 0xF7CE7A], sun: (0.5, 0.42, 0.10, 0xFFF1C1),
              ridges: [(0xB5542D, 0x8E3E22, 0.62, 0.07), (0x7A3119, 0x5E2617, 0.74, 0.09), (0x3A170D, 0x2A0F08, 0.88, 0.08)]),
        Scene(sky: [0x0C1F17, 0x1F4D3A, 0x7FB77E, 0xE9F5C9], sun: (0.7, 0.26, 0.05, 0xFFFDE8),
              ridges: [(0x4E8C63, 0x356B4A, 0.50, 0.12), (0x2A5A3D, 0x1D4330, 0.64, 0.12), (0x12301F, 0x0A1D13, 0.80, 0.10)]),
        Scene(sky: [0x2B1535, 0x8A3A78, 0xF2789F, 0xFFC3A0], sun: (0.40, 0.58, 0.09, 0xFFE7C7),
              ridges: [(0x5B2A63, 0x44204D, 0.66, 0.05)], water: (0.68, 0x8A4A86, 0x1B0E26, 0xFFE7C7)),
        Scene(sky: [0x0A1020, 0x1B2B52, 0x3E5C96], sun: (0.22, 0.22, 0.055, 0xEAF2FF),
              ridges: [(0xC9D8F2, 0x8FA6CF, 0.60, 0.12), (0x7D93BE, 0x51648F, 0.72, 0.10), (0x2B3857, 0x151D33, 0.86, 0.08)], stars: 70),
        Scene(sky: [0x070B24, 0x1B1E57, 0x4B3B8F, 0xC06C9B], sun: (0.74, 0.25, 0.085, 0xFDF6E3),
              ridges: [(0x2A2466, 0x1B1746, 0.69, 0.07), (0x14113A, 0x0C0A26, 0.715, 0.04)],
              water: (0.72, 0x3A2F7A, 0x070B1C, 0xFDF6E3), stars: 110),
        Scene(sky: [0x10243A, 0x2E6A86, 0xF3C98B, 0xFFE9C4], sun: (0.7, 0.6, 0.075, 0xFFF3D6),
              ridges: [(0x2D5873, 0x20425A, 0.68, 0.05)], water: (0.69, 0x2E6A86, 0x0A1A26, 0xFFF3D6)),
        Scene(sky: [0x08131A, 0x17343C, 0x3E6B5A], sun: (0.3, 0.2, 0.045, 0xF2F7D8),
              ridges: [(0x2F5E4A, 0x1E4334, 0.58, 0.13), (0x17362A, 0x0E241B, 0.72, 0.11), (0x081510, 0x040A08, 0.86, 0.09)], stars: 60),
        Scene(sky: [0x3A1C12, 0xB4612F, 0xF0B56A, 0xFBE3B0], sun: (0.74, 0.34, 0.07, 0xFFF6D8),
              ridges: [(0xC97A3E, 0x9A552A, 0.58, 0.09), (0x8A4A24, 0x5F3018, 0.72, 0.08), (0x3F1F10, 0x241008, 0.87, 0.07)]),
        Scene(sky: [0x1C3A6B, 0x5E93D1, 0xCFE4F7, 0xFFFFFF], sun: (0.8, 0.2, 0.06, 0xFFFFFF),
              ridges: [(0xE8F1FB, 0xB9CEEA, 0.56, 0.15), (0xA9C0E2, 0x7C97C4, 0.72, 0.11), (0x3E557F, 0x22314F, 0.9, 0.06)]),
        Scene(sky: [0x1A1030, 0x5B2A63, 0xF29E6D], sun: (0.3, 0.34, 0.08, 0xFFD9A0),
              ridges: [(0x3A2046, 0x2A1634, 0.6, 0.12), (0x140B1E, 0x0A0612, 0.78, 0.10)]),
    ]

    static func render(url: URL, maxPixel: Int) -> LoadedImage? {
        let digits = url.lastPathComponent.prefix { $0.isNumber }
        let seed = Int(digits) ?? 0
        let aspect: CGFloat = switch url.host {
        case "poster": 2.0 / 3.0
        case "avatar": 1
        default: 16.0 / 9.0
        }
        let longest = CGFloat(max(64, min(maxPixel, 1280)))
        let size = aspect >= 1 ? CGSize(width: longest, height: (longest / aspect).rounded())
                               : CGSize(width: (longest * aspect).rounded(), height: longest)
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Core Graphics has its origin at the bottom left; draw with a top-left origin like the prototype.
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        draw(scenes[abs(seed) % scenes.count], seed: seed, in: context, size: size)
        guard let image = context.makeImage() else { return nil }
        return LoadedImage(image: UIImage(cgImage: image), tint: ImagePipeline.tint(of: image))
    }

    private static func cg(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
        CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    private static func verticalGradient(_ context: CGContext, colors: [CGColor], from y0: CGFloat, to y1: CGFloat) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil) else { return }
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: y0), end: CGPoint(x: 0, y: y1),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    private static func draw(_ scene: Scene, seed: Int, in context: CGContext, size: CGSize) {
        let w = size.width, h = size.height, unit = w / 640
        var state = UInt32(truncatingIfNeeded: seed &* 2_654_435_761) | 1
        func random() -> Double {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Double(state) / 4_294_967_296
        }

        verticalGradient(context, colors: scene.sky.map { cg($0) }, from: 0, to: h)

        for _ in 0..<scene.stars {
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.3 + random() * 0.65))
            let r = (0.5 + random()) * unit
            context.fillEllipse(in: CGRect(x: random() * w - r, y: random() * h * 0.6 - r, width: r * 2, height: r * 2))
        }

        var sunCenter: CGPoint?
        var sunRadius: CGFloat = 0
        if let sun = scene.sun {
            let center = CGPoint(x: sun.x * w, y: sun.y * h), radius = sun.r * h
            if let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: [cg(sun.color, alpha: 0.75), cg(sun.color, alpha: 0.26), cg(sun.color, alpha: 0)] as CFArray,
                                     locations: [0, 0.35, 1]) {
                context.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius * 4.4, options: [])
            }
            context.setFillColor(cg(sun.color))
            context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            sunCenter = center
            sunRadius = radius
        }

        func ridge(_ r: (UInt32, UInt32, Double, Double)) {
            let base = r.2 * h, amp = r.3 * h
            let phase = [random() * 6.28, random() * 6.28, random() * 6.28]
            let freq = [0.6 + random() * 0.7, 1.8 + random() * 1.2, 4 + random() * 3]
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: h))
            for i in 0...120 {
                let t = Double(i) / 120 * 6.28
                let y = base - amp * (0.62 * sin(freq[0] * t + phase[0]) + 0.28 * sin(freq[1] * t + phase[1]) + 0.1 * sin(freq[2] * t + phase[2]))
                path.addLine(to: CGPoint(x: w * CGFloat(i) / 120, y: y))
            }
            path.addLine(to: CGPoint(x: w, y: h))
            path.closeSubpath()
            context.saveGState()
            context.addPath(path)
            context.clip()
            verticalGradient(context, colors: [cg(r.0), cg(r.1)], from: base - amp, to: h)
            context.restoreGState()
        }

        if let water = scene.water {
            scene.ridges.forEach(ridge)
            let y0 = water.0 * h
            context.saveGState()
            context.clip(to: CGRect(x: 0, y: y0, width: w, height: h - y0))
            verticalGradient(context, colors: [cg(water.1), cg(water.2)], from: y0, to: h)
            context.restoreGState()
            if let sunCenter {
                for k in 0..<7 {
                    let y = y0 + (CGFloat(k) + 0.6) * (h - y0) / 8.5, half = sunRadius * (2.6 - CGFloat(k) * 0.26)
                    context.setFillColor(cg(water.3, alpha: 0.75 - CGFloat(k) * 0.08))
                    context.fill(CGRect(x: sunCenter.x - half, y: y, width: half * 2, height: max(1.5, 3 * unit)))
                }
            }
        } else {
            scene.ridges.forEach(ridge)
        }

        // Vignette, so captions and badges over the art stay legible.
        if let vignette = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: [CGColor(red: 0, green: 0, blue: 0, alpha: 0), CGColor(red: 0, green: 0, blue: 0, alpha: 0.42)] as CFArray,
                                     locations: [0, 1]) {
            let center = CGPoint(x: w / 2, y: h / 2)
            context.drawRadialGradient(vignette, startCenter: center, startRadius: min(w, h) * 0.5, endCenter: center,
                                       endRadius: max(w, h) * 0.72, options: [.drawsAfterEndLocation])
        }
    }
}
