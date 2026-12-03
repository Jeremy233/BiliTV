// Draws every BiliTV brand image into the asset catalogue: the layered app icon (Home Screen and
// App Store), the Top Shelf images and the launch logo. Everything is drawn here with CoreGraphics,
// so the artwork can be tuned and regenerated; no artwork or fonts come from anywhere else.
//
// Regenerate every image (paths are found from this file, so run it from anywhere; a few seconds):
//
//   swift -O scripts/brand/draw-brand.swift
//
// Pass a directory to also write previews there: the flat icon at full size, the icon at Home
// Screen size among plain tiles, each layer on a checkerboard, parallax frames, the Top Shelf and the
// launch screen as the device shows them.
//
//   swift -O scripts/brand/draw-brand.swift /tmp/brand-preview
//
// The mark (SPEC 7): a ground of near-black blue lit by magenta light (back layer); a glass screen
// (middle layer); a white play triangle straddling the screen's left edge, with three round-ended
// comment lines of different lengths in lanes to its right, the top one flying in past the screen's
// edge (front layer). The lines are danmaku.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Drawing kit

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func hex(_ v: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
            blue: CGFloat(v & 0xFF) / 255, alpha: alpha)
}
func white(_ alpha: CGFloat) -> CGColor { CGColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha) }
func black(_ alpha: CGFloat) -> CGColor { CGColor(srgbRed: 0, green: 0, blue: 0, alpha: alpha) }

func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: sRGB, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
}

/// A bitmap drawn in points with a top-left origin, 16 bits per channel until it is written.
final class Canvas {
    let ctx: CGContext
    let size: CGSize
    init(_ width: CGFloat, _ height: CGFloat, scale: CGFloat, opaque: Bool = false) {
        size = CGSize(width: width, height: height)
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
        ctx = CGContext(data: nil, width: Int((width * scale).rounded()), height: Int((height * scale).rounded()),
                        bitsPerComponent: 16, bytesPerRow: 0, space: sRGB,
                        bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)!
        ctx.translateBy(x: 0, y: height * scale)
        ctx.scaleBy(x: scale, y: -scale)
        ctx.interpolationQuality = .high
    }
    var bounds: CGRect { CGRect(origin: .zero, size: size) }
    var image: CGImage { ctx.makeImage()! }

    /// Draws `body` in a coordinate space moved to `origin` and scaled by `scale`.
    func placed(at origin: CGPoint, scale: CGFloat, _ body: () -> Void) {
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: scale, y: scale)
        body()
        ctx.restoreGState()
    }
    func fill(_ path: CGPath, _ color: CGColor) {
        ctx.addPath(path); ctx.setFillColor(color); ctx.fillPath()
    }
    func fill(_ path: CGPath, _ g: CGGradient, from a: CGPoint, to b: CGPoint) {
        ctx.saveGState(); ctx.addPath(path); ctx.clip()
        ctx.drawLinearGradient(g, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }
    func stroke(_ path: CGPath, _ g: CGGradient, from a: CGPoint, to b: CGPoint, width: CGFloat) {
        ctx.saveGState(); ctx.addPath(path); ctx.setLineWidth(width); ctx.replacePathWithStrokedPath(); ctx.clip()
        ctx.drawLinearGradient(g, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }
    /// A radial gradient stretched horizontally by `stretch`; beyond `radius` it keeps its last colour.
    func radial(_ g: CGGradient, at centre: CGPoint, radius: CGFloat, stretch: CGFloat = 1) {
        ctx.saveGState()
        ctx.translateBy(x: centre.x, y: centre.y); ctx.scaleBy(x: stretch, y: 1)
        ctx.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: radius,
                               options: [.drawsAfterEndLocation])
        ctx.restoreGState()
    }
    /// The soft shadow of `path` without the path itself: the path is drawn far off the canvas and
    /// its shadow is thrown back into place. Offsets and blur are in the current units.
    func shadow(of path: CGPath, dy: CGFloat, blur: CGFloat, _ color: CGColor) {
        let unit = ctx.ctm.a, far: CGFloat = 100_000
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: far * unit, height: -dy * unit), blur: blur * unit, color: color)
        ctx.translateBy(x: -far, y: 0)
        ctx.addPath(path); ctx.setFillColor(black(1)); ctx.fillPath()
        ctx.restoreGState()
    }
    func draw(_ image: CGImage, in rect: CGRect) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY); ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }
}

