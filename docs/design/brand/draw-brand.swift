// Draws every BiliTV brand image from one vector drawing of the mark (SPEC 7): the layered app icon
// (Home Screen and App Store), the two Top Shelf images and the launch logo, into the asset
// catalogue, and the mark itself as mark.svg next to this file. Nothing is downloaded; the only
// outside input is the system fonts (SF Pro, PingFang SC) for the Top Shelf's text.
//
// Regenerate everything (paths are found from this file, so run it from anywhere):
//
//   swift -O docs/design/brand/draw-brand.swift
//
// Pass a directory to also write previews there: the icon flat at full size and at Home Screen size,
// each layer on a checkerboard with the safe zone, parallax frames, the App Store icon, both Top
// Shelf images and the Top Shelf as a 1080p TV shows it, the launch screen, and the mark large.
//
//   swift -O docs/design/brand/draw-brand.swift /private/tmp/brand-preview
//
// The mark is a lowercase b whose counter is a play button: "bili" and "play" in one letter. It is
// drawn as if by one round pen: the stem comes down from a round cap, turns round the heel into the
// bowl, and the bowl runs at an even distance round the counter, an equilateral play triangle with
// rounded corners. Every bend has its inside and outside on one centre, so the stroke stays even.

import AppKit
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

    func fill(_ color: CGColor) { ctx.setFillColor(color); ctx.fill(bounds) }
    func fill(_ path: CGPath, _ color: CGColor) {
        ctx.addPath(path); ctx.setFillColor(color); ctx.fillPath()
    }
    /// The soft shadow of `path` without the path itself: the path is drawn just off the canvas and
    /// its shadow is thrown back into place. Offset and blur are in points. (Thrown from much
    /// farther, at 3.2x for the App Store icon, CoreGraphics drops the shadow.)
    func shadow(of path: CGPath, dy: CGFloat, blur: CGFloat, _ color: CGColor) {
        let unit = ctx.ctm.a, far = 2 * (size.width + size.height)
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
    /// Draws a line of text with its baseline origin at `origin`.
    func draw(_ line: CTLine, at origin: CGPoint) {
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.translateBy(x: origin.x, y: origin.y); ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}

/// Writes an 8-bit PNG. Everything is drawn at 16 bits and rounded once here.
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

// MARK: - Geometry

extension CGPoint {
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: CGPoint, k: CGFloat) -> CGPoint { CGPoint(x: a.x * k, y: a.y * k) }
    var unit: CGPoint { self * (1 / hypot(x, y)) }
    func dot(_ b: CGPoint) -> CGFloat { x * b.x + y * b.y }
    func cross(_ b: CGPoint) -> CGFloat { x * b.y - y * b.x }
}

/// Where the line through `p` along `d` meets the line through `q` along `e`.
func intersection(_ p: CGPoint, _ d: CGPoint, _ q: CGPoint, _ e: CGPoint) -> CGPoint {
    p + d * ((q - p).cross(e) / d.cross(e))
}

/// A closed outline through sharp corners, each rounded by its own radius (0 keeps it sharp),
/// built once as a CGPath and once as SVG path data with true arcs.
struct Outline {
    struct Corner { var point: CGPoint; var radius: CGFloat }
    let corners: [Corner]

    /// For each corner: where its arc starts and ends, its centre, and whether it turns clockwise.
    var arcs: [(start: CGPoint, end: CGPoint, centre: CGPoint, clockwise: Bool)] {
        corners.indices.map { i in
            let p = corners[(i + corners.count - 1) % corners.count].point
            let v = corners[i].point, n = corners[(i + 1) % corners.count].point, r = corners[i].radius
            let clockwise = (v - p).cross(n - v) > 0      // y grows downwards
            guard r > 0 else { return (v, v, v, clockwise) }
            let u1 = (p - v).unit, u2 = (n - v).unit
            let half = acos(max(-1, min(1, u1.dot(u2)))) / 2
            return (v + u1 * (r / tan(half)), v + u2 * (r / tan(half)), v + (u1 + u2).unit * (r / sin(half)), clockwise)
        }
    }

