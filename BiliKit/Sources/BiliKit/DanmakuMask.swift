import CoreGraphics
import Foundation

// 人像防挡: the person mask Bilibili publishes for some video parts, so that danmaku pass behind the
// people in the picture. Layout and the web player's use of it, as verified: docs/api/danmaku-mask.md.
//
// `x/player/wbi/v2` names the file (`dm_mask`). A `.webmask` file is a 16-byte header, an index of
// 10-second segments, then the segments: gzip streams of frames, each frame an SVG whose filled area
// is where danmaku may show (the people are holes in it). The file is read in pieces with range
// requests: the header and index first, then the segment around the playhead.

// MARK: - Models

/// Where the mask of one part is.
public struct DanmakuMaskInfo: Sendable, Hashable {
    public let url: URL
    /// Mask frames per second (25, 29 and 30 seen).
    public let fps: Int

    public init(url: URL, fps: Int) {
        self.url = url
        self.fps = fps
    }
}

public enum DanmakuMaskError: Error, Equatable, Sendable {
    /// Not a `MASK` file of the kind the web player reads.
    case notAMask
    /// The data ends before what its own lengths announce.
    case truncated
    /// A segment that is not a gzip stream this decoder inflates.
    case badSegment
    /// An SVG this decoder does not read.
    case badShape
}

/// The segments of a mask file, read from its header and index.
public struct DanmakuMaskIndex: Sendable, Equatable {
    public struct Segment: Sendable, Equatable {
        /// Milliseconds from the start of the part.
        public let start: Int
        /// The segment's bytes in the file: `offset..<end`; `end` is nil for the last one, which runs
        /// to the end of the file.
        public let offset: Int
        public let end: Int?
    }

    public static let headerLength = 16
    static let entryLength = 16

    public let segments: [Segment]

    /// Reads the header and the index; `data` is the start of the file, at least
    /// ``length(header:)`` bytes.
    public init(_ data: Data) throws {
        let b = [UInt8](data)
        let count = try Self.entryCount(b)
        guard b.count >= Self.headerLength + count * Self.entryLength else { throw DanmakuMaskError.truncated }
        let entries = (0..<count).map { k in
            let p = Self.headerLength + k * Self.entryLength
            return (start: b.int64(at: p), offset: b.int64(at: p + 8))
        }
        for (previous, next) in zip(entries, entries.dropFirst()) where next.start <= previous.start || next.offset <= previous.offset {
            throw DanmakuMaskError.notAMask
        }
        guard let first = entries.first, first.start >= 0, first.offset >= Self.headerLength + count * Self.entryLength else {
            throw DanmakuMaskError.notAMask
        }
        segments = entries.indices.map { k in
            Segment(start: entries[k].start, offset: entries[k].offset, end: k + 1 < count ? entries[k + 1].offset : nil)
        }
    }

    /// How many bytes the header and the index take, from the 16-byte header alone.
    public static func length(header: Data) throws -> Int {
        headerLength + (try entryCount([UInt8](header.prefix(headerLength)))) * entryLength
    }

    private static func entryCount(_ b: [UInt8]) throws -> Int {
        guard b.count >= headerLength else { throw DanmakuMaskError.truncated }
        // The web player checks the tag and the code byte, not the version.
        guard b[0..<4].elementsEqual("MASK".utf8), b[8] == 2 else { throw DanmakuMaskError.notAMask }
        let count = Int(b.int32(at: 12))
        guard (1...100_000).contains(count) else { throw DanmakuMaskError.notAMask }
        return count
    }

    /// The segment playing at `seconds`: the last one that starts at or before it.
    public func segment(at seconds: Double) -> Int? {
        let ms = seconds * 1000
        return segments.lastIndex { Double($0.start) <= ms }
    }
}

/// One frame of the mask: from `time` until the next frame, danmaku may show only inside `shape`.
public struct DanmakuMaskFrame: Sendable, Equatable {
    /// Milliseconds from the start of the part.
    public let time: Int
    public let shape: DanmakuMaskShape

