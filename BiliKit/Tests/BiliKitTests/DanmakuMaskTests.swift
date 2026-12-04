import CoreGraphics
import Foundation
import Testing
@testable import BiliKit

/// `danmaku-mask.webmask`: a small but complete mask file rebuilt from the real mask of
/// BV1AM4y1M71p (cid 364849402, 30 fps): the frames at 30.000–30.167 s and 40.000–40.067 s, with their
/// original times and SVGs, under a fresh header and a two-entry index, each segment gzipped again.
/// The frames are silhouettes of dancers; nothing else is in the file.
/// `danmaku-mask-player-v2.json`: the captured `x/player/wbi/v2` answer of that part, trimmed to its
/// ids and `dm_mask`, with the tracking id in `mask_url` replaced by `REDACTED`.
@Suite struct DanmakuMaskTests {
    static func file() throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "danmaku-mask", withExtension: "webmask", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    static func segment(_ k: Int) throws -> [DanmakuMaskFrame] {
        let file = try file()
        let s = try DanmakuMaskIndex(file).segments[k]
        return try DanmakuMaskDecoder.frames(inSegment: file.subdata(in: s.offset..<(s.end ?? file.count)))
    }

    @Test func infoFromThePlayer() throws {
        let info = try #require(try fixture("danmaku-mask-player-v2", as: DanmakuMaskPlayerDTO.self).info)
        #expect(info.fps == 30)
        #expect(info.url.absoluteString
            == "https://upos-sz-staticcos-cmask.bilivideo.com/cmaskboss/364849402_30_0.webmask?trid=REDACTED&orderid=0,1&logo=00000000")
        #expect(try envelope(#"{"code":0,"data":{"aid":1,"cid":2}}"#, as: DanmakuMaskPlayerDTO.self).info == nil)
        #expect(try envelope(#"{"code":0,"data":{"dm_mask":{"fps":"25","mask_url":""}}}"#, as: DanmakuMaskPlayerDTO.self).info == nil)
        #expect(try envelope(#"{"code":0,"data":{"dm_mask":{"fps":"25","mask_url":"//h/a.webmask"}}}"#, as: DanmakuMaskPlayerDTO.self).info?.fps == 25)
    }

    @Test func headerAndIndex() throws {
        let file = try Self.file()
        #expect(try DanmakuMaskIndex.length(header: file.prefix(16)) == 48)
        let index = try DanmakuMaskIndex(file)
        #expect(index.segments == [
            .init(start: 30000, offset: 48, end: 8784),
            .init(start: 40000, offset: 8784, end: nil),
        ])
        #expect(index.segment(at: 29.9) == nil)
        #expect(index.segment(at: 30) == 0)
        #expect(index.segment(at: 39.99) == 0)
        #expect(index.segment(at: 40) == 1)
        #expect(index.segment(at: 500) == 1)
    }

    @Test func framesOfEachSegment() throws {
        let first = try Self.segment(0), second = try Self.segment(1)
        #expect(first.map(\.time) == [30000, 30033, 30067, 30100, 30133, 30167])
        #expect(second.map(\.time) == [40000, 40033, 40067])
        #expect(first.map(\.shape.paths.count) == [4, 4, 5, 4, 6, 3])
        let shape = first[0].shape
        #expect(shape.viewBox == CGRect(x: 0, y: 0, width: 320, height: 180))
        // `M0 905 l0 -895 198 0` under `translate(0,180) scale(0.1,-0.1)`: the frame's outline starts
        // at the left edge, half-way down, and goes down to the bottom row.
        #expect(Array(shape.paths[0].prefix(3)) == [.move(CGPoint(x: 0, y: 89.5)), .line(CGPoint(x: 0, y: 179)), .line(CGPoint(x: 19.8, y: 179))])
    }

    /// The filled area is where danmaku may show; the dancers are holes in it.
    @Test func bitmapOfAFrame() throws {
        let image = try #require(try Self.segment(0)[0].shape.image(width: 320, height: 180))
        #expect(image.width == 320 && image.height == 180 && image.bitsPerPixel == 8)
        let pixels = try #require(image.dataProvider?.data as Data?)
        func alpha(_ x: Int, _ y: Int) -> UInt8 { pixels[y * image.bytesPerRow + x] }
        #expect(alpha(300, 10) == 255 && alpha(100, 30) == 255, "background")
        #expect(alpha(200, 120) == 0 && alpha(40, 80) == 0, "dancers")
        // Scaled up, the same frame keeps its proportions.
        let big = try #require(try Self.segment(0)[0].shape.image(width: 640, height: 360))
        let bigPixels = try #require(big.dataProvider?.data as Data?)
        #expect(bigPixels[240 * big.bytesPerRow + 400] == 0 && bigPixels[20 * big.bytesPerRow + 600] == 255)
    }

    @Test func pathSyntax() throws {
        let d = Array("M10 20 l5 0 0 5-5 0z m1 1 c1 1 2 2 3 3 L1.5e1,-.5 C0 0 0 0 7 8 Z".utf8)
        #expect(try DanmakuMaskDecoder.elements(d[...], transform: .identity) == [
            .move(CGPoint(x: 10, y: 20)), .line(CGPoint(x: 15, y: 20)), .line(CGPoint(x: 15, y: 25)), .line(CGPoint(x: 10, y: 25)), .close,
            // After `z` the current point is the subpath's start, so `m1 1` lands at (11, 21).
            .move(CGPoint(x: 11, y: 21)), .curve(CGPoint(x: 12, y: 22), CGPoint(x: 13, y: 23), CGPoint(x: 14, y: 24)),
            .line(CGPoint(x: 15, y: -0.5)), .curve(.zero, .zero, CGPoint(x: 7, y: 8)), .close,
        ])
        // Extra pairs after a move are lines.
        #expect(try DanmakuMaskDecoder.elements(Array("M0 0 10 0".utf8)[...], transform: .identity) == [.move(.zero), .line(CGPoint(x: 10, y: 0))])
        #expect(throws: DanmakuMaskError.badShape) { try DanmakuMaskDecoder.elements(Array("M0 0 a1 1 0 0 0 1 1".utf8)[...], transform: .identity) }
        #expect(throws: DanmakuMaskError.badShape) { try DanmakuMaskDecoder.elements(Array("10 10".utf8)[...], transform: .identity) }
        #expect(throws: DanmakuMaskError.badShape) { try DanmakuMaskDecoder.elements(Array("M0 0 z 1 1".utf8)[...], transform: .identity) }
    }

    @Test func brokenData() throws {
        let file = try Self.file()
        var notMask = file
        notMask[0] = UInt8(ascii: "X")
        #expect(throws: DanmakuMaskError.notAMask) { try DanmakuMaskIndex(notMask) }
        var otherCode = file
        otherCode[8] = 1
        #expect(throws: DanmakuMaskError.notAMask) { try DanmakuMaskIndex(otherCode) }
        #expect(throws: DanmakuMaskError.truncated) { try DanmakuMaskIndex(file.prefix(10)) }
        #expect(throws: DanmakuMaskError.truncated) { try DanmakuMaskIndex(file.prefix(40)) }
        #expect(throws: DanmakuMaskError.badSegment) { try DanmakuMaskDecoder.frames(inSegment: Data("not gzip at all, no".utf8)) }
        // A gzip stream cut short: either it does not inflate, or what does ends inside a frame.
        let s = try DanmakuMaskIndex(file).segments[0]
        #expect(throws: DanmakuMaskError.self) { try DanmakuMaskDecoder.frames(inSegment: file.subdata(in: s.offset..<(s.offset + 400))) }
    }

    /// A frame whose SVG is unreadable is left out; the others stay.
    @Test func unreadableFrameIsDropped() throws {
        func frame(_ time: Int, _ text: String) -> Data {
            var d = Data()
            d.append(contentsOf: withUnsafeBytes(of: Int32(text.utf8.count).bigEndian, Array.init))
            d.append(contentsOf: withUnsafeBytes(of: Int64(time).bigEndian, Array.init))
            return d + Data(text.utf8)
        }
        let svg = Data(#"<svg viewBox="0 0 32 18"><g transform="scale(1)"><path d="M0 0 l32 0 0 18 -32 0z"/></g></svg>"#.utf8)
        let good = "data:image/svg+xml;base64," + svg.base64EncodedString(options: .lineLength64Characters)
        let raw = frame(0, good) + frame(40, "data:image/png;base64,AAAA") + frame(80, good)
        let frames = try DanmakuMaskDecoder.frames(inSegment: gzip(raw))
        #expect(frames.map(\.time) == [0, 80])
        #expect(frames[0].shape == DanmakuMaskShape(viewBox: CGRect(x: 0, y: 0, width: 32, height: 18), paths: [[
            .move(.zero), .line(CGPoint(x: 32, y: 0)), .line(CGPoint(x: 32, y: 18)), .line(CGPoint(x: 0, y: 18)), .close,
        ]]))
    }
}