    func path(_ transform: CGAffineTransform = .identity) -> CGPath {
        let p = CGMutablePath(), a = arcs
        p.move(to: a[a.count - 1].end, transform: transform)
        for (i, c) in corners.enumerated() {
            p.addLine(to: a[i].start, transform: transform)
            if c.radius > 0 {
                p.addArc(tangent1End: c.point, tangent2End: corners[(i + 1) % corners.count].point,
                         radius: c.radius, transform: transform)
            }
        }
        p.closeSubpath()
        return p
    }

    var svg: String {
        func n(_ v: CGFloat) -> String {
            let s = String(format: "%.2f", v)
            return s.replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
        }
        func pt(_ q: CGPoint) -> String { "\(n(q.x)) \(n(q.y))" }
        let a = arcs
        var d = "M\(pt(a[a.count - 1].end))"
        var here = a[a.count - 1].end
        for (i, c) in corners.enumerated() {
            if hypot(a[i].start.x - here.x, a[i].start.y - here.y) > 0.005 { d += "L\(pt(a[i].start))" }
            if c.radius > 0 { d += "A\(n(c.radius)) \(n(c.radius)) 0 0 \(a[i].clockwise ? 1 : 0) \(pt(a[i].end))" }
            here = a[i].end
        }
        return d + "Z"
    }

    func moved(by offset: CGPoint) -> Outline {
        Outline(corners: corners.map { Corner(point: $0.point + offset, radius: $0.radius) })
    }
}

// MARK: - The mark
//
// Units: the mark is 1000 high, y grows downwards, the origin is the top-left of the stem.
//
// The counter is an equilateral triangle pointing right, its left side on the stem's inner edge,
// its corners rounded. The bowl's outer edges run parallel to the counter's sides, its nose and
// heel are arcs on the same centres as the counter's corners, and the stem ends in a half circle.
// Optical corrections: the bowl's diagonals are 5 % lighter than the stem, because a near-horizontal
// stroke looks heavier than a vertical one of the same width; where the top of the bowl joins the
// stem it thins to 90 %, so the joint does not darken; in a composition the mark is centred on its
// weight rather than its box (`Mark.opticalCentre`).

enum Mark {
    static let stem: CGFloat = 158
    static let stroke: CGFloat = 150
    static let counterSide: CGFloat = 430       // the counter's vertical side, before rounding
    static let counterRadius: CGFloat = 46
    static let joint: CGFloat = 0.9

    static let shapes: (outer: Outline, counter: Outline) = {
        let t = stem, tb = stroke, r = counterRadius, phi = CGFloat.pi / 6
        let side = counterSide, depth = side / 2 / tan(phi)
        let v1 = CGPoint(x: t, y: 0), v2 = CGPoint(x: t, y: side), v3 = CGPoint(x: t + depth, y: side / 2)
        let alongTop = CGPoint(x: cos(phi), y: sin(phi)), alongBottom = CGPoint(x: cos(phi), y: -sin(phi))
        let outTop = CGPoint(x: sin(phi), y: -cos(phi)), outBottom = CGPoint(x: sin(phi), y: cos(phi))
        let nose = intersection(v1 + outTop * tb, alongTop, v2 + outBottom * tb, alongBottom)
        let heel = intersection(v2 + outBottom * tb, alongBottom, .zero, CGPoint(x: 0, y: 1))
        let joint = CGPoint(x: t, y: -Self.joint * tb / cos(phi))
        let heelRadius = r + (t + tb) / 2
        // The heel's arc sits on the baseline; the stem's top is 1000 above it.
        let heelCorner = Outline(corners: [.init(point: v2 + outBottom * tb, radius: 0), .init(point: heel, radius: heelRadius),
                                           .init(point: CGPoint(x: 0, y: -1000), radius: 0)]).arcs[1]
        let top = heelCorner.centre.y + heelRadius - 1000
        let outer = Outline(corners: [
            .init(point: CGPoint(x: 0, y: top), radius: t / 2),
            .init(point: CGPoint(x: t, y: top), radius: t / 2),
            .init(point: joint, radius: 0),
            .init(point: nose, radius: r + tb),
            .init(point: heel, radius: heelRadius),
        ])
        // Counter-clockwise, against the outline, so it is a hole under either fill rule.
        let counter = Outline(corners: [.init(point: v1, radius: r), .init(point: v2, radius: r), .init(point: v3, radius: r)])
        let down = CGPoint(x: 0, y: -top)
        return (outer.moved(by: down), counter.moved(by: down))
    }()

