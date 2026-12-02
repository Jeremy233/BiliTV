import Foundation

// Ported from Bilibili-thread-ripper (MIT, © 2026 Bilibili-thread-ripper contributors),
// https://github.com/MrTangLuyao/Bilibili-thread-ripper — see THIRD-PARTY-NOTICES.md.

// Port of BTR src/sidx.js, plus top-level box scanning to locate the init / index ranges
// when the DASH manifest does not give them.

public struct SIDXSegment: Hashable, Sendable {
    public let index: Int
    /// Absolute byte range within the media file.
    public let range: ByteRange
    /// Presentation time in timescale units.
    public let time: UInt64
    public let duration: UInt32
    public let startTime: Double
    public let endTime: Double
    public let durationSeconds: Double
}

public struct SIDXIndex: Hashable, Sendable {
    public let earliestPresentationTime: UInt64
    public let firstOffset: UInt64
    public let timescale: UInt32
    public let segments: [SIDXSegment]
    public var totalDuration: Double { segments.last.map { $0.endTime - (segments.first?.startTime ?? 0) } ?? 0 }
}

/// A top-level ISO BMFF box found in a byte buffer.
public struct BoxInfo: Hashable, Sendable {
    public let type: String
    public let range: ByteRange
}

/// Init segment (ftyp+moov) and index (sidx) located from the head of a file.
public struct MediaLayout: Hashable, Sendable {
    public let initRange: ByteRange
    public let indexRange: ByteRange
}

public enum SIDXParser {
    @inline(__always) static func u32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) << 24 | UInt32(b[o + 1]) << 16 | UInt32(b[o + 2]) << 8 | UInt32(b[o + 3])
    }
    @inline(__always) static func u16(_ b: [UInt8], _ o: Int) -> UInt16 { UInt16(b[o]) << 8 | UInt16(b[o + 1]) }
    @inline(__always) static func u64(_ b: [UInt8], _ o: Int) -> UInt64 { UInt64(u32(b, o)) << 32 | UInt64(u32(b, o + 4)) }
    static func type(_ b: [UInt8], _ o: Int) -> String { String(decoding: b[o..<(o + 4)], as: UTF8.self) }

    /// Walk the top-level boxes. Stops at the first truncated / malformed one.
    public static func boxes(in data: Data, absoluteStart: Int = 0) -> [BoxInfo] {
        let b = [UInt8](data)
        var out: [BoxInfo] = []
        var o = 0
        while o + 8 <= b.count {
            var size = Int(u32(b, o))
            let t = type(b, o + 4)
            if size == 1 {
                guard o + 16 <= b.count, u64(b, o + 8) < UInt64(Int.max) else { break }
                size = Int(u64(b, o + 8))
            } else if size == 0 {
                size = b.count - o
            }
            guard size >= 8 else { break }
            out.append(BoxInfo(type: t, range: ByteRange(start: absoluteStart + o, length: size)))
            o += size
        }
        return out
    }

    /// Init = everything before the sidx (ftyp + moov); index = the sidx box. The head of the
    /// file must reach at least the sidx header for this to succeed.
    public static func locateLayout(head: Data) -> MediaLayout? {
        let all = boxes(in: head)
        guard let sidx = all.first(where: { $0.type == "sidx" }), sidx.range.start > 0,
              all.contains(where: { $0.type == "moov" && $0.range.end < sidx.range.start }) else { return nil }
        return MediaLayout(initRange: ByteRange(start: 0, end: sidx.range.start - 1), indexRange: sidx.range)
    }

    /// Parse the first `sidx` in `data`. `absoluteStart` is the file offset of `data[0]`.
    /// Mirrors BTR: rejects 0 timescale, version > 1, >10000 references, zero-size references;
    /// skips (but advances over) hierarchical (type 1) references.
    public static func parse(_ data: Data, absoluteStart: Int = 0) -> SIDXIndex? {
        let b = [UInt8](data)
        var boxOffset = 0
        while boxOffset + 8 <= b.count {
            var boxSize = Int(u32(b, boxOffset))
            let t = type(b, boxOffset + 4)
            var header = 8
            if boxSize == 1 {
                guard boxOffset + 16 <= b.count else { return nil }
                let v = u64(b, boxOffset + 8)
                guard v <= UInt64(Int.max) else { return nil }
                boxSize = Int(v); header = 16
            } else if boxSize == 0 {
                boxSize = b.count - boxOffset
            }
            guard boxSize > 0, boxSize >= header, boxOffset + boxSize <= b.count else { return nil }
            let boxEnd = boxOffset + boxSize
            if t == "sidx" {
                var c = boxOffset + header
                guard c + 12 <= boxEnd else { return nil }
                let version = b[c]
                c += 4 // version + flags
                c += 4 // reference_ID
                let timescale = u32(b, c); c += 4
                guard timescale != 0 else { return nil }
                let ept: UInt64, firstOffset: UInt64
                if version == 0 {
                    guard c + 8 <= boxEnd else { return nil }
                    ept = UInt64(u32(b, c)); firstOffset = UInt64(u32(b, c + 4)); c += 8
                } else if version == 1 {
                    guard c + 16 <= boxEnd else { return nil }
                    ept = u64(b, c); firstOffset = u64(b, c + 8); c += 16
                } else { return nil }
                c += 2 // reserved
                guard c + 2 <= boxEnd else { return nil }
                let count = Int(u16(b, c)); c += 2
                guard count >= 1, count <= 10000, c + count * 12 <= boxEnd else { return nil }
                guard firstOffset < UInt64(Int.max / 2) else { return nil }
                var byteCursor = absoluteStart + boxEnd + Int(firstOffset)
                var timeCursor = ept
                var segments: [SIDXSegment] = []
                for _ in 0..<count {
                    let ref = u32(b, c)
                    let refType = ref >> 31
                    let size = Int(ref & 0x7fff_ffff)
                    let duration = u32(b, c + 4)
                    c += 12
                    guard size > 0 else { return nil }
                    if refType == 0 {
                        let ts = Double(timescale)
                        segments.append(SIDXSegment(
                            index: segments.count, range: ByteRange(start: byteCursor, length: size),
                            time: timeCursor, duration: duration,
                            startTime: Double(timeCursor) / ts, endTime: Double(timeCursor + UInt64(duration)) / ts,
                            durationSeconds: Double(duration) / ts))
                    }
                    byteCursor += size
                    timeCursor += UInt64(duration)
                }
                guard !segments.isEmpty else { return nil }
                return SIDXIndex(earliestPresentationTime: ept, firstOffset: firstOffset, timescale: timescale, segments: segments)
            }
            boxOffset = boxEnd
        }
        return nil
    }

    /// Index of the segment playing at `seconds` (binary search, clamped), -1 when empty.
    public static func segmentIndex(at seconds: Double, in segments: [SIDXSegment]) -> Int {
        guard !segments.isEmpty else { return -1 }
        let target = max(0, seconds.isFinite ? seconds : 0)
        var low = 0, high = segments.count - 1
        while low <= high {
            let mid = (low + high) >> 1
            let s = segments[mid]
            if target < s.startTime { high = mid - 1 } else if target >= s.endTime { low = mid + 1 } else { return mid }
        }
        return max(0, min(segments.count - 1, low))
    }
}