    public init(time: Int, shape: DanmakuMaskShape) {
        self.time = time
        self.shape = shape
    }
}

/// Where danmaku may show in one frame.
public struct DanmakuMaskShape: Sendable, Equatable {
    public enum Element: Sendable, Equatable {
        case move(CGPoint)
        case line(CGPoint)
        case curve(CGPoint, CGPoint, CGPoint)
        case close
    }

    /// The SVG's viewBox, the whole picture (320×180 so far). Points are in its coordinates, y down.
    public let viewBox: CGRect
    /// The SVG's `<path>`s. Each is filled on its own with the non-zero rule; the area is their union.
    public let paths: [[Element]]

    public init(viewBox: CGRect, paths: [[Element]]) {
        self.viewBox = viewBox
        self.paths = paths
    }

    /// A mask bitmap of the frame, `width`×`height` pixels over the whole viewBox: alpha 1 where
    /// danmaku may show, 0 over the people, antialiased edges. Alpha only, 8 bits a pixel.
    public func image(width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, viewBox.width > 0, viewBox.height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
        else { return nil }
        // Bitmap contexts put the origin at the bottom left; the viewBox has y down.
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: CGFloat(width) / viewBox.width, y: -CGFloat(height) / viewBox.height)
        ctx.translateBy(x: -viewBox.minX, y: -viewBox.minY)
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        for path in paths {
            for element in path {
                switch element {
                case let .move(p): ctx.move(to: p)
                case let .line(p): ctx.addLine(to: p)
                case let .curve(c1, c2, p): ctx.addCurve(to: p, control1: c1, control2: c2)
                case .close: ctx.closePath()
                }
            }
            ctx.fillPath(using: .winding)
        }
        return ctx.makeImage()
    }
}

// MARK: - Decoding

public enum DanmakuMaskDecoder {
    /// The frames of one segment as fetched (a gzip stream), in time order. A frame whose SVG
    /// cannot be read is left out.
    public static func frames(inSegment data: Data) throws -> [DanmakuMaskFrame] {
        let b = try gunzip(data)
        var frames: [DanmakuMaskFrame] = []
        var i = 0
        while i < b.count {
            guard i + 12 <= b.count else { throw DanmakuMaskError.truncated }
            let length = Int(b.int32(at: i))
            let time = b.int64(at: i + 4)
            let start = i + 12
            guard length >= 0, start + length <= b.count else { throw DanmakuMaskError.truncated }
            if let shape = try? shape(dataURL: b[start..<start + length]) {
                frames.append(DanmakuMaskFrame(time: time, shape: shape))
            }
            i = start + length
        }
        return frames.sorted { $0.time < $1.time }
    }

    /// Inflates a gzip member (RFC 1952) with no optional header fields, as the mask's are.
    static func gunzip(_ data: Data) throws -> [UInt8] {
        let b = [UInt8](data)
        // ID1 ID2, CM 8 (deflate), FLG (only FTEXT may be set), MTIME, XFL, OS; an 8-byte trailer.
        guard b.count > 18, b[0] == 0x1F, b[1] == 0x8B, b[2] == 8, b[3] & ~1 == 0 else { throw DanmakuMaskError.badSegment }
        do {
            // Apple's "zlib" algorithm is raw deflate (RFC 1951).
            let deflated = Data(b[10..<(b.count - 8)]) as NSData
            return [UInt8](try deflated.decompressed(using: .zlib) as Data)
        } catch {
            throw DanmakuMaskError.badSegment
        }
    }

    /// Reads a frame's text, `data:image/svg+xml;base64,…`.
    static func shape(dataURL text: ArraySlice<UInt8>) throws -> DanmakuMaskShape {
        let prefix = "data:image/svg+xml;base64,".utf8
        guard text.starts(with: prefix),
              let svg = Data(base64Encoded: Data(text.dropFirst(prefix.count)), options: .ignoreUnknownCharacters)
        else { throw DanmakuMaskError.badShape }
        return try shape(svg: [UInt8](svg))
    }