    static var bounds: CGRect { path().boundingBoxOfPath }
    /// Height of the middle of the counter's vertical side.
    static var counterCentreY: CGFloat {
        let side = shapes.counter.corners
        return (side[0].point.y + side[1].point.y) / 2
    }

    /// The point placed on a composition's centre: from the middle of the box a third of the way
    /// towards the centre of the ink, which lies left (the stem) and low (the bowl).
    static let opticalCentre = CGPoint(x: 285, y: 527)

    /// The mark scaled to `height` points with its optical centre at `centre`.
    static func path(height: CGFloat = 1000, centre: CGPoint? = nil) -> CGPath {
        let k = height / 1000
        let c = centre.map { CGPoint(x: $0.x - opticalCentre.x * k, y: $0.y - opticalCentre.y * k) } ?? .zero
        let tf = CGAffineTransform(translationX: c.x, y: c.y).scaledBy(x: k, y: k)
        let p = CGMutablePath()
        p.addPath(shapes.outer.path(tf)); p.addPath(shapes.counter.path(tf))
        return p
    }

    /// The mark scaled to `height` points with its top-left at `origin`.
    static func path(height: CGFloat, origin: CGPoint) -> CGPath {
        let k = height / 1000
        return path(height: height, centre: CGPoint(x: origin.x + opticalCentre.x * k, y: origin.y + opticalCentre.y * k))
    }

    static var svg: String {
        let b = bounds
        return """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 \(Int(b.width.rounded(.up))) 1000">
          <!-- BiliTV mark, drawn by docs/design/brand/draw-brand.swift. -->
          <path fill="currentColor" d="\(shapes.outer.svg)\(shapes.counter.svg)"/>
        </svg>

        """
    }
}

// MARK: - App icon
//
// 400x240 pt. tvOS crops up to 15 pt left and right and 9 pt top and bottom while the icon moves
// with focus; the mark stays far inside that. Three layers: a pink gradient (back), the mark's
// soft shadow (middle) and the white mark (front), so the mark lifts off the ground in parallax.

enum Icon {
    static let size = CGSize(width: 400, height: 240)
    static let markHeight: CGFloat = 150
    static let centre = CGPoint(x: 200, y: 120)
    static let top: UInt32 = 0xFF8DB3, bottom: UInt32 = 0xF0507E
    static var mark: CGPath { Mark.path(height: markHeight, centre: centre) }

    static func back(_ c: Canvas) {
        c.ctx.drawLinearGradient(gradient([(0, hex(top)), (1, hex(bottom))]), start: .zero,
                                 end: CGPoint(x: 0, y: size.height), options: [])
    }
    static func middle(_ c: Canvas) {
        c.shadow(of: mark, dy: 6, blur: 14, hex(0xB01E52, 0.42))
    }
    static func front(_ c: Canvas) { c.fill(mark, white(1)) }
}