/// The time-to-frame lookup, on a made-up part: three 10-second segments of 25 fps frames (40 ms
/// apart, so frame times are exact).
@Suite struct DanmakuMaskTimelineTests {
    let timeline: DanmakuMaskTimeline

    init() throws {
        var header = Data("MASK".utf8) + Data([0, 0, 0, 1, 2, 0, 0, 0, 0, 0, 0, 3])
        for (k, start) in [0, 10000, 20000].enumerated() {
            header.append(contentsOf: withUnsafeBytes(of: Int64(start).bigEndian, Array.init))
            header.append(contentsOf: withUnsafeBytes(of: Int64(64 + k * 1000).bigEndian, Array.init))
        }
        timeline = DanmakuMaskTimeline(index: try DanmakuMaskIndex(header), fps: 25)
    }

    /// The decoded frames of segment `k`: 250 frames from its start.
    func frames(_ k: Int) -> [DanmakuMaskFrame] {
        let empty = DanmakuMaskShape(viewBox: CGRect(x: 0, y: 0, width: 320, height: 180), paths: [])
        return (0..<250).map { DanmakuMaskFrame(time: k * 10000 + $0 * 40, shape: empty) }
    }

    /// The (segment, frame) shown at `time`, if that segment is decoded.
    func pick(_ time: Double, decoded: Set<Int> = [0, 1, 2]) -> [Int]? {
        guard let s = timeline.index.segment(at: time), decoded.contains(s), let f = timeline.frame(at: time, in: frames(s)) else { return nil }
        return [s, f]
    }