    /// Reads potrace's SVG: the `<svg>` viewBox, the `<g>` transform (translate and scale) and the
    /// `d` of every `<path>` (commands `M m L l C c Z z`).
    static func shape(svg: [UInt8]) throws -> DanmakuMaskShape {
        guard let svgTag = tag("svg", in: svg[...]), let box = attribute("viewBox", in: svgTag) else { throw DanmakuMaskError.badShape }
        var scanner = DanmakuMaskScanner(box)
        let v = try (0..<4).map { _ in try scanner.number() }
        guard v[2] > 0, v[3] > 0 else { throw DanmakuMaskError.badShape }
        var transform = CGAffineTransform.identity
        if let group = tag("g", in: svg[...]), let list = attribute("transform", in: group) {
            transform = try groupTransform(list)
        }
        var paths: [[DanmakuMaskShape.Element]] = []
        var rest = svg[...]
        while let path = tag("path", in: rest) {
            if let d = attribute("d", in: path) { paths.append(try elements(d, transform: transform)) }
            rest = svg[path.endIndex...]
        }
        return DanmakuMaskShape(viewBox: CGRect(x: v[0], y: v[1], width: v[2], height: v[3]), paths: paths)
    }

    /// `translate(…) scale(…)`, applied right to left as SVG does.
    private static func groupTransform(_ list: ArraySlice<UInt8>) throws -> CGAffineTransform {
        var t = CGAffineTransform.identity
        var rest = list
        while let open = rest.firstIndex(of: UInt8(ascii: "(")), let close = rest[open...].firstIndex(of: UInt8(ascii: ")")) {
            let name = String(decoding: rest[..<open], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            var scanner = DanmakuMaskScanner(rest[(open + 1)..<close])
            let x = try scanner.number()
            let y: CGFloat? = try scanner.atEnd ? nil : scanner.number()
            switch name {
            case "translate": t = t.translatedBy(x: x, y: y ?? 0)
            case "scale": t = t.scaledBy(x: x, y: y ?? x)
            default: throw DanmakuMaskError.badShape
            }
            rest = rest[(close + 1)...]
        }
        return t
    }

    /// Path data to elements in viewBox coordinates. Relative commands are relative to the current
    /// point; extra coordinates after a command repeat it (after a move, as lines).
    static func elements(_ d: ArraySlice<UInt8>, transform: CGAffineTransform) throws -> [DanmakuMaskShape.Element] {
        var scanner = DanmakuMaskScanner(d)
        var out: [DanmakuMaskShape.Element] = []
        var command: UInt8?
        var current = CGPoint.zero
        var subpathStart = CGPoint.zero
        func point(_ relative: Bool) throws -> CGPoint {
            let x = try scanner.number(), y = try scanner.number()
            return relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
        }
        while let token = scanner.next() {
            if case let .command(letter) = token {
                command = letter
                if letter | 0x20 == UInt8(ascii: "z") {
                    out.append(.close)
                    current = subpathStart
                }
                continue
            }
            guard let c = command else { throw DanmakuMaskError.badShape }
            let relative = c >= UInt8(ascii: "a")
            switch c | 0x20 {   // lowercased
            case UInt8(ascii: "m"):
                current = try point(relative)
                subpathStart = current
                out.append(.move(current.applying(transform)))
                command = relative ? UInt8(ascii: "l") : UInt8(ascii: "L")
            case UInt8(ascii: "l"):
                current = try point(relative)
                out.append(.line(current.applying(transform)))
            case UInt8(ascii: "c"):
                let c1 = try point(relative), c2 = try point(relative), p = try point(relative)
                current = p
                out.append(.curve(c1.applying(transform), c2.applying(transform), p.applying(transform)))
            default:
                throw DanmakuMaskError.badShape   // numbers after `z`, or a command not listed above
            }
        }
        return out
    }

    /// The contents of the first `<name …>` tag in `text`, after the name.
    private static func tag(_ name: String, in text: ArraySlice<UInt8>) -> ArraySlice<UInt8>? {
        let opener = Array("<\(name)".utf8)
        var i = text.startIndex
        while let start = text[i...].firstRange(of: opener) {
            let after = start.upperBound
            if after < text.endIndex, text[after] == UInt8(ascii: ">") || text[after] <= 0x20,
               let end = text[after...].firstIndex(of: UInt8(ascii: ">")) {
                return text[after..<end]
            }
            i = start.upperBound
        }
        return nil
    }

    /// The value of `name="…"` in a tag's contents.
    private static func attribute(_ name: String, in tag: ArraySlice<UInt8>) -> ArraySlice<UInt8>? {
        let key = Array("\(name)=\"".utf8)
        var i = tag.startIndex
        while let r = tag[i...].firstRange(of: key) {
            // Whole attribute names only (`d=` must not match the end of another name).
            if r.lowerBound == tag.startIndex || tag[r.lowerBound - 1] <= 0x20,
               let end = tag[r.upperBound...].firstIndex(of: UInt8(ascii: "\"")) {
                return tag[r.upperBound..<end]
            }
            i = r.upperBound
        }
        return nil
    }
}

/// Reads numbers and command letters from SVG attribute text.
private struct DanmakuMaskScanner {
    let text: ArraySlice<UInt8>
    var i: Int

