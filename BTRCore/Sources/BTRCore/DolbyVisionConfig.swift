import Foundation

/// Reads the Dolby Vision decoder configuration (`dvcC` / `dvvC` / `dvwC` box) from an fMP4 init
/// segment. Bilibili's playurl only reports the base-layer codec (e.g. `hvc1.2.4.H150.90` for
/// qn 126), so the profile / level / compatibility ID needed for HLS `SUPPLEMENTAL-CODECS` and
/// `VIDEO-RANGE` must come from the file itself.
///
/// Observed 2026-12: Bilibili 杜比视界 = profile 8, bl_signal_compatibility_id 4 (HLG base layer).
public enum DolbyVisionConfig {
    public static func parse(initSegment data: Data) -> DolbyVisionInfo? {
        let bytes = [UInt8](data)
        for tag in ["dvcC", "dvvC", "dvwC"] {
            let t = Array(tag.utf8)
            guard bytes.count >= 4 + 5 else { continue }
            var i = 0
            while i + 4 + 5 <= bytes.count {
                if bytes[i] == t[0], bytes[i + 1] == t[1], bytes[i + 2] == t[2], bytes[i + 3] == t[3] {
                    let p = i + 4
                    // dv_version_major(8) dv_version_minor(8)
                    // dv_profile(7) dv_level(6) rpu(1) el(1) bl(1) dv_bl_signal_compatibility_id(4) ...
                    let profile = Int(bytes[p + 2] >> 1)
                    let level = Int((bytes[p + 2] & 1) << 5) | Int(bytes[p + 3] >> 3)
                    let compat = Int(bytes[p + 4] >> 4)
                    guard profile > 0, level > 0 else { return nil }
                    return DolbyVisionInfo(profile: profile, level: level, compatibilityID: compat)
                }
                i += 1
            }
        }
        return nil
    }
}