func roundedRect(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
}
/// A line with round ends from x0 to x1, centred on y.
func capsule(_ x0: CGFloat, _ x1: CGFloat, y: CGFloat, width t: CGFloat) -> CGPath {
    roundedRect(CGRect(x: x0, y: y - t / 2, width: x1 - x0, height: t), t / 2)
}
/// A right-pointing triangle with rounded corners: left edge at x, vertical centre cy.
func playTriangle(x: CGFloat, cy: CGFloat, height h: CGFloat, width w: CGFloat, corner r: CGFloat) -> CGPath {
    let pts = [CGPoint(x: x, y: cy - h / 2), CGPoint(x: x + w, y: cy), CGPoint(x: x, y: cy + h / 2)]
    let p = CGMutablePath()
    p.move(to: CGPoint(x: x, y: cy))
    for i in 0..<3 { p.addArc(tangent1End: pts[i], tangent2End: pts[(i + 1) % 3], radius: r) }
    p.closeSubpath()
    return p
}

/// Writes an 8-bit PNG. Everything is drawn at 16 bits and rounded once here, without dithering.
func writePNG(_ image: CGImage, to url: URL) {
    let opaque = image.alphaInfo == .noneSkipLast
    let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: sRGB, bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    guard CGImageDestinationFinalize(dest) else { fatalError("cannot write \(url.path)") }
}

// MARK: - The mark, in icon points
//
// The icon is 400x240 pt. tvOS keeps the outer 15 pt left and right and 9 pt top and bottom as bleed
// for the parallax; the front layer stays 27 pt or more inside that (x 49...358, y 72...168).

let iconSize = CGSize(width: 400, height: 240)
let screenRect = CGRect(x: 97, y: 52, width: 242, height: 136)
let screenRadius: CGFloat = 22
let triangle = playTriangle(x: 49, cy: 120, height: 112, width: 97, corner: 12)
let commentWidth: CGFloat = 17
let comments = [capsule(235, 358, y: 81, width: commentWidth),
                capsule(170, 239, y: 120, width: commentWidth),
                capsule(219, 308, y: 159, width: commentWidth)]
let glyph: CGPath = {
    let p = CGMutablePath()
    ([triangle] + comments).forEach { p.addPath($0) }
    return p
}()
/// The extent of screen and glyph together, for placing the mark elsewhere.
let markBounds = CGRect(x: 49, y: 52, width: 309, height: 136)
let lightCentre = CGPoint(x: 219, y: 122)

/// Magenta light: hot at the centre, through violet into transparent. The opacity falls off as
/// 1 - smoothstep, so the light has no visible rim. `strength` scales the opacity.
func lightGradient(strength: CGFloat = 1) -> CGGradient {
    let ramp: [(CGFloat, UInt32)] = [(0, 0xE23A80), (0.32, 0xA42476), (0.66, 0x3D1763), (1, 0x1A1240)]
    func colour(_ t: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
        let i = max(0, min(ramp.count - 2, ramp.lastIndex { $0.0 <= t } ?? 0))
        let (t0, c0) = ramp[i], (t1, c1) = ramp[i + 1], f = (t - t0) / (t1 - t0)
        func ch(_ v: UInt32, _ shift: UInt32) -> CGFloat { CGFloat((v >> shift) & 0xFF) / 255 }
        return (ch(c0, 16) + (ch(c1, 16) - ch(c0, 16)) * f, ch(c0, 8) + (ch(c1, 8) - ch(c0, 8)) * f, ch(c0, 0) + (ch(c1, 0) - ch(c0, 0)) * f)
    }
    let stops = (0...24).map { k -> (CGFloat, CGColor) in
        let t = CGFloat(k) / 24, (r, g, b) = colour(t)
        let fade = 1 - t * t * (3 - 2 * t)
        return (t, CGColor(srgbRed: r, green: g, blue: b, alpha: strength * fade))
    }
    return gradient(stops)
}
let light = lightGradient()
/// Near-black blue. Flat: a slow gradient this dark would show steps on a TV (the images are not
/// dithered, which would make the large ones several times bigger).
let ground = hex(0x06081F)

