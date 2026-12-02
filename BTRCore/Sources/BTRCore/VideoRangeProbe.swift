import CoreMedia
import CoreVideo
import Foundation

/// Reads the HDR transfer function from an HEVC init segment (`hvcC` parameter sets, via CoreMedia),
/// so `VIDEO-RANGE` comes from the stream itself rather than from the qn.
///
/// Why: Bilibili reports the same codec string (`hvc1.2.4.H150.90`) for HDR真彩 (qn 125) and for
/// 杜比视界 (qn 126), and the transfer differs: 125 was PQ (HDR10) and 126 an HLG base layer when
/// checked in 2026-12. Some uploads may differ, so probe each file.
public enum VideoRangeProbe {
    public static func dynamicRange(initSegment data: Data) -> VideoDynamicRange? {
        guard let sets = hevcParameterSets(data), !sets.isEmpty,
              let fd = formatDescription(sets),
              let ext = CMFormatDescriptionGetExtensions(fd) as? [String: Any] else { return nil }
        switch ext[kCVImageBufferTransferFunctionKey as String] as? String {
        case String(kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ): return .pq
        case String(kCVImageBufferTransferFunction_ITU_R_2100_HLG): return .hlg
        case .some: return .sdr
        case .none: return nil
        }
    }

    /// VPS / SPS / PPS NAL units from the first `hvcC` box (ISO/IEC 14496-15 §8.3.3).
    static func hevcParameterSets(_ data: Data) -> [Data]? {
        let b = [UInt8](data)
        let tag: [UInt8] = Array("hvcC".utf8)
        guard let at = (0..<max(0, b.count - 4)).first(where: { Array(b[$0..<$0 + 4]) == tag }) else { return nil }
        var p = at + 4 + 22           // fixed part of HEVCDecoderConfigurationRecord
        guard p < b.count else { return nil }
        let arrays = Int(b[p]); p += 1
        var out: [Data] = []
        for _ in 0..<arrays {
            guard p + 3 <= b.count else { return nil }
            let type = b[p] & 0x3f
            let n = Int(b[p + 1]) << 8 | Int(b[p + 2]); p += 3
            for _ in 0..<n {
                guard p + 2 <= b.count else { return nil }
                let len = Int(b[p]) << 8 | Int(b[p + 1]); p += 2
                guard p + len <= b.count else { return nil }
                if (32...34).contains(type) { out.append(Data(b[p..<p + len])) }   // VPS, SPS, PPS
                p += len
            }
        }
        return out
    }

    static func formatDescription(_ sets: [Data]) -> CMFormatDescription? {
        let buffers = sets.map { d -> UnsafeMutablePointer<UInt8> in
            let m = UnsafeMutablePointer<UInt8>.allocate(capacity: d.count)
            d.copyBytes(to: m, count: d.count)
            return m
        }
        defer { buffers.forEach { $0.deallocate() } }
        let pointers = buffers.map { UnsafePointer($0) }
        let sizes = sets.map(\.count)
        var fd: CMFormatDescription?
        let status = CMVideoFormatDescriptionCreateFromHEVCParameterSets(
            allocator: kCFAllocatorDefault, parameterSetCount: sets.count, parameterSetPointers: pointers,
            parameterSetSizes: sizes, nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &fd)
        return status == noErr ? fd : nil
    }
}