    init(_ text: ArraySlice<UInt8>) {
        self.text = text
        i = text.startIndex
    }

    var atEnd: Bool {
        mutating get {
            skipSeparators()
            return i >= text.endIndex
        }
    }

    private mutating func skipSeparators() {
        while i < text.endIndex, text[i] <= 0x20 || text[i] == UInt8(ascii: ",") { i += 1 }
    }

    enum Token { case command(UInt8), number }

    /// What comes next: a command letter (consumed), a number (left for ``number()``), or nil at the end.
    mutating func next() -> Token? {
        skipSeparators()
        guard i < text.endIndex else { return nil }
        let c = text[i] | 0x20
        guard c >= UInt8(ascii: "a"), c <= UInt8(ascii: "z") else { return .number }
        i += 1
        return .command(text[i - 1])
    }

    /// `-12`, `3.5`, `.5`, `1e-3`. A sign or a second point starts the next number.
    mutating func number() throws -> CGFloat {
        skipSeparators()
        var sign = 1.0
        if i < text.endIndex, text[i] == UInt8(ascii: "-") || text[i] == UInt8(ascii: "+") {
            if text[i] == UInt8(ascii: "-") { sign = -1 }
            i += 1
        }
        var value = 0.0
        var digits = 0
        while i < text.endIndex, let d = text[i].digit { value = value * 10 + d; i += 1; digits += 1 }
        if i < text.endIndex, text[i] == UInt8(ascii: ".") {
            i += 1
            var scale = 0.1
            while i < text.endIndex, let d = text[i].digit { value += d * scale; scale /= 10; i += 1; digits += 1 }
        }
        guard digits > 0 else { throw DanmakuMaskError.badShape }
        if i < text.endIndex, text[i] | 0x20 == UInt8(ascii: "e") {
            i += 1
            var exponentSign = 1.0
            if i < text.endIndex, text[i] == UInt8(ascii: "-") || text[i] == UInt8(ascii: "+") {
                if text[i] == UInt8(ascii: "-") { exponentSign = -1 }
                i += 1
            }
            var exponent = 0.0
            var exponentDigits = 0
            while i < text.endIndex, let d = text[i].digit { exponent = exponent * 10 + d; i += 1; exponentDigits += 1 }
            guard exponentDigits > 0 else { throw DanmakuMaskError.badShape }
            value *= pow(10, exponentSign * exponent)
        }
        return CGFloat(sign * value)
    }
}

private extension UInt8 {
    var digit: Double? { self >= 0x30 && self <= 0x39 ? Double(self - 0x30) : nil }
}

private extension Array where Element == UInt8 {
    func int32(at i: Int) -> Int32 {
        Int32(bitPattern: UInt32(self[i]) << 24 | UInt32(self[i + 1]) << 16 | UInt32(self[i + 2]) << 8 | UInt32(self[i + 3]))
    }

