import SwiftUI
import UIKit
import ImageIO
import CoreImage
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
    private let backdrops = NSCache<NSString, UIImage>()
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
            Task(priority: .utility) { _ = await self.image(for: url, maxPixel: maxPixel) }
        }
    }

    /// The image at `url`, decoded so its longest side is at most `maxPixel` pixels.
    func image(for url: URL, maxPixel: Int) async -> LoadedImage? {
        let key = "\(url.absoluteString)#\(maxPixel)"
        if let hit = cache.object(forKey: key as NSString) { return hit.value }
        if let running = inFlight[key] { return await running.value }
        let session = self.session
        let task = Task<LoadedImage?, Never>.detached(priority: .userInitiated) {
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

    /// The artwork as light for the whole room: small, blurred and saturated once, here, so the
    /// screen only has to stretch a picture while it cross-fades. (A live full-screen blur cost the
    /// Apple TV frames on every move of focus: it draws the interface at 4K.) 320 pixels across, so
    /// stretched to the screen with linear filtering it shows no steps.
    func backdrop(for url: URL) async -> UIImage? {
        let key = url.absoluteString as NSString
        if let hit = backdrops.object(forKey: key) { return hit }
        guard let source = await image(for: url, maxPixel: 320)?.image.cgImage else { return nil }
        let made = await Task.detached(priority: .userInitiated) { Self.makeBackdrop(source) }.value
        if let made { backdrops.setObject(made, forKey: key) }
        return made
    }

    private static func makeBackdrop(_ image: CGImage) -> UIImage? {
        let input = CIImage(cgImage: image)
        // About 70pt of blur on a 1920pt-wide screen, whatever the size of the picture.
        let sigma = input.extent.width * 70 / 1920
        let blurred = input.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: input.extent)
        guard let picture = context.createCGImage(blurred, from: input.extent) else { return nil }
        return evened(picture).map { UIImage(cgImage: $0) }
    }

    /// Brings a backdrop to the same brightness and a similar saturation as every other one, so a
    /// change of light changes the colour of the room and never how bright it is. Covers run from
    /// near black to near white: stretched over the screen as they were, their mean brightness
    /// differed threefold and every move of focus flashed the whole screen.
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