/// Patches an fMP4 init segment so Apple's HLS stack accepts it: `hev1`→`hvc1` and
/// `dvhe`→`dvh1` sample entries (same size, parameter sets must already be in hvcC, which
/// is true for Bilibili's encodes in practice — see the report's open risks).
public enum InitSegmentPatcher {
    static let containers: Set<String> = ["moov", "trak", "mdia", "minf", "stbl"]
    static let renames: [String: String] = ["hev1": "hvc1", "dvhe": "dvh1"]

    /// Returns the patched bytes and the sample-entry fourccs found (after patching).
    public static func patch(_ data: Data) -> (data: Data, sampleEntries: [String]) {
        var b = [UInt8](data)
        var found: [String] = []
        walk(&b, from: 0, to: b.count, found: &found)
        return (Data(b), found)
    }

    private static func walk(_ b: inout [UInt8], from: Int, to: Int, found: inout [String]) {
        var o = from
        while o + 8 <= to {
            let size = Int(SIDXParser.u32(b, o))
            guard size >= 8, o + size <= to else { return }
            let t = SIDXParser.type(b, o + 4)
            if containers.contains(t) {
                walk(&b, from: o + 8, to: o + size, found: &found)
            } else if t == "stsd", o + 16 <= o + size {
                // full box header (4) + entry_count (4), then sample entries.
                let count = Int(SIDXParser.u32(b, o + 12))
                var e = o + 16
                for _ in 0..<count where e + 8 <= o + size {
                    let es = Int(SIDXParser.u32(b, e))
                    var et = SIDXParser.type(b, e + 4)
                    if let renamed = renames[et] {
                        b.replaceSubrange((e + 4)..<(e + 8), with: Array(renamed.utf8))
                        et = renamed
                    }
                    found.append(et)
                    guard es >= 8 else { break }
                    e += es
                }
            }
            o += size
        }
    }

    /// The codec string matching a patched sample entry.
    public static func patchCodecs(_ codecs: String) -> String {
        codecs.split(separator: ",").map { part -> String in
            let p = part.trimmingCharacters(in: .whitespaces)
            for (from, to) in renames where p.hasPrefix(from + ".") || p == from { return to + p.dropFirst(4) }
            return p
        }.joined(separator: ",")
    }
}
