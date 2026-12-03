import SwiftUI
import UIKit
import ImageIO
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

    private let cache = NSCache<NSString, Box>()
    private var inFlight: [String: Task<LoadedImage?, Never>] = [:]
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 16 << 20, diskCapacity: 256 << 20)
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpAdditionalHeaders = ["Referer": BiliClient.referer + "/", "User-Agent": BiliClient.userAgent]
        session = URLSession(configuration: config)
        cache.totalCostLimit = 96 << 20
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
        }
        return result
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

    @State private var loaded: LoadedImage?
    @State private var loadedURL: URL?

    var body: some View {
        Theme.Palette.placeholder
            .overlay {
                if let loaded {
                    Image(uiImage: loaded.image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .clipped()
            .task(id: url) {
                guard let url else { loaded = nil; loadedURL = nil; return }
                if loadedURL != url { loaded = nil }
                let result = await ImagePipeline.shared.image(for: url, maxPixel: maxPixel)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) { loaded = result }
                loadedURL = url
                if let result { onLoad?(result) }
            }
    }
}