    func int64(at i: Int) -> Int {
        Int(truncatingIfNeeded: (0..<8).reduce(UInt64(0)) { $0 << 8 | UInt64(self[i + $1]) })
    }
}

// MARK: - Following playback

/// Which frame to show, and which segments to have ready, at a moment of playback. Pure arithmetic
/// on the index and the frames' times: seeks, rate changes and pauses need no state of their own.
public struct DanmakuMaskTimeline: Sendable {
    public let index: DanmakuMaskIndex
    /// How long one frame lasts, in seconds.
    public let frameDuration: Double

    public init(index: DanmakuMaskIndex, fps: Int) {
        self.index = index
        frameDuration = 1 / Double(max(1, fps))
    }

    /// The video time a mask drawn now is seen at: `time` moved on by `delay` seconds of wall clock
    /// (until the next screen refresh) at the playback `rate`, 0 while paused.
    public static func time(_ time: Double, rate: Double, delay: Double) -> Double {
        time + delay * rate
    }

    /// The segments to have decoded at `time`: the one playing and, within `lookahead` seconds of
    /// the next one's start, that one too.
    public func segmentsNeeded(at time: Double, lookahead: Double) -> [Int] {
        guard let current = index.segment(at: time) else {
            // Before the first segment: get it ready if it starts soon.
            return index.segments.first.map { Double($0.start) / 1000 - time <= lookahead } == true ? [0] : []
        }
        let next = current + 1
        guard next < index.segments.count, Double(index.segments[next].start) / 1000 - time <= lookahead else { return [current] }
        return [current, next]
    }

    /// The frame showing at `time` among the decoded frames of the segment that holds it: the last
    /// one that starts at or before `time`, unless it started more than one and a half frames earlier
    /// (the data has a gap there, or has ended).
    public func frame(at time: Double, in frames: [DanmakuMaskFrame]) -> Int? {
        let ms = time * 1000
        var lo = 0, hi = frames.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if Double(frames[mid].time) <= ms { lo = mid + 1 } else { hi = mid }
        }
        // Frame times jitter by a millisecond or two (33, 34, 35 ms apart at 30 fps).
        guard lo > 0, ms < Double(frames[lo - 1].time) + frameDuration * 1500 else { return nil }
        return lo - 1
    }
}

// MARK: - Requests

struct DanmakuMaskPlayerDTO: Decodable {
    struct Mask: Decodable {
        let fps: FlexInt?
        let mask_url: String?
    }

    let dm_mask: Mask?

    var info: DanmakuMaskInfo? {
        guard let mask = dm_mask, let url = BiliFormat.imageURL(mask.mask_url) else { return nil }
        return DanmakuMaskInfo(url: url, fps: mask.fps?.value ?? 30)
    }
}

extension BiliClient {
    /// The person mask of a part, `nil` when it has none (videos get one some time after upload,
    /// if at all). Works logged out.
    public func danmakuMask(aid: Int, cid: Int) async throws -> DanmakuMaskInfo? {
        try await getSigned(DanmakuMaskPlayerDTO.self, "https://api.bilibili.com/x/player/wbi/v2",
                            query: ["aid": String(aid), "cid": String(cid)]).info
    }

    /// Bytes `start..<end` of a mask file (`end` nil: to the end of the file), with a range request.
    /// A server that ignores the range and sends the whole file has it cut down here.
    public func danmakuMaskBytes(_ url: URL, from start: Int, to end: Int?) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("bytes=\(start)-" + (end.map { String($0 - 1) } ?? ""), forHTTPHeaderField: "Range")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BiliError.invalidResponse }
        switch http.statusCode {
        case 206:
            return data
        case 200:
            guard start <= data.count else { throw DanmakuMaskError.truncated }
            return data.subdata(in: start..<min(end ?? data.count, data.count))
        default:
            throw BiliError.http(status: http.statusCode)
        }
    }
}