// MARK: - Top Shelf
//
// Black. On the left the mark in pink and the name in white over the line under it; on the right
// the mark again, large, cropped by the edges, a little lighter than the black, its counter on the
// same centre line as the lockup. Composed once on the wide stage, 2320x720 pt; the 1920x720 image is
// its middle, so both show the same thing wherever tvOS crops. The tvOS 26 Home Screen shows the
// stage from about x 280 to 2040, scaled to fill the screen down to the top row of apps, and puts
// the clock over the top right corner (see the tv preview).

enum Shelf {
    static let stage = CGSize(width: 2320, height: 720)
    static let pink = hex(0xFB7299)
    static let nameSize: CGFloat = 112, lineSize: CGFloat = 40
    static let left: CGFloat = 200 + 240        // the lockup's left edge on the stage
    static let centreY: CGFloat = 338
    static let bigHeight: CGFloat = 1400, bigLeft: CGFloat = 1500

    static var nameFont: NSFont { .systemFont(ofSize: nameSize, weight: .bold) }

    static func nameLine() -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: "BiliTV", attributes: [
            .font: nameFont, .foregroundColor: white(0.96),
        ]))
    }
    /// SF Pro for the Latin letter and its spaces, PingFang SC for the Chinese.
    static func taglineLine() -> CTLine {
        let latin = NSFont.systemFont(ofSize: lineSize, weight: .medium)
        let han = NSFont(name: "PingFangSC-Medium", size: lineSize)!
        let s = NSMutableAttributedString()
        for (text, font) in [("在客厅，好好看", han), (" B ", latin), ("站", han)] {
            s.append(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: white(0.68)]))
        }
        return CTLineCreateWithAttributedString(s)
    }

    static func draw(_ c: Canvas) {
        c.fill(black(1))
        c.ctx.saveGState()
        c.ctx.translateBy(x: (c.size.width - stage.width) / 2, y: 0)
        // The large mark: the stem's top, the heel and the nose cut off, the counter level with the
        // lockup.
        let bigTop = centreY - Mark.counterCentreY * bigHeight / 1000
        c.fill(Mark.path(height: bigHeight, origin: CGPoint(x: bigLeft, y: bigTop)), white(0.045))

        let name = nameLine(), tagline = taglineLine()
        let nameBox = CTLineGetBoundsWithOptions(name, .useGlyphPathBounds)
        let lineBox = CTLineGetBoundsWithOptions(tagline, .useGlyphPathBounds)
        let cap = nameFont.capHeight
        let gap: CGFloat = 34                              // from the name's baseline to the line's top
        // The block runs from the name's cap height to the line's baseline; the mark spans it, its
        // round ends overshooting both by 1.5 %, as round letters do.
        let blockHeight = cap + gap + lineBox.maxY
        let blockTop = centreY - blockHeight / 2
        let nameBaseline = blockTop + cap
        let markHeight = blockHeight * 1.03
        let markWidth = Mark.bounds.width * markHeight / 1000
        c.fill(Mark.path(height: markHeight, origin: CGPoint(x: left, y: blockTop - blockHeight * 0.015)), pink)
        let textLeft = left + markWidth + 56
        c.draw(name, at: CGPoint(x: textLeft - nameBox.minX, y: nameBaseline))
        c.draw(tagline, at: CGPoint(x: textLeft - lineBox.minX, y: nameBaseline + gap + lineBox.maxY))
        c.ctx.restoreGState()
    }
}

// MARK: - Launch logo
//
// The white mark, small, on LaunchBackground (black). tvOS centres the image unscaled, so the image
// is the mark's box grown until its optical centre is the image's centre, plus 4 pt all round, in
// whole even points so that centring it on the screen lands on whole pixels.

