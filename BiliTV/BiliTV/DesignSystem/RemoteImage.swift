import SwiftUI
import UIKit
import ImageIO
import CoreImage
import CoreImage.CIFilterBuiltins
import BiliKit

/// A decoded, downsampled image and the colour it casts on the room.
struct LoadedImage: @unchecked Sendable {
    let image: UIImage
    /// Average colour, lifted so it reads as light. Feeds the ambient light and the focus glow.
    let tint: Color
}

/// Loads, downsamples and caches artwork. `mock://` URLs are drawn locally (see ``MockArt``).
actor ImagePipeline {
    static let shared = ImagePipeline()

    private final class Box { let value: LoadedImage; init(_ value: LoadedImage) { self.value = value } }

    // NSCache is safe to use from any thread, which lets `cached(for:maxPixel:)` answer at once.
    private nonisolated(unsafe) let cache = NSCache<NSString, Box>()
    private let palettes = NSCache<NSString, Palette>()
    // NSCache is safe to use from any thread, which lets `cachedHero(for:)` answer at once.
    private nonisolated(unsafe) let heroes = NSCache<NSString, UIImage>()
    private static let context = CIContext(options: [.cacheIntermediates: false])
    /// The size each address was last decoded at, for `cachedVariant(of:)`.
    private nonisolated(unsafe) var lastSize: [String: Int] = [:]
    private nonisolated let lastSizeLock = NSLock()
    private var inFlight: [String: Task<LoadedImage?, Never>] = [:]
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 16 << 20, diskCapacity: 256 << 20)
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpAdditionalHeaders = ["Referer": BiliClient.referer + "/", "User-Agent": BiliClient.userAgent]
        session = URLSession(configuration: config)
        cache.totalCostLimit = 192 << 20
        // A hero picture is about 6 MB decoded; this keeps the last dozen. Without a limit a walk
        // along the first row of the home screen held every hero it had shown.
        heroes.totalCostLimit = 72 << 20
    }

    /// Memory warning: everything that can be made again goes. Pictures on screen stay, their views
    /// hold them.
    nonisolated func releaseMemory() {
        cache.removeAllObjects()
        heroes.removeAllObjects()
        lastSizeLock.withLock { lastSize.removeAll() }
    }

    /// The image if it is in memory already, without waiting. A view that is built again (a screen
    /// coming back, a cover handed from a card to the player) draws its artwork in its first frame
    /// with this, instead of a placeholder followed by a fade.
    nonisolated func cached(for url: URL, maxPixel: Int) -> LoadedImage? {
        cache.object(forKey: "\(url.absoluteString)#\(maxPixel)" as NSString)?.value
    }

    /// The image at `url` at whatever size it was last decoded, if that is still in memory.
    nonisolated func cachedVariant(of url: URL) -> LoadedImage? {
        let size = lastSizeLock.withLock { lastSize[url.absoluteString] }
        return size.flatMap { cached(for: url, maxPixel: $0) }
    }

    /// Starts loading these images, at low priority, so they are in memory when their views appear.
    /// Images already cached or loading are skipped.
    nonisolated func prefetch(_ urls: [URL], maxPixel: Int) {
        for url in urls where cached(for: url, maxPixel: maxPixel) == nil {
            Task(priority: .utility) { _ = await self.image(for: url, maxPixel: maxPixel, priority: .utility) }
        }
    }

    /// The image at `url`, decoded so its longest side is at most `maxPixel` pixels. `priority` is
    /// that of the download and the decoding: low for a prefetch, so it does not compete with the
    /// pictures on screen; a view that then waits for the same picture raises it.
    func image(for url: URL, maxPixel: Int, priority: TaskPriority = .userInitiated) async -> LoadedImage? {
        let key = "\(url.absoluteString)#\(maxPixel)"
        if let hit = cache.object(forKey: key as NSString) { return hit.value }
        if let running = inFlight[key] { return await running.value }
        let session = self.session
        let task = Task<LoadedImage?, Never>.detached(priority: priority) {
            if url.scheme == "mock" { return MockArt.render(url: url, maxPixel: maxPixel) }
            guard let (data, _) = try? await session.data(from: url) else { return nil }
            return ImagePipeline.decode(data, maxPixel: maxPixel)
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        if let result {
            let cost = Int(result.image.size.width * result.image.size.height * result.image.scale * result.image.scale * 4)
            cache.setObject(Box(result), forKey: key as NSString, cost: cost)
            lastSizeLock.withLock { lastSize[url.absoluteString] = maxPixel }
        }
        return result
    }

    /// The ambient light's colours for this cover (`AmbientField`): the cover blurred, evened to one
    /// brightness, and sampled at the field's twelve points. Made once, off the main thread.
    func ambientColours(for url: URL) async -> [SIMD3<Float>]? {
        let key = url.absoluteString as NSString
        if let hit = palettes.object(forKey: key) { return hit.colours }
        guard let source = await image(for: url, maxPixel: 320)?.image.cgImage else { return nil }
        let made = await Task.detached(priority: .userInitiated) { Self.makeAmbientColours(source) }.value
        if let made { palettes.setObject(Palette(made), forKey: key) }
        return made
    }

    private final class Palette {
        let colours: [SIMD3<Float>]
        init(_ colours: [SIMD3<Float>]) { self.colours = colours }
    }

    private static func makeAmbientColours(_ image: CGImage) -> [SIMD3<Float>]? {
        let input = CIImage(cgImage: image)
        // About 70pt of blur on a 1920pt-wide screen, whatever the size of the picture.
        let sigma = input.extent.width * 70 / 1920
        let blurred = input.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: input.extent)
        guard let picture = context.createCGImage(blurred, from: input.extent), let even = evened(picture),
              let data = even.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return nil }
        let width = even.width, height = even.height, row = even.bytesPerRow
        // The mean of a small square around each point of the field.
        return AmbientField.points.map { point in
            let cx = Int(Float(width - 1) * point.x), cy = Int(Float(height - 1) * point.y)
            let r = max(width / 16, 2)
            var sum = SIMD3<Float>(0, 0, 0), n: Float = 0
            for y in max(cy - r, 0)...min(cy + r, height - 1) {
                for x in max(cx - r, 0)...min(cx + r, width - 1) {
                    let i = y * row + x * 4
                    sum += SIMD3(Float(bytes[i]), Float(bytes[i + 1]), Float(bytes[i + 2])) / 255
                    n += 1
                }
            }
            return sum / max(n, 1)
        }
    }

    static func evened(_ image: CGImage, luminance target: Float = 0.3) -> CGImage? {
        let width = image.width, height = image.height, count = width * height
        var pixels = [UInt8](repeating: 0, count: count * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var rgb = [Float](repeating: 0, count: count * 3)
        var saturation: Float = 0
        for i in 0..<count {
            let r = Float(pixels[i * 4]) / 255, g = Float(pixels[i * 4 + 1]) / 255, b = Float(pixels[i * 4 + 2]) / 255
            rgb[i * 3] = r; rgb[i * 3 + 1] = g; rgb[i * 3 + 2] = b
            saturation += max(r, g, b) - min(r, g, b)
        }
        func meanLuminance() -> Float {
            var sum: Float = 0
            for i in 0..<count { sum += 0.2126 * rgb[i * 3] + 0.7152 * rgb[i * 3 + 1] + 0.0722 * rgb[i * 3 + 2] }
            return max(sum / Float(count), 0.001)
        }
        // Saturation toward a common level: grey covers gain a little colour, loud ones calm down.
        let gain = min(max(0.35 / max(saturation / Float(count), 0.001), 0.7), 1.6)
        for i in 0..<count {
            let grey = (rgb[i * 3] + rgb[i * 3 + 1] + rgb[i * 3 + 2]) / 3
            for c in 0..<3 { rgb[i * 3 + c] = min(max(grey + (rgb[i * 3 + c] - grey) * gain, 0), 1) }
        }
        // Brightness to the target, through a soft shoulder so no part burns to white.
        let scale = target / meanLuminance()
        for i in 0..<(count * 3) { rgb[i] = 1 - exp(-rgb[i] * scale * 1.6) }
        let finish = target / meanLuminance()
        for i in 0..<count {
            for c in 0..<3 { pixels[i * 4 + c] = UInt8(min(rgb[i * 3 + c] * finish, 1) * 255) }
            pixels[i * 4 + 3] = 255
        }
        return context.makeImage()
    }

    /// The artwork of a hero area: sharp, with its left 45 % and bottom 35 % fading to transparent so
    /// it sits in the ambient light without an edge. The fade is in the picture, made once here, so
    /// nothing is masked while the hero drifts.
    func hero(for url: URL) async -> UIImage? {
        let key = url.absoluteString as NSString
        if let hit = heroes.object(forKey: key) { return hit }
        guard let source = await image(for: url, maxPixel: 1600)?.image.cgImage else { return nil }
        let made = await Task.detached(priority: .userInitiated) { Self.fadingEdges(source) }.value
        if let made { heroes.setObject(made, forKey: key, cost: (made.cgImage?.bytesPerRow ?? 0) * (made.cgImage?.height ?? 0)) }
        return made
    }

    /// The hero picture for `url` if it is made already, without waiting, so a warmed hero starts in
    /// the same frame as its text.
    nonisolated func cachedHero(for url: URL) -> UIImage? {
        heroes.object(forKey: url.absoluteString as NSString)
    }

    private static func fadingEdges(_ image: CGImage) -> UIImage? {
        let width = image.width, height = image.height
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(softened(image) ?? image, in: CGRect(x: 0, y: 0, width: width, height: height))
        // Keeps only as much of the picture as the gradient's alpha: a smooth ease, not a ramp, so
        // the edge of the fade cannot be seen.
        context.setBlendMode(.destinationIn)
        let alphas: [CGFloat] = [0, 0.08, 0.32, 0.68, 0.92, 1]
        let locations: [CGFloat] = [0, 0.2, 0.4, 0.6, 0.8, 1]
        let colors = alphas.map { UIColor(white: 0, alpha: $0).cgColor } as CFArray
        guard let ease = CGGradient(colorsSpace: space, colors: colors, locations: locations) else { return nil }
        context.drawLinearGradient(ease, start: .zero, end: CGPoint(x: CGFloat(width) * 0.5, y: 0),
                                   options: [.drawsAfterEndLocation])
        // Bitmap contexts count y from the bottom.
        context.drawLinearGradient(ease, start: .zero, end: CGPoint(x: 0, y: CGFloat(height) * 0.35),
                                   options: [.drawsAfterEndLocation])
        return context.makeImage().map { UIImage(cgImage: $0) }
    }

    /// The picture a little softer toward its left and bottom edges, where it fades into the light:
    /// a blur that grows toward the edge. Many covers are a block of colour beside a photo; without
    /// this, the line between them stood sharp in the middle of a hero, half faded. The blur stays in
    /// the part that is fading (the left 42 %, the bottom 30 %): reaching further, it softened faces
    /// and the text of covers the picture shows clearly (SPEC 6.1).
    private static func softened(_ image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        let extent = input.extent
        let left = CIFilter.linearGradient()
        left.point0 = CGPoint(x: extent.minX, y: 0)
        left.point1 = CGPoint(x: extent.minX + extent.width * 0.42, y: 0)
        left.color0 = CIColor(red: 1, green: 1, blue: 1)
        left.color1 = CIColor(red: 0, green: 0, blue: 0)
        // Core Image counts y from the bottom.
        let bottom = CIFilter.linearGradient()
        bottom.point0 = CGPoint(x: 0, y: extent.minY)
        bottom.point1 = CGPoint(x: 0, y: extent.minY + extent.height * 0.3)
        bottom.color0 = CIColor(red: 1, green: 1, blue: 1)
        bottom.color1 = CIColor(red: 0, green: 0, blue: 0)
        guard let leftRamp = left.outputImage, let bottomRamp = bottom.outputImage else { return nil }
        let mask = leftRamp.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: bottomRamp]).cropped(to: extent)
        let blur = CIFilter.maskedVariableBlur()
        blur.inputImage = input.clampedToExtent()
        blur.mask = mask
        // 20 pixels at the edge of a 1600-pixel picture, whatever size it came in.
        blur.radius = Float(extent.width / 1600 * 20)
        guard let output = blur.outputImage?.cropped(to: extent) else { return nil }
        return context.createCGImage(output, from: extent)
    }

    static func decode(_ data: Data, maxPixel: Int) -> LoadedImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return LoadedImage(image: UIImage(cgImage: image), tint: tint(of: image))
    }

    /// Average colour of the image, with brightness and saturation raised so dark artwork still gives light.
    static func tint(of image: CGImage) -> Color {
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .gray }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let base = UIColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        base.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return Color(hue: Double(h), saturation: Double(min(1, s * 1.35 + 0.08)), brightness: Double(max(0.62, min(0.9, b * 1.5))))
    }
}

