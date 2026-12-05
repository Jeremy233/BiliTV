import Foundation
import BiliKit

/// Where 人像防挡 gets the mask of a part (docs/api/danmaku-mask.md).
protocol DanmakuMaskService: Sendable {
    /// The part's mask, nil when it has none.
    func mask(aid: Int, cid: Int) async throws -> DanmakuMaskInfo?
    /// Bytes `start..<end` of a mask file; `end` nil: to the end of the file.
    func bytes(_ url: URL, from start: Int, to end: Int?) async throws -> Data
}

/// The service the player uses: BiliKit, or with `-useMocks` the synthetic mask.
enum DanmakuMaskSource {
    static let current: any DanmakuMaskService =
        LaunchOptions.useMocks ? DanmakuMaskMockService() : DanmakuMaskRealService(client: RealServices.client)
}

struct DanmakuMaskRealService: DanmakuMaskService {
    let client: BiliClient

    func mask(aid: Int, cid: Int) async throws -> DanmakuMaskInfo? {
        try await client.danmakuMask(aid: aid, cid: cid)
    }

    func bytes(_ url: URL, from start: Int, to end: Int?) async throws -> Data {
        try await client.danmakuMaskBytes(url, from: start, to: end)
    }
}

/// `-useMocks`: every mock part has the same synthetic mask (``DanmakuMaskMockFile``).
struct DanmakuMaskMockService: DanmakuMaskService {
    func mask(aid: Int, cid: Int) async throws -> DanmakuMaskInfo? {
        try await MockState.gate()
        return MockState.isEmpty ? nil : DanmakuMaskInfo(url: DanmakuMaskMockFile.url, fps: DanmakuMaskMockFile.fps)
    }

    func bytes(_ url: URL, from start: Int, to end: Int?) async throws -> Data {
        let file = DanmakuMaskMockFile.data
        guard start < file.count else { throw DanmakuMaskError.truncated }
        return file.subdata(in: start..<min(end ?? file.count, file.count))
    }
}

/// A mask file in the site's format, made up for the mock videos: two people, one standing on the
/// left and swaying, one walking across the picture and back every 14 seconds. 25 frames a second,
/// two minutes in 10-second gzip segments, each frame a potrace-style SVG whose filled area is
/// where danmaku may show. Built once, off the main thread, the first time a mask is fetched.
enum DanmakuMaskMockFile {
    static let url = URL(string: "mock://danmaku-mask/walk.webmask")!
    static let fps = 25
    static let seconds = 120
    static let data = make()

    private static func make() -> Data {
        let perSegment = 10 * fps
        let segments = (0..<(seconds / 10)).map { s in
            var raw = Data()
            for k in 0..<perSegment {
                let time = (s * perSegment + k) * 1000 / fps
                let text = Data(("data:image/svg+xml;base64," + Data(svg(at: Double(time) / 1000).utf8).base64EncodedString(options: .lineLength64Characters)).utf8)
                raw.append(bigEndian: Int32(text.count))
                raw.append(bigEndian: Int64(time))
                raw.append(text)
            }
            return gzip(raw)
        }
        var file = Data("MASK".utf8)
        file.append(bigEndian: Int32(1))
        file.append(contentsOf: [2, 0, 0, 0])
        file.append(bigEndian: Int32(segments.count))
        var offset = 16 + 16 * segments.count
        for (s, segment) in segments.enumerated() {
            file.append(bigEndian: Int64(s * 10_000))
            file.append(bigEndian: Int64(offset))
            offset += segment.count
        }
        segments.forEach { file.append($0) }
        return file
    }

    /// One frame. Like potrace's output: tenths of a viewBox unit, y up, the whole frame as the first
    /// subpath and each body part as a hole drawn the other way round.
    private static func svg(at t: Double) -> String {
        let walker = 200 + 75 * sin(2 * .pi * t / 14)
        let stander = 52 + 5 * sin(2 * .pi * t / 3)
        // Heads and shoulders reach up into the top rows, where danmaku run.
        let holes = [
            ellipse(x: stander, y: 24, rx: 13, ry: 13), ellipse(x: stander, y: 112, rx: 27, ry: 70),
            ellipse(x: walker, y: 20, rx: 14, ry: 14), ellipse(x: walker, y: 108, rx: 30, ry: 70),
        ]
        return """
        <svg version="1.0" xmlns="http://www.w3.org/2000/svg"
         width="320.000000px" height="180.000000px" viewBox="0 0 320.000000 180.000000"
         preserveAspectRatio="xMidYMid meet">
        <g transform="translate(0.000000,180.000000) scale(0.100000,-0.100000)"
        fill="#000000" stroke="none">
        <path d="M0 900 l0 -900 3200 0 0 1800 -3200 0 0 -900z \(holes.joined(separator: " "))"/>
        </g>
        </svg>
        """
    }

    /// An ellipse centred at (x, y) in viewBox units, clockwise in potrace's y-up tenths: four
    /// relative cubic curves from its top.
    private static func ellipse(x: Double, y: Double, rx: Double, ry: Double) -> String {
        let cx = Int((x * 10).rounded()), top = Int(((180 - y + ry) * 10).rounded())
        let a = Int((rx * 10).rounded()), b = Int((ry * 10).rounded())
        let ka = Int((Double(a) * 0.5523).rounded()), kb = Int((Double(b) * 0.5523).rounded())
        return "M\(cx) \(top) c\(ka) 0 \(a) \(kb - b) \(a) \(-b) c0 \(-kb) \(ka - a) \(-b) \(-a) \(-b)"
            + " c\(-ka) 0 \(-a) \(b - kb) \(-a) \(b) c0 \(kb) \(a - ka) \(b) \(a) \(b)z"
    }

    /// A gzip member: header, raw deflate (Apple's "zlib" algorithm), CRC-32 and length.
    private static func gzip(_ data: Data) -> Data {
        let deflated = (try? (data as NSData).compressed(using: .zlib) as Data) ?? Data()
        var out = Data([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 0xFF])
        out.append(deflated)
        out.append(littleEndian: crc32(data))
        out.append(littleEndian: UInt32(truncatingIfNeeded: data.count))
        return out
    }

    private static let crcTable: [UInt32] = (0..<256).map { n in
        (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc = UInt32.max
        for byte in data { crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return ~crc
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(bigEndian value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }

    mutating func append<T: FixedWidthInteger>(littleEndian value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