    @Test func seek() {
        #expect(pick(5.0) == [0, 125])
        #expect(pick(5.039) == [0, 125])
        #expect(pick(5.05) == [0, 126])
        // Forward into a segment that is not decoded yet: no mask until it is, and it is asked for.
        #expect(pick(25.0, decoded: [0]) == nil)
        #expect(timeline.segmentsNeeded(at: 25.0, lookahead: 3) == [2])
        #expect(pick(25.0, decoded: [0, 2]) == [2, 125])
        // Back to the start, and across a segment boundary.
        #expect(pick(0.01) == [0, 0])
        #expect(pick(9.999) == [0, 249])
        #expect(pick(10.0) == [1, 0])
    }

    @Test func speedChange() {
        // The mask is drawn for when the screen shows it: one refresh ahead, at the playback rate.
        #expect(DanmakuMaskTimeline.time(10, rate: 1, delay: 0.02) == 10.02)
        #expect(DanmakuMaskTimeline.time(10, rate: 2, delay: 0.02) == 10.04)
        #expect(DanmakuMaskTimeline.time(10, rate: 0, delay: 0.02) == 10)
        // Half a second of 60 Hz refreshes from 10.01 s: the frames follow the video clock.
        func framesShown(rate: Double) -> [Int] {
            (0..<30).compactMap { tick in
                let video = 10.01 + Double(tick) / 60 * rate
                return pick(DanmakuMaskTimeline.time(video, rate: rate, delay: 1.0 / 60))?[1]
            }
        }
        let normal = framesShown(rate: 1), double = framesShown(rate: 2), half = framesShown(rate: 0.5), paused = framesShown(rate: 0)
        #expect(normal.count == 30 && double.count == 30 && half.count == 30 && paused.count == 30)
        #expect(normal.first == 0 && normal.last == 12)     // 10.01 + 30/60 s → frame 12 of segment 1
        #expect(double.first == 1 && double.last == 25)     // twice as far, and drawn twice as far ahead
        #expect(half.first == 0 && half.last == 6)
        #expect(Set(paused) == [0])
        for shown in [normal, double, half] { #expect(zip(shown, shown.dropFirst()).allSatisfy { $0 <= $1 }, "never backwards") }
    }

    @Test func endOfData() {
        // The last frame (29.96 s) shows for one and a half frames, then the mask stops.
        #expect(pick(29.99) == [2, 249])
        #expect(pick(30.01) == [2, 249])
        #expect(pick(30.03) == nil)
        #expect(pick(45) == nil)
        #expect(timeline.segmentsNeeded(at: 45, lookahead: 3) == [2])
        // Before the first frame.
        #expect(pick(-0.5) == nil)
        #expect(timeline.frame(at: 3, in: []) == nil)
    }

    @Test func segmentsToHaveReady() {
        #expect(timeline.segmentsNeeded(at: 0, lookahead: 3) == [0])
        #expect(timeline.segmentsNeeded(at: 6.9, lookahead: 3) == [0])
        #expect(timeline.segmentsNeeded(at: 7.0, lookahead: 3) == [0, 1])
        #expect(timeline.segmentsNeeded(at: 18, lookahead: 3) == [1, 2])
        #expect(timeline.segmentsNeeded(at: -2, lookahead: 3) == [0])
        #expect(timeline.segmentsNeeded(at: -5, lookahead: 3) == [])
    }
}

/// Range requests for mask bytes, against a server in memory that holds a 100-byte file.
@Suite struct DanmakuMaskBytesTests {
    let client: BiliClient = {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DanmakuMaskStubServer.self]
        return BiliClient(persistence: MemoryCookiePersistence(), configuration: config)
    }()