/// Artwork from the network (or the mock catalog), filling whatever frame it is given.
///
///     RemoteImage(url: card.coverURL(width: 672, height: 378))
///         .frame(width: 410, height: 231)
///         .clipShape(.rect(cornerRadius: Theme.Metrics.coverRadius))
struct RemoteImage: View {
    let url: URL?
    /// Longest side, in pixels, to decode to. Keep it close to the size on screen.
    var maxPixel: Int = 840
    /// Called on the main actor when an image arrives.
    var onLoad: ((LoadedImage) -> Void)? = nil
    /// False draws nothing until the image is in, for artwork laid over something of its own.
    var showsPlaceholder = true

    @State private var loaded: LoadedImage?
    @State private var loadedURL: URL?

    var body: some View {
        let shown = current
        (showsPlaceholder ? Theme.Palette.placeholder : Color.clear)
            .overlay {
                if let shown {
                    Image(uiImage: shown.image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .clipped()
            .task(id: url) {
                guard let url else { loaded = nil; loadedURL = nil; return }
                // A picture that was already on screen (from memory) appears without a fade: a fade
                // there looked like a flash when focus moved quickly through a row.
                let wasBlank = current == nil
                let result = await ImagePipeline.shared.image(for: url, maxPixel: maxPixel)
                guard !Task.isCancelled else { return }
                if wasBlank {
                    withAnimation(.easeOut(duration: 0.2)) { loaded = result }
                } else {
                    loaded = result
                }
                loadedURL = url
                if let result { onLoad?(result) }
            }
    }

    /// What to draw now: the image this view loaded, or one that is already in memory, or, while a
    /// new address loads, the picture it replaces (never a blank in between).
    private var current: LoadedImage? {
        if let loaded, loadedURL == url { return loaded }
        guard let url else { return nil }
        return ImagePipeline.shared.cached(for: url, maxPixel: maxPixel) ?? loaded
    }
}