func drawGround(_ c: Canvas, _ rect: CGRect) {
    c.ctx.setFillColor(ground); c.ctx.fill(rect)
}

/// The glass screen, a faint halo of the light around it, and the glyph's shadow falling on it.
/// The shadow lives on this layer, so in the parallax the glyph lifts off it.
func drawScreen(_ c: Canvas) {
    let body = roundedRect(screenRect, screenRadius)
    c.shadow(of: body, dy: 0, blur: 26, hex(0xFF5C9A, 0.18))
    c.fill(body, gradient([(0, white(0.20)), (1, white(0.06))]),
           from: CGPoint(x: 0, y: screenRect.minY), to: CGPoint(x: 0, y: screenRect.maxY))
    c.stroke(roundedRect(screenRect.insetBy(dx: 0.75, dy: 0.75), screenRadius - 0.75),
             gradient([(0, white(0.65)), (0.4, white(0.18)), (1, white(0.07))]),
             from: CGPoint(x: screenRect.minX, y: screenRect.minY), to: CGPoint(x: screenRect.maxX, y: screenRect.maxY),
             width: 1.5)
    c.shadow(of: glyph, dy: 5, blur: 10, black(0.35))
}

func drawGlyph(_ c: Canvas) { c.fill(glyph, white(1)) }

func iconBack(_ c: Canvas) {
    drawGround(c, c.bounds)
    c.radial(light, at: lightCentre, radius: 210, stretch: 1.3)
}

// MARK: - Wordmark
//
// "BiliTV" in monoline strokes with round ends, the same vocabulary as the comment lines.
// Units: cap height 1 between stroke centre lines; the origin is the top of the B's stem.