    @Test func rangeRequests() async throws {
        let url = try #require(URL(string: "https://stub.test/ranges.webmask"))
        #expect(try await client.danmakuMaskBytes(url, from: 0, to: 16) == DanmakuMaskStubServer.file.prefix(16))
        #expect(try await client.danmakuMaskBytes(url, from: 40, to: 48) == DanmakuMaskStubServer.file.subdata(in: 40..<48))
        #expect(try await client.danmakuMaskBytes(url, from: 90, to: nil) == DanmakuMaskStubServer.file.subdata(in: 90..<100))
    }

    /// A server that ignores the range and sends the whole file: the asked-for part is cut out.
    @Test func serverIgnoresTheRange() async throws {
        let url = try #require(URL(string: "https://stub.test/whole.webmask"))
        #expect(try await client.danmakuMaskBytes(url, from: 40, to: 48) == DanmakuMaskStubServer.file.subdata(in: 40..<48))
        #expect(try await client.danmakuMaskBytes(url, from: 90, to: 4096) == DanmakuMaskStubServer.file.subdata(in: 90..<100))
        await #expect(throws: DanmakuMaskError.truncated) { try await client.danmakuMaskBytes(url, from: 200, to: nil) }
    }
}

/// Serves `file`: `…/ranges.webmask` answers `Range: bytes=a-b` / `bytes=a-` with 206 and that
/// slice, `…/whole.webmask` ignores the header and answers 200 with everything.
final class DanmakuMaskStubServer: URLProtocol, @unchecked Sendable {
    static let file = Data((0..<100).map { UInt8($0) })

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        var status = 200
        var body = Self.file
        if url.path.hasSuffix("ranges.webmask"), let range = request.value(forHTTPHeaderField: "Range"), range.hasPrefix("bytes=") {
            let bounds = range.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
            let start = bounds.first.flatMap { $0 } ?? 0
            let end = min((bounds.count > 1 ? bounds[1] : nil).map { $0 + 1 } ?? Self.file.count, Self.file.count)
            status = 206
            body = Self.file.subdata(in: start..<end)
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// A gzip member around `data`: header with no optional fields, raw deflate, CRC-32 and length.
func gzip(_ data: Data) throws -> Data {
    let deflated = try (data as NSData).compressed(using: .zlib) as Data
    var crc: UInt32 = 0xFFFF_FFFF
    for byte in data {
        crc ^= UInt32(byte)
        for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
    }
    var out = Data([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 0xFF]) + deflated
    out.append(contentsOf: withUnsafeBytes(of: (~crc).littleEndian, Array.init))
    out.append(contentsOf: withUnsafeBytes(of: UInt32(truncatingIfNeeded: data.count).littleEndian, Array.init))
    return out
}
