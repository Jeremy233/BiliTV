import Foundation
@testable import BTRCore

// All fixtures are synthetic: no real signed CDN URLs or captured media.
enum Fixture {
    static func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24 & 0xff), UInt8(v >> 16 & 0xff), UInt8(v >> 8 & 0xff), UInt8(v & 0xff)] }
    static func be16(_ v: UInt16) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xff)] }
    static func be64(_ v: UInt64) -> [UInt8] { be32(UInt32(v >> 32)) + be32(UInt32(v & 0xffff_ffff)) }

    static func box(_ type: String, _ payload: [UInt8]) -> [UInt8] { be32(UInt32(8 + payload.count)) + Array(type.utf8) + payload }

    struct Ref { var size: UInt32; var duration: UInt32; var hierarchical = false }

    static func sidx(version: UInt8 = 0, timescale: UInt32 = 1000, ept: UInt64 = 0, firstOffset: UInt64 = 0, refs: [Ref]) -> [UInt8] {
        var p: [UInt8] = [version, 0, 0, 0] + be32(1) + be32(timescale)
        if version == 0 { p += be32(UInt32(ept)) + be32(UInt32(firstOffset)) } else { p += be64(ept) + be64(firstOffset) }
        p += be16(0) + be16(UInt16(refs.count))
        for r in refs {
            p += be32((r.hierarchical ? 0x8000_0000 : 0) | r.size) + be32(r.duration) + be32(0x9000_0000)
        }
        return box("sidx", p)
    }

    /// ftyp + moov(trak/mdia/minf/stbl/stsd with one sample entry).
    static func initSegment(sampleEntry: String = "hev1") -> [UInt8] {
        let ftyp = box("ftyp", Array("iso5".utf8) + be32(1) + Array("iso5dash".utf8))
        let entry = box(sampleEntry, [UInt8](repeating: 0, count: 78) + box("hvcC", [1, 2, 3, 4]))
        let stsd = box("stsd", [0, 0, 0, 0] + be32(1) + entry)
        let moov = box("moov", box("mvhd", [UInt8](repeating: 0, count: 100)) +
                       box("trak", box("mdia", box("minf", box("stbl", stsd)))))
        return ftyp + moov
    }

    typealias File = (data: Data, initRange: ByteRange, indexRange: ByteRange)

    /// A complete small "DASH" file: init + sidx + media segments of the given sizes.
    static func dashFile(segmentSizes: [UInt32], durationMs: UInt32 = 2000, sampleEntry: String = "hev1") -> File {
        let ini = initSegment(sampleEntry: sampleEntry)
        let idx = sidx(refs: segmentSizes.map { Ref(size: $0, duration: durationMs) })
        var media: [UInt8] = []
        for (i, s) in segmentSizes.enumerated() { media += box("moof", [UInt8(i)] + [UInt8](repeating: UInt8(i & 0xff), count: Int(s) - 9)) }
        return (Data(ini + idx + media), ByteRange(start: 0, length: ini.count), ByteRange(start: ini.count, length: idx.count))
    }

    static func pattern(_ start: Int, _ length: Int) -> Data { Data((0..<length).map { UInt8((start + $0) % 251) }) }
}

/// In-memory transport for Downloader tests. Hosts can be dead (503), partial (sends a little
/// then breaks), slow, or serve a fixed file.
final class MockTransport: RangeTransport, @unchecked Sendable {
    enum Behavior { case ok, dead(Int), partial(Int), stallAfter(Int), slow(bytesPerChunk: Int, delayMs: UInt64) }
    let lock = NSLock()
    var behaviors: [String: Behavior] = [:]
    var fileLength: Int
    var file: Data?
    private(set) var requests: [(host: String, range: ByteRange, worker: Int, path: String)] = []
    private(set) var maxInFlight = 0
    private var inFlight = 0

    init(fileLength: Int = 8 * 1024 * 1024, file: Data? = nil) {
        self.fileLength = file?.count ?? fileLength
        self.file = file
    }

    var name: String { "mock" }
    func count(_ host: String) -> Int { lock.withLock { requests.filter { $0.host == host }.count } }
    func allRequests() -> [(host: String, range: ByteRange, worker: Int, path: String)] { lock.withLock { requests } }

    func bytes(_ r: ByteRange) -> Data { file.map { $0.subdata(in: r.start..<(r.end + 1)) } ?? Fixture.pattern(r.start, r.length) }

    func fetch(_ request: TransportRequest, into recorder: ByteRecorder) async throws -> TransportResponse {
        let host = request.url.host ?? ""
        let behavior: Behavior = lock.withLock {
            requests.append((host, request.range, request.worker, request.url.path))
            inFlight += 1; maxInFlight = max(maxInFlight, inFlight)
            return behaviors[host] ?? .ok
        }
        defer { lock.withLock { inFlight -= 1 } }
        try await Task.sleep(nanoseconds: 2_000_000)
        let ok = TransportResponse(status: 206, contentRange: ContentRange(range: request.range, total: fileLength),
                                   connection: ConnectionInfo(localPort: 50000 + request.worker, remoteAddress: host, remotePort: 443, protocolName: "mock"))
        let body = bytes(request.range)
        switch behavior {
        case .ok:
            recorder.append(body)
            return ok
        case let .dead(status):
            throw TransferFailure(.http(status), "HTTP \(status)")
        case let .partial(n):
            recorder.append(body.prefix(n))
            throw TransferFailure(.network, "连接中断")
        case let .stallAfter(n):
            recorder.append(body.prefix(n))
            try await Task.sleep(nanoseconds: 60_000_000_000)
            throw TransferFailure(.network, "unreachable")
        case let .slow(chunk, delay):
            var o = 0
            while o < body.count {
                try Task.checkCancellation()
                let n = min(chunk, body.count - o)
                recorder.append(body.subdata(in: o..<(o + n)))
                o += n
                try await Task.sleep(nanoseconds: delay * 1_000_000)
            }
            return ok
        }
    }

    func invalidate() {}
}

let mediaPath = "/upgcxcode/00/00/1/1-1-30080.m4s?deadline=0&os=x&upsig=REDACTED"
func mediaURL(_ host: String) -> URL { URL(string: "https://\(host)\(mediaPath)")! }

/// Bytes from a local file, standing in for the downloader behind the proxy.
struct FileByteSource: ByteSource {
    let url: URL
    let chunkSize: Int
    init(url: URL, chunkSize: Int = 64 * 1024) { self.url = url; self.chunkSize = chunkSize }

    func read(_ range: ByteRange, priority: RequestPriority, deadline: Double?,
                     onChunk: @escaping @Sendable (Data, Int?) async throws -> Void) async throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let total = Int(try handle.seekToEnd())
        guard range.end < total else { throw TransferFailure(.http(416), "range beyond file") }
        try handle.seek(toOffset: UInt64(range.start))
        var remaining = range.length
        while remaining > 0 {
            let d = handle.readData(ofLength: min(chunkSize, remaining))
            guard !d.isEmpty else { throw TransferFailure(.invalid, "short read") }
            remaining -= d.count
            try await onChunk(d, total)
        }
    }

    func prefetch(_ range: ByteRange) async {}
}