enum Launch {
    static let markHeight: CGFloat = 112
    static var size: CGSize {
        let k = markHeight / 1000, b = Mark.bounds, o = Mark.opticalCentre
        let w = 2 * max(o.x - b.minX, b.maxX - o.x) * k, h = 2 * max(o.y - b.minY, b.maxY - o.y) * k
        func even(_ v: CGFloat) -> CGFloat { 2 * ((v + 8) / 2).rounded(.up) }
        return CGSize(width: even(w), height: even(h))
    }
    static func draw(_ c: Canvas) {
        c.fill(Mark.path(height: markHeight, centre: CGPoint(x: c.size.width / 2, y: c.size.height / 2)), white(1))
    }
}

// MARK: - Writing the catalogue

let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let repo = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let catalog = repo.appendingPathComponent("BiliTV/BiliTV/Resources/Assets.xcassets")
let brand = catalog.appendingPathComponent("App Icon & Top Shelf Image.brandassets")

struct IconLayers { let back, middle, front: CGImage }

func renderIcon(scale: CGFloat) -> IconLayers {
    let back = Canvas(Icon.size.width, Icon.size.height, scale: scale, opaque: true)
    Icon.back(back)
    let middle = Canvas(Icon.size.width, Icon.size.height, scale: scale)
    Icon.middle(middle)
    let front = Canvas(Icon.size.width, Icon.size.height, scale: scale)
    Icon.front(front)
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
    let c = Canvas(width, Shelf.stage.height, scale: scale, opaque: true)
    Shelf.draw(c)
    return c.image
}