let wordStroke: CGFloat = 0.16
let wordmark: (lines: CGPath, dots: [CGPoint], dotRadius: CGFloat, bounds: CGRect) = {
    let p = CGMutablePath(), half = wordStroke / 2
    // B: one continuous outline, the lower bowl wider than the upper.
    let mid: CGFloat = 0.47, r1 = mid / 2, r2 = (1 - mid) / 2, s1: CGFloat = 0.30, s2: CGFloat = 0.33
    p.move(to: CGPoint(x: 0, y: mid))
    p.addLine(to: CGPoint(x: s2, y: mid))
    p.addArc(center: CGPoint(x: s2, y: mid + r2), radius: r2, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
    p.addLine(to: CGPoint(x: 0, y: 1))
    p.addLine(to: CGPoint(x: 0, y: 0))
    p.addLine(to: CGPoint(x: s1, y: 0))
    p.addArc(center: CGPoint(x: s1, y: r1), radius: r1, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
    p.closeSubpath()
    // i l i: x-height 0.70, dots as wide as a little more than the stroke, topped at cap height.
    let xTop: CGFloat = 0.30, dotRadius = wordStroke * 0.6
    let i1: CGFloat = 0.925, l: CGFloat = 1.275, i2: CGFloat = 1.625
    for x in [i1, i2] { p.move(to: CGPoint(x: x, y: xTop)); p.addLine(to: CGPoint(x: x, y: 1)) }
    p.move(to: CGPoint(x: l, y: 0)); p.addLine(to: CGPoint(x: l, y: 1))
    // T and V
    let t: CGFloat = 2.27, tHalf: CGFloat = 0.30, v: CGFloat = 3.2, vHalf: CGFloat = 0.32
    p.move(to: CGPoint(x: t - tHalf, y: 0)); p.addLine(to: CGPoint(x: t + tHalf, y: 0))
    p.move(to: CGPoint(x: t, y: 0)); p.addLine(to: CGPoint(x: t, y: 1))
    p.move(to: CGPoint(x: v - vHalf, y: 0)); p.addLine(to: CGPoint(x: v, y: 1)); p.addLine(to: CGPoint(x: v + vHalf, y: 0))
    let dotY = -half + dotRadius
    let outline = p.copy(strokingWithWidth: wordStroke, lineCap: .round, lineJoin: .round, miterLimit: 4).boundingBoxOfPath
    return (p, [CGPoint(x: i1, y: dotY), CGPoint(x: i2, y: dotY)], dotRadius, outline)
}()

/// Draws the wordmark with its cap height `cap` and the top-left of its outline at `origin`.
func drawWordmark(_ c: Canvas, at origin: CGPoint, cap: CGFloat, _ color: CGColor) {
    c.placed(at: CGPoint(x: origin.x - wordmark.bounds.minX * cap, y: origin.y - wordmark.bounds.minY * cap), scale: cap) {
        c.ctx.addPath(wordmark.lines)
        c.ctx.setLineWidth(wordStroke); c.ctx.setLineCap(.round); c.ctx.setLineJoin(.round)
        c.ctx.setStrokeColor(color); c.ctx.strokePath()
        c.ctx.setFillColor(color)
        for d in wordmark.dots {
            c.ctx.fillEllipse(in: CGRect(x: d.x - wordmark.dotRadius, y: d.y - wordmark.dotRadius,
                                         width: wordmark.dotRadius * 2, height: wordmark.dotRadius * 2))
        }
    }
}

// MARK: - Top Shelf
//
// Composed once on the wide stage, 2320x720 pt; the 1920x720 image is its middle. The lockup (mark
// and name) sits in the light; faint comments stream through the lanes around it, cut by the edges as
// if flying in and out of the picture. The mark is scaled so its comment lines are drawn with the
// wordmark's pen.

let stageSize = CGSize(width: 2320, height: 720)
let shelfCap: CGFloat = 120
let shelfMarkScale = wordStroke * shelfCap / commentWidth
let shelfGap: CGFloat = 84
let shelfCentreY: CGFloat = 350

/// Comments in stage points: lane centre y, pen width, opacity at the light, and [x0, x1] spans.
/// Away from the light they fade (see drawTopShelf).
let shelfComments: [(y: CGFloat, width: CGFloat, alpha: CGFloat, spans: [(CGFloat, CGFloat)])] = [
    (118, 14, 0.30, [(260, 560), (1240, 1330), (1700, 2060)]),
    (196, 19, 0.42, [(-20, 150), (620, 930), (1450, 1570), (2150, 2350)]),
    (307, 19, 0.42, [(2020, 2220)]),
    (350, 19, 0.42, [(180, 560)]),
    (393, 19, 0.42, [(1760, 2010)]),
    (504, 19, 0.42, [(380, 470), (1000, 1380), (1880, 2300)]),
    (582, 14, 0.30, [(-30, 300), (760, 900), (1500, 1810)]),
]

func drawTopShelf(_ c: Canvas) {
    drawGround(c, c.bounds)
    c.placed(at: CGPoint(x: (c.size.width - stageSize.width) / 2, y: 0), scale: 1) {
        let markW = markBounds.width * shelfMarkScale
        let wordW = wordmark.bounds.width * shelfCap, wordH = wordmark.bounds.height * shelfCap
        let left = stageSize.width / 2 - (markW + shelfGap + wordW) / 2
        let markOrigin = CGPoint(x: left - markBounds.minX * shelfMarkScale,
                                 y: shelfCentreY - markBounds.midY * shelfMarkScale)
        let lit = CGPoint(x: markOrigin.x + lightCentre.x * shelfMarkScale, y: shelfCentreY)
        c.radial(light, at: lit, radius: 340, stretch: 2.4)
        // The comments are lit by the same light: full strength beside the mark, a third at the edges.
        c.ctx.saveGState()
        c.ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        for lane in shelfComments {
            for (x0, x1) in lane.spans { c.fill(capsule(x0, x1, y: lane.y, width: lane.width), white(lane.alpha)) }
        }
        c.ctx.setBlendMode(.destinationIn)
        c.radial(gradient([(0, black(1)), (0.25, black(1)), (1, black(0.3))]), at: lit, radius: 380, stretch: 3.4)
        c.ctx.endTransparencyLayer()
        c.ctx.restoreGState()
        c.placed(at: markOrigin, scale: shelfMarkScale) {
            drawScreen(c)
            drawGlyph(c)
        }
        drawWordmark(c, at: CGPoint(x: left + markW + shelfGap, y: shelfCentreY - wordH / 2), cap: shelfCap, white(0.96))
    }
}

// MARK: - Launch logo
//
// Centred on LaunchBackground (black, like the app's stage): the mark in its own light, fading out
// to transparent well inside the image.

let launchSize = CGSize(width: 960, height: 560)
let launchMarkScale: CGFloat = 1.25

func drawLaunchLogo(_ c: Canvas) {
    let origin = CGPoint(x: launchSize.width / 2 - markBounds.midX * launchMarkScale,
                         y: launchSize.height / 2 - markBounds.midY * launchMarkScale)
    c.radial(lightGradient(strength: 0.85), at: CGPoint(x: origin.x + lightCentre.x * launchMarkScale, y: launchSize.height / 2),
             radius: 270, stretch: 1.7)
    c.placed(at: origin, scale: launchMarkScale) {
        drawScreen(c)
        drawGlyph(c)
    }
}

// MARK: - Writing the catalogue

let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let catalog = repo.appendingPathComponent("BiliTV/BiliTV/Resources/Assets.xcassets")
let brand = catalog.appendingPathComponent("App Icon & Top Shelf Image.brandassets")

struct IconLayers { let back, middle, front: CGImage }

func renderIcon(scale: CGFloat) -> IconLayers {
    let back = Canvas(iconSize.width, iconSize.height, scale: scale, opaque: true)
    iconBack(back)
    let middle = Canvas(iconSize.width, iconSize.height, scale: scale)
    drawScreen(middle)
    let front = Canvas(iconSize.width, iconSize.height, scale: scale)
    drawGlyph(front)
    return IconLayers(back: back.image, middle: middle.image, front: front.image)
}

func writeStack(_ name: String, scales: [(suffix: String, scale: CGFloat)]) {
    for (suffix, scale) in scales {
        let layers = renderIcon(scale: scale)
        for (layer, image) in [("Back", layers.back), ("Middle", layers.middle), ("Front", layers.front)] {
            let dir = brand.appendingPathComponent("\(name).imagestack/\(layer).imagestacklayer/Content.imageset")
            writePNG(image, to: dir.appendingPathComponent("\(layer.lowercased())\(suffix).png"))
        }
    }
}

func shelfImage(width: CGFloat, scale: CGFloat) -> CGImage {
    let c = Canvas(width, stageSize.height, scale: scale, opaque: true)
    drawTopShelf(c)
    return c.image
}

func launchLogo(scale: CGFloat) -> CGImage {
    let c = Canvas(launchSize.width, launchSize.height, scale: scale)
    drawLaunchLogo(c)
    return c.image
}

writeStack("App Icon", scales: [("", 1), ("@2x", 2)])
writeStack("App Icon - App Store", scales: [("", 3.2)])
for (name, width) in [("Top Shelf Image", CGFloat(1920)), ("Top Shelf Image Wide", 2320)] {
    for (suffix, scale) in [("", CGFloat(1)), ("@2x", 2)] {
        writePNG(shelfImage(width: width, scale: scale),
                 to: brand.appendingPathComponent("\(name).imageset/shelf\(suffix).png"))
    }
}
for (suffix, scale) in [("", CGFloat(1)), ("@2x", 2)] {
    writePNG(launchLogo(scale: scale), to: catalog.appendingPathComponent("LaunchLogo.imageset/logo\(suffix).png"))
}

// MARK: - Previews

/// The icon as the Home Screen shows it: the central 370x222 pt with rounded corners, layers shifted
/// by a tilt (-1...1 on each axis), `width` pixels wide.
func homeIcon(_ L: IconLayers, width: CGFloat, tilt: CGPoint = .zero) -> CGImage {
    let visible = CGRect(x: 15, y: 9, width: 370, height: 222)
    let c = Canvas(visible.width, visible.height, scale: width / visible.width)
    c.ctx.addPath(roundedRect(c.bounds, 14)); c.ctx.clip()
    for (image, depth) in [(L.back, CGFloat(0.15)), (L.middle, 0.5), (L.front, 1)] {
        let shift = CGPoint(x: tilt.x * 12 * depth, y: tilt.y * 8 * depth)
        c.draw(image, in: CGRect(x: shift.x - visible.minX, y: shift.y - visible.minY, width: iconSize.width, height: iconSize.height))
    }
    return c.image
}

func checkerboard(_ c: Canvas, _ r: CGRect) {
    c.ctx.saveGState(); c.ctx.clip(to: r)
    c.ctx.setFillColor(hex(0x3A3A3E)); c.ctx.fill(r)
    c.ctx.setFillColor(hex(0x2A2A2E))
    for y in stride(from: r.minY, to: r.maxY, by: 10) {
        for x in stride(from: r.minX + ((y - r.minY) / 10).truncatingRemainder(dividingBy: 2) * 10, to: r.maxX, by: 20) {
            c.ctx.fill(CGRect(x: x, y: y, width: 10, height: 10))
        }
    }
    c.ctx.restoreGState()
}

func writePreviews(to dir: URL) {
    let L = renderIcon(scale: 2)
    let flat = Canvas(iconSize.width, iconSize.height, scale: 2, opaque: true)
    [L.back, L.middle, L.front].forEach { flat.draw($0, in: flat.bounds) }
    writePNG(flat.image, to: dir.appendingPathComponent("icon-flat.png"))

    // A Home Screen row: plain tiles standing in for other apps, the icon second, 200 px wide;
    // under it the same at 300 px (unfocused size on a 1080p screen) and 120 px.
    let tiles = [hex(0x1C7CF4), hex(0xF2F2F2), hex(0x2BB24C), hex(0xFF7A1A), hex(0x6E6E73)]
    let row = Canvas(1160, 420, scale: 1, opaque: true)
    row.ctx.setFillColor(hex(0x16161A)); row.ctx.fill(row.bounds)
    for k in 0..<5 {
        let r = CGRect(x: 30 + CGFloat(k) * 226, y: 30, width: 200, height: 120)
        if k == 1 { row.draw(homeIcon(L, width: 200), in: r) } else { row.fill(roundedRect(r, 7.5), tiles[k]) }
    }
    row.draw(homeIcon(L, width: 300), in: CGRect(x: 30, y: 190, width: 300, height: 180))
    row.draw(homeIcon(L, width: 120), in: CGRect(x: 370, y: 190, width: 120, height: 72))
    writePNG(row.image, to: dir.appendingPathComponent("icon-home-row.png"))

    // Layers on a checkerboard with the visible area outlined, then three parallax frames.
    let sheet = Canvas(3 * 420 + 20, 2 * 260 + 20, scale: 1, opaque: true)
    sheet.ctx.setFillColor(hex(0x101012)); sheet.ctx.fill(sheet.bounds)
    for (k, image) in [L.back, L.middle, L.front].enumerated() {
        let r = CGRect(x: 20 + CGFloat(k) * 420, y: 20, width: 400, height: 240)
        checkerboard(sheet, r); sheet.draw(image, in: r)
        sheet.ctx.setStrokeColor(hex(0x00E5FF, 0.6)); sheet.ctx.setLineWidth(1)
        sheet.ctx.stroke(CGRect(x: r.minX + 15, y: r.minY + 9, width: 370, height: 222))
    }
    for (k, tilt) in [CGPoint(x: -1, y: -1), CGPoint(x: 1, y: 1), CGPoint(x: 1, y: -1)].enumerated() {
        sheet.draw(homeIcon(L, width: 400, tilt: tilt), in: CGRect(x: 20 + CGFloat(k) * 420, y: 280, width: 400, height: 240))
    }
    writePNG(sheet.image, to: dir.appendingPathComponent("icon-layers.png"))

    writePNG(shelfImage(width: 1920, scale: 1), to: dir.appendingPathComponent("topshelf.png"))
    writePNG(shelfImage(width: 2320, scale: 1), to: dir.appendingPathComponent("topshelf-wide.png"))

    let launch = Canvas(1920, 1080, scale: 1, opaque: true)
    launch.ctx.setFillColor(black(1)); launch.ctx.fill(launch.bounds)
    launch.draw(launchLogo(scale: 1), in: CGRect(x: (1920 - launchSize.width) / 2, y: (1080 - launchSize.height) / 2,
                                                width: launchSize.width, height: launchSize.height))
    writePNG(launch.image, to: dir.appendingPathComponent("launch.png"))

    let word = Canvas(1200, 400, scale: 1, opaque: true)
    word.ctx.setFillColor(hex(0x05061A)); word.ctx.fill(word.bounds)
    drawWordmark(word, at: CGPoint(x: 100, y: 100), cap: 160, white(0.96))
    writePNG(word.image, to: dir.appendingPathComponent("wordmark.png"))
}

if CommandLine.arguments.count > 1 {
    writePreviews(to: URL(fileURLWithPath: CommandLine.arguments[1]))
}
print("wrote the icon stacks, Top Shelf images and launch logo into Assets.xcassets")
