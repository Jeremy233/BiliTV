import Foundation

// Ported from Bilibili-thread-ripper (MIT, © 2026 Bilibili-thread-ripper contributors),
// https://github.com/MrTangLuyao/Bilibili-thread-ripper — see THIRD-PARTY-NOTICES.md.

// Port of BTR src/range-core.js. Pure functions plus the byte-capped range cache.

/// An inclusive byte range `start...end`.
public struct ByteRange: Hashable, Sendable, CustomStringConvertible {
    public let start: Int
    public let end: Int
    public var length: Int { end - start + 1 }

    public init(start: Int, end: Int) {
        precondition(end >= start, "ByteRange end < start")
        self.start = start
        self.end = end
    }

    public init(start: Int, length: Int) { self.init(start: start, end: start + length - 1) }

    public func contains(_ other: ByteRange) -> Bool { other.start >= start && other.end <= end }
    public func overlaps(_ other: ByteRange) -> Bool { other.start <= end && other.end >= start }
    public var description: String { "\(start)-\(end)" }
    /// `bytes=start-end` for a Range request header.
    public var rangeHeader: String { "bytes=\(start)-\(end)" }
    /// `length@offset` for `#EXT-X-BYTERANGE` / `BYTERANGE=`.
    public var hlsByteRange: String { "\(length)@\(start)" }
}

/// One piece of a split range (`splitRange`).
public struct RangePiece: Hashable, Sendable {
    public let index: Int
    public let range: ByteRange
    public var start: Int { range.start }
    public var end: Int { range.end }
    public var length: Int { range.length }
}

/// A parsed `Content-Range: bytes s-e/total` header. `total` is nil for `*`.
public struct ContentRange: Hashable, Sendable {
    public let range: ByteRange
    public let total: Int?
}

/// A parsed request `Range` header. BTR only accepts closed ranges; AVPlayer also sends
/// open-ended (`bytes=N-`) ones, so `end` is optional here.
public struct RequestedRange: Hashable, Sendable {
    public let start: Int
    public let end: Int?
}

public enum RangeCoreError: Error, Equatable, CustomStringConvertible {
    case overflow(offset: Int, expected: Int)
    case lengthMismatch(got: Int, expected: Int)

    public var description: String {
        switch self {
        case let .overflow(o, e): return "子区间超出目标长度 (\(o)/\(e))"
        case let .lengthMismatch(g, e): return "子区间长度不符：\(g)/\(e)"
        }
    }
}

public enum RangeCore {
    /// BTR keeps 128 KiB as the default floor of `splitRange` and never goes below 32 KiB.
    public static let defaultMinChunkBytes = 128 * 1024
    public static let absoluteMinChunkBytes = 32 * 1024
    public static let maxPieces = 512