func launchLogo(scale: CGFloat) -> CGImage {
    let c = Canvas(Launch.size.width, Launch.size.height, scale: scale)
    Launch.draw(c)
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
try! Mark.svg.write(to: here.appendingPathComponent("mark.svg"), atomically: true, encoding: .utf8)

// MARK: - Previews

/// The icon as the Home Screen shows it: the central 370x222 pt with rounded corners, layers shifted
/// by a tilt (-1...1 on each axis), `width` pixels wide.
func homeIcon(_ L: IconLayers, width: CGFloat, tilt: CGPoint = .zero) -> CGImage {
    let visible = CGRect(x: 15, y: 9, width: 370, height: 222)
    let c = Canvas(visible.width, visible.height, scale: width / visible.width)
    c.ctx.addPath(CGPath(roundedRect: c.bounds, cornerWidth: 12, cornerHeight: 12, transform: nil)); c.ctx.clip()
    for (image, depth) in [(L.back, CGFloat(0.1)), (L.middle, 0.55), (L.front, 1)] {
        let shift = CGPoint(x: tilt.x * 12 * depth, y: tilt.y * 8 * depth)
        c.draw(image, in: CGRect(x: shift.x - visible.minX, y: shift.y - visible.minY,
                                 width: Icon.size.width, height: Icon.size.height))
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
    let flat = Canvas(Icon.size.width, Icon.size.height, scale: 2, opaque: true)
    [L.back, L.middle, L.front].forEach { flat.draw($0, in: flat.bounds) }
    writePNG(flat.image, to: dir.appendingPathComponent("icon-flat.png"))

    let store = renderIcon(scale: 3.2)
    let storeFlat = Canvas(Icon.size.width, Icon.size.height, scale: 3.2, opaque: true)
    [store.back, store.middle, store.front].forEach { storeFlat.draw($0, in: storeFlat.bounds) }
    writePNG(storeFlat.image, to: dir.appendingPathComponent("icon-app-store.png"))

    // On a dark Home Screen at the sizes tvOS shows: 300 pt unfocused, 370 pt focused, and small.
    let row = Canvas(1100, 300, scale: 1, opaque: true)
    row.fill(hex(0x101012))
    row.draw(homeIcon(L, width: 370), in: CGRect(x: 30, y: 30, width: 370, height: 222))
    row.draw(homeIcon(L, width: 300), in: CGRect(x: 440, y: 30, width: 300, height: 180))
    row.draw(homeIcon(L, width: 200), in: CGRect(x: 780, y: 30, width: 200, height: 120))
    row.draw(homeIcon(L, width: 80), in: CGRect(x: 1000, y: 30, width: 80, height: 48))
    writePNG(row.image, to: dir.appendingPathComponent("icon-home-sizes.png"))

    // Layers on a checkerboard with the always-visible area outlined, then three parallax frames.
    let sheet = Canvas(3 * 420 + 20, 2 * 260 + 20, scale: 2, opaque: true)
    sheet.fill(hex(0x101012))
    for (k, image) in [L.back, L.middle, L.front].enumerated() {
        let r = CGRect(x: 20 + CGFloat(k) * 420, y: 20, width: 400, height: 240)
        checkerboard(sheet, r); sheet.draw(image, in: r)
        sheet.ctx.setStrokeColor(hex(0x00E5FF, 0.7)); sheet.ctx.setLineWidth(1)
        sheet.ctx.stroke(CGRect(x: r.minX + 15, y: r.minY + 9, width: 370, height: 222))
    }
    for (k, tilt) in [CGPoint(x: -1, y: -1), CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1)].enumerated() {
        sheet.draw(homeIcon(L, width: 800, tilt: tilt), in: CGRect(x: 35 + CGFloat(k) * 420, y: 289, width: 370, height: 222))
    }
    writePNG(sheet.image, to: dir.appendingPathComponent("icon-layers.png"))

    writePNG(shelfImage(width: 1920, scale: 1), to: dir.appendingPathComponent("topshelf.png"))
    writePNG(shelfImage(width: 2320, scale: 1), to: dir.appendingPathComponent("topshelf-wide.png"))

    // Roughly what a 1080p TV shows: the stage scaled into the top 785 px, the top row of apps and
    // the clock drawn as grey placeholders.
    let tv = Canvas(1920, 1080, scale: 1, opaque: true)
    tv.fill(hex(0x0A0A0B))
    let k: CGFloat = 785 / Shelf.stage.height
    tv.ctx.saveGState(); tv.ctx.clip(to: CGRect(x: 0, y: 0, width: 1920, height: 785))
    tv.draw(shelfImage(width: Shelf.stage.width, scale: 1), in: CGRect(x: -280 * k, y: 0, width: Shelf.stage.width * k, height: 785))
    tv.ctx.restoreGState()
    tv.fill(CGPath(roundedRect: CGRect(x: 50, y: 785, width: 1820, height: 228), cornerWidth: 60, cornerHeight: 60, transform: nil), hex(0x1E1E20))
    for i in 0..<5 {
        tv.fill(CGPath(roundedRect: CGRect(x: 90 + CGFloat(i) * 298, y: 824, width: 250, height: 150), cornerWidth: 16, cornerHeight: 16, transform: nil), hex(0x2C2C30))
    }
    tv.fill(CGPath(roundedRect: CGRect(x: 1680, y: 50, width: 190, height: 60), cornerWidth: 30, cornerHeight: 30, transform: nil), hex(0x2A2A2C))
    writePNG(tv.image, to: dir.appendingPathComponent("topshelf-tv.png"))

    let launch = Canvas(1920, 1080, scale: 1, opaque: true)
    launch.fill(black(1))
    let s = Launch.size
    launch.draw(launchLogo(scale: 1), in: CGRect(x: (1920 - s.width) / 2, y: (1080 - s.height) / 2, width: s.width, height: s.height))
    writePNG(launch.image, to: dir.appendingPathComponent("launch.png"))

    let big = Canvas(900, 1200, scale: 1, opaque: true)
    big.fill(hex(0xFFFFFF))
    big.fill(Mark.path(height: 1000, origin: CGPoint(x: 120, y: 100)), hex(0x111111))
    writePNG(big.image, to: dir.appendingPathComponent("mark.png"))
}

if CommandLine.arguments.count > 1 {
    writePreviews(to: URL(fileURLWithPath: CommandLine.arguments[1]))
}
print("wrote the icon stacks, Top Shelf images, launch logo and mark.svg")
