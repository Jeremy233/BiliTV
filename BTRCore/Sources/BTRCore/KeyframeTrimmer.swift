import Foundation

/// Finds where a fragmented-MP4 fragment's first sample (its keyframe) ends.
///
/// An HLS I-frame playlist entry must hold just the keyframe: the `moof` plus the start of the
/// `mdat` up to the end of the first sample. Given a whole fragment instead, AVPlayer keeps
/// re-requesting and abandoning it, and the scrubbing thumbnails never appear. This is the same
/// cut Apple's segmenter makes: `moof` unchanged, `mdat` truncated after the first sample.
enum KeyframeTrimmer {
    /// Length of the prefix of `fragment` that ends with its first sample, or nil when the boxes
    /// can't be read. `fragment` may be just the start of the fragment, as long as it holds the
    /// whole `moof`; the result can then be longer than `fragment`. `fragmentOffset` is the
    /// fragment's position in the file (needed only when `tfhd` has an absolute base data offset).
    static func keyframeLength(in fragment: Data, fragmentOffset: Int = 0) -> Int? {
        let d = [UInt8](fragment)
        guard let moof = box("moof", in: d, from: 0, to: d.count),
              let traf = box("traf", in: d, from: moof.body, to: moof.end),
              let tfhd = box("tfhd", in: d, from: traf.body, to: traf.end),
              let trun = box("trun", in: d, from: traf.body, to: traf.end) else { return nil }

        // tfhd: version+flags, track_ID, then optional fields in flag order.
        let tfFlags = u32(d, tfhd.body) & 0x00FF_FFFF
        var p = tfhd.body + 8
        var baseOffset = moof.start // default-base-is-moof, and the first traf's default
        if tfFlags & 0x01 != 0 { baseOffset = Int(u64(d, p)) - fragmentOffset; p += 8 }
        if tfFlags & 0x02 != 0 { p += 4 }
        if tfFlags & 0x08 != 0 { p += 4 }
        var defaultSize: Int?
        if tfFlags & 0x10 != 0 { defaultSize = Int(u32(d, p)) }

        // trun: version+flags, sample_count, [data_offset], [first_sample_flags], samples…
        let trFlags = u32(d, trun.body) & 0x00FF_FFFF
        guard u32(d, trun.body + 4) > 0 else { return nil }
        var q = trun.body + 8
        var dataStart: Int
        if trFlags & 0x001 != 0 {
            dataStart = baseOffset + Int(Int32(bitPattern: u32(d, q))); q += 4
        } else {
            // No data offset: the sample data starts right after the mdat header that follows moof.
            guard moof.end + 8 <= d.count, Array(d[(moof.end + 4)..<(moof.end + 8)]) == Array("mdat".utf8) else { return nil }
            dataStart = moof.end + (u32(d, moof.end) == 1 ? 16 : 8)
        }
        if trFlags & 0x004 != 0 { q += 4 }
        if trFlags & 0x100 != 0 { q += 4 }
        let size: Int
        if trFlags & 0x200 != 0 { size = Int(u32(d, q)) } else if let defaultSize { size = defaultSize } else { return nil }

        let end = dataStart + size
        guard size > 0, dataStart >= moof.end else { return nil }
        return end
    }

    private struct Box { let start: Int, body: Int, end: Int }

    /// First box of `type` among the siblings in `from..<to`.
    private static func box(_ type: String, in d: [UInt8], from: Int, to: Int) -> Box? {
        let want = Array(type.utf8)
        var i = from
        while i + 8 <= to {
            var size = Int(u32(d, i))
            var header = 8
            if size == 1 {
                guard i + 16 <= to else { return nil }
                size = Int(u64(d, i + 8)); header = 16
            } else if size == 0 {
                size = to - i
            }
            guard size >= header else { return nil }
            if Array(d[(i + 4)..<(i + 8)]) == want {
                guard i + size <= to else { return nil } // truncated: read more first
                return Box(start: i, body: i + header, end: i + size)
            }
            i += size
        }
        return nil
    }

    private static func u32(_ d: [UInt8], _ i: Int) -> UInt32 {
        guard i + 4 <= d.count else { return 0 }
        return UInt32(d[i]) << 24 | UInt32(d[i + 1]) << 16 | UInt32(d[i + 2]) << 8 | UInt32(d[i + 3])
    }

    private static func u64(_ d: [UInt8], _ i: Int) -> UInt64 { UInt64(u32(d, i)) << 32 | UInt64(u32(d, i + 4)) }
}