    static let mediaSuffix = try! NSRegularExpression(pattern: #"\.(?:m4s|mp4|flv)$"#, options: [.caseInsensitive])
    static let mediaHost = try! NSRegularExpression(
        pattern: #"(?:^|\.)(?:bilivideo\.(?:com|cn|net)|akamaized\.net|szbdyd\.com|hdslb\.com|xycdn\.com|mountaintoys\.cn|nexusedgeio\.com|ahdohpiechei\.com)$"#,
        options: [.caseInsensitive])
    static let hostLabels = try! NSRegularExpression(
        pattern: #"^[a-z\d](?:[a-z\d-]*[a-z\d])?(?:\.[a-z\d](?:[a-z\d-]*[a-z\d])?)+$"#)

    static func matches(_ re: NSRegularExpression, _ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    private static func captures(_ pattern: String, _ text: String, options: NSRegularExpression.Options = []) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        let s = text.trimmingCharacters(in: .whitespaces)
        guard let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            guard r.location != NSNotFound, let rr = Range(r, in: s) else { return "" }
            return String(s[rr])
        }
    }

    /// `"0-99"` → 0...99.
    public static func parseByteRange(_ value: String) -> ByteRange? {
        guard let c = captures(#"^(\d+)-(\d+)$"#, value), let s = Int(c[0]), let e = Int(c[1]), e >= s else { return nil }
        return ByteRange(start: s, end: e)
    }

    /// `"bytes=0-99"` → 0...99 (closed ranges only, as BTR).
    public static func parseRangeHeader(_ value: String) -> ByteRange? {
        guard let r = parseRequestRange(value), let end = r.end else { return nil }
        return ByteRange(start: r.start, end: end)
    }

    /// `"bytes=0-99"` or `"bytes=100-"`. Suffix ranges (`bytes=-500`) and multi-ranges are not supported.
    public static func parseRequestRange(_ value: String) -> RequestedRange? {
        guard let c = captures(#"^bytes=(\d+)-(\d*)$"#, value, options: [.caseInsensitive]), let s = Int(c[0]) else { return nil }
        if c[1].isEmpty { return RequestedRange(start: s, end: nil) }
        guard let e = Int(c[1]), e >= s else { return nil }
        return RequestedRange(start: s, end: e)
    }

    /// `"bytes 0-99/1000"` → range + total. Rejects `total <= end`, as BTR.
    public static func parseContentRange(_ value: String?) -> ContentRange? {
        guard let value, let c = captures(#"^bytes\s+(\d+)-(\d+)/(\d+|\*)$"#, value, options: [.caseInsensitive]),
              let s = Int(c[0]), let e = Int(c[1]), e >= s else { return nil }
        if c[2] == "*" { return ContentRange(range: ByteRange(start: s, end: e), total: nil) }
        guard let total = Int(c[2]), total > e else { return nil }
        return ContentRange(range: ByteRange(start: s, end: e), total: total)
    }

    /// Split `start...end` into at most `concurrency` (≤512) nearly equal pieces of at least
    /// `minChunkBytes` (floor 32 KiB). The first `length % count` pieces get one extra byte.
    public static func splitRange(start: Int, end: Int, concurrency: Int, minChunkBytes: Int = defaultMinChunkBytes) -> [RangePiece] {
        let length = end - start + 1
        let limit = max(1, min(maxPieces, concurrency))
        let minimum = max(absoluteMinChunkBytes, minChunkBytes > 0 ? minChunkBytes : defaultMinChunkBytes)
        let count = max(1, min(limit, Int((Double(length) / Double(minimum)).rounded(.up))))
        let base = length / count
        let remainder = length % count
        var pieces: [RangePiece] = []
        pieces.reserveCapacity(count)
        var cursor = start
        for index in 0..<count {
            let size = base + (index < remainder ? 1 : 0)
            pieces.append(RangePiece(index: index, range: ByteRange(start: cursor, end: cursor + size - 1)))
            cursor += size
        }
        return pieces
    }

    public static func splitRange(_ range: ByteRange, concurrency: Int, minChunkBytes: Int = defaultMinChunkBytes) -> [RangePiece] {
        splitRange(start: range.start, end: range.end, concurrency: concurrency, minChunkBytes: minChunkBytes)
    }

    /// BiliTV: `splitRange`'s piece count, but sizes ramp linearly from ¼ to 1¾ of the even
    /// share. The pieces run in parallel, so on a bandwidth-bound link the small head pieces
    /// finish first and in-order bytes reach the player early instead of all at the end (when
    /// equal pieces finish together). Total time is unchanged when the link is the limit.
    public static func splitRangeRamped(_ range: ByteRange, concurrency: Int, minChunkBytes: Int = defaultMinChunkBytes) -> [RangePiece] {
        let even = splitRange(range, concurrency: concurrency, minChunkBytes: minChunkBytes)
        let n = even.count
        guard n >= 3 else { return even }
        let weights = (0..<n).map { 0.25 + 1.5 * Double($0) / Double(n - 1) }
        let sum = weights.reduce(0, +)
        var sizes = weights.map { max(1, Int(Double(range.length) * $0 / sum)) }
        sizes[n - 1] += range.length - sizes.reduce(0, +)
        var pieces: [RangePiece] = []
        var cursor = range.start
        for (i, size) in sizes.enumerated() {
            pieces.append(RangePiece(index: i, range: ByteRange(start: cursor, end: cursor + size - 1)))
            cursor += size
        }
        return pieces
    }

    /// Stitch pieces, verifying the total equals `expectedLength`.
    public static func concatChunks<S: Sequence>(_ chunks: S, expectedLength: Int) throws -> Data where S.Element == Data {
        var output = Data(capacity: expectedLength)
        for chunk in chunks {
            if output.count + chunk.count > expectedLength {
                throw RangeCoreError.overflow(offset: output.count + chunk.count, expected: expectedLength)
            }
            output.append(chunk)
        }
        guard output.count == expectedLength else { throw RangeCoreError.lengthMismatch(got: output.count, expected: expectedLength) }
        return output
    }

    public static func isBilibiliMediaURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return matches(mediaSuffix, url.path) && matches(mediaHost, host)
    }

    public static func isBilibiliMediaURL(_ string: String) -> Bool {
        guard let url = URL(string: string) else { return false }
        return isBilibiliMediaURL(url)
    }

    /// A host typed by hand for custom mode. Only Bilibili media hosts survive: signed
    /// addresses must never be sent anywhere else. Returns "" when refused.
    public static func normalizeCdnHost(_ value: String) -> String {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty, text.count <= 253 else { return "" }
        let withScheme = text.range(of: #"^[a-z][a-z\d+.-]*://"#, options: .regularExpression) != nil ? text : "https://\(text)"
        guard let host = URLComponents(string: withScheme)?.host?.lowercased(), !host.isEmpty else { return "" }
        return matches(hostLabels, host) && matches(mediaHost, host) ? host : ""
    }

    /// Bytes/s as the BTR panels print it.
    public static func formatSpeed(_ bps: Double) -> String {
        let v = max(0, bps)
        if v >= 1_048_576 { return String(format: v >= 10 * 1_048_576 ? "%.0f MB/s" : "%.1f MB/s", v / 1_048_576) }
        return "\(Int((v / 1024).rounded())) KB/s"
    }
}

/// Byte-capped LRU of non-overlapping byte ranges per file (BTR `createRangeCache`).
/// A request is answered only when every byte is held. Not thread-safe: owned by `Downloader`.
public final class RangeCache {
    private struct Piece { var start: Int; var end: Int; var bytes: Data; var used: Int }
    private struct File { var total: Int; var pieces: [Piece] }

    /// Byte cap; lowering it evicts least-recently-used ranges at once.
    public var limit: Int { didSet { limit = max(0, limit); evict() } }
    private var files: [String: File] = [:]
    public private(set) var size = 0
    private var clock = 0

    public init(limitBytes: Int) { self.limit = max(0, limitBytes) }

    /// Bytes `start...end` and the file's total length, or nil when not fully held.
    public func get(_ key: String, start: Int, end: Int) -> (bytes: Data, total: Int)? {
        guard var file = files[key], end >= start, end < file.total else { return nil }
        var output = Data(count: end - start + 1)
        var used: [Int] = []
        var at = start
        for (i, piece) in file.pieces.enumerated() {
            if piece.end < at { continue }
            if piece.start > at { return nil }
            let to = min(piece.end, end)
            let src = piece.bytes.startIndex + (at - piece.start)
            output.replaceSubrange((at - start)..<(to - start + 1), with: piece.bytes[src..<(src + to - at + 1)])
            used.append(i)
            at = to + 1
            if at > end { break }
        }
        if at <= end { return nil }
        clock += 1
        for i in used { file.pieces[i].used = clock }
        files[key] = file
        return (output, file.total)
    }

    public func put(_ key: String, start: Int, bytes: Data, total: Int) {
        let end = start + bytes.count - 1
        guard !bytes.isEmpty, bytes.count <= limit, end < total else { return }
        var file = files[key]
        if let f = file, f.total != total { drop(key); file = nil }
        var f = file ?? File(total: total, pieces: [])
        clock += 1
        var gaps: [(Int, Int)] = []
        var at = start
        for piece in f.pieces {
            if piece.end < at { continue }
            if piece.start > end { break }
            if piece.start > at { gaps.append((at, piece.start - 1)) }
            at = max(at, piece.end + 1)
            if at > end { break }
        }
        if at <= end { gaps.append((at, end)) }
        for (from, to) in gaps {
            let s = bytes.startIndex + (from - start)
            f.pieces.append(Piece(start: from, end: to, bytes: Data(bytes[s..<(s + to - from + 1)]), used: clock))
            size += to - from + 1
        }
        f.pieces.sort { $0.start < $1.start }
        files[key] = f
        evict()
    }

    public func clear() { files.removeAll(); size = 0 }

    private func drop(_ key: String) {
        guard let f = files.removeValue(forKey: key) else { return }
        for p in f.pieces { size -= p.bytes.count }
    }

    private func evict() {
        while size > limit {
            var oldest: (key: String, index: Int, used: Int)?
            for (key, f) in files {
                for (i, p) in f.pieces.enumerated() where oldest == nil || p.used < oldest!.used {
                    oldest = (key, i, p.used)
                }
            }
            guard let o = oldest, var f = files[o.key] else { return }
            size -= f.pieces[o.index].bytes.count
            f.pieces.remove(at: o.index)
            files[o.key] = f.pieces.isEmpty ? nil : f
        }
    }
}
