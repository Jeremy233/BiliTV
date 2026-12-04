import Foundation

// DASH (SegmentBase + sidx) → HLS (fMP4, EXT-X-MAP + EXT-X-BYTERANGE). Inputs are plain
// structs so BTRCore stays independent of BiliKit; the app maps Bilibili's playurl JSON here.

public enum VideoDynamicRange: String, Sendable, Codable { case sdr = "SDR", pq = "PQ", hlg = "HLG" }

public struct DolbyVisionInfo: Hashable, Sendable, Codable {
    /// 5 (single layer, IPTPQc2) or 8 (HEVC base layer + RPU). 10 = AV1 based.
    public var profile: Int
    /// dv_level, e.g. 6 for 2160p30, 9 for 2160p60.
    public var level: Int
    /// bl_signal_compatibility_id for profile 8: 1 = HDR10, 2 = SDR, 4 = HLG.
    public var compatibilityID: Int
    public init(profile: Int, level: Int, compatibilityID: Int = 0) {
        self.profile = profile; self.level = level; self.compatibilityID = compatibilityID
    }
}

public struct HLSSegment: Hashable, Sendable, Codable {
    public var range: ByteRange
    public var duration: Double
    public init(range: ByteRange, duration: Double) { self.range = range; self.duration = duration }
}

extension ByteRange: Codable {
    enum CodingKeys: String, CodingKey { case start, end }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(start: try c.decode(Int.self, forKey: .start), end: try c.decode(Int.self, forKey: .end))
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(start, forKey: .start); try c.encode(end, forKey: .end)
    }
}

public extension Array where Element == HLSSegment {
    init(sidx: SIDXIndex) { self = sidx.segments.map { HLSSegment(range: $0.range, duration: $0.durationSeconds) } }
}

public struct HLSVideoRendition: Hashable, Sendable {
    public var id: String
    /// Codec string from the DASH representation (`hev1.1.6.L150.90`, `avc1.640033`, `dvh1.05.06`, `av01…`).
    public var codecs: String
    /// Declared bandwidth in bits/s (used when no segments are known).
    public var bandwidth: Int
    public var width: Int
    public var height: Int
    public var frameRate: Double?
    public var dynamicRange: VideoDynamicRange
    public var dolbyVision: DolbyVisionInfo?
    /// HEVC codec string of a Dolby Vision profile 8 base layer, if known.
    public var baseLayerCodecs: String?
    public var initRange: ByteRange
    public var segments: [HLSSegment]
    /// URI of the media file (served by LocalProxy), e.g. `/media/v-120.m4s`.
    public var mediaURI: String
    /// URI of this rendition's media playlist, e.g. `/video/v-120.m3u8`.
    public var playlistURI: String

    public init(id: String, codecs: String, bandwidth: Int, width: Int, height: Int, frameRate: Double? = nil,
                dynamicRange: VideoDynamicRange = .sdr, dolbyVision: DolbyVisionInfo? = nil, baseLayerCodecs: String? = nil,
                initRange: ByteRange, segments: [HLSSegment], mediaURI: String? = nil, playlistURI: String? = nil) {
        self.id = id; self.codecs = codecs; self.bandwidth = bandwidth; self.width = width; self.height = height
        self.frameRate = frameRate; self.dynamicRange = dynamicRange; self.dolbyVision = dolbyVision
        self.baseLayerCodecs = baseLayerCodecs; self.initRange = initRange; self.segments = segments
        self.mediaURI = mediaURI ?? "/media/\(id).m4s"; self.playlistURI = playlistURI ?? "/video/\(id).m3u8"
    }
}

public struct HLSAudioRendition: Hashable, Sendable {
    public var id: String
    /// `mp4a.40.2`, `ec-3`, `fLaC`.
    public var codecs: String
    public var bandwidth: Int
    public var channels: Int?
    /// Dolby Atmos (E-AC-3 JOC): Apple's HLS spec wants `CHANNELS="16/JOC"`.
    public var isAtmos = false
    public var name: String
    public var language: String?
    public var isDefault: Bool
    public var initRange: ByteRange
    public var segments: [HLSSegment]
    public var mediaURI: String
    public var playlistURI: String

    public init(id: String, codecs: String, bandwidth: Int, channels: Int? = 2, name: String? = nil, language: String? = nil,
                isDefault: Bool = false, initRange: ByteRange, segments: [HLSSegment], mediaURI: String? = nil, playlistURI: String? = nil) {
        self.id = id; self.codecs = codecs; self.bandwidth = bandwidth; self.channels = channels; self.name = name ?? id
        self.language = language; self.isDefault = isDefault; self.initRange = initRange; self.segments = segments
        self.mediaURI = mediaURI ?? "/media/\(id).m4s"; self.playlistURI = playlistURI ?? "/audio/\(id).m3u8"
    }
}

public enum HLSGenerator {
    public static let version = 7

    /// CODECS / SUPPLEMENTAL-CODECS / VIDEO-RANGE for a video rendition, following Apple's HLS
    /// authoring spec for Dolby Vision:
    ///  - P5:  CODECS=dvh1.05.LL, VIDEO-RANGE=PQ
    ///  - P8.1: CODECS=<hvc1 base>, SUPPLEMENTAL-CODECS=dvh1.08.LL/db1p, VIDEO-RANGE=PQ
    ///  - P8.2: … /db2g, VIDEO-RANGE=SDR      - P8.4: … /db4h, VIDEO-RANGE=HLG
    ///  - P10 (AV1): CODECS=dav1.10.LL, VIDEO-RANGE=PQ
    /// `hev1`/`dvhe` are rewritten to `hvc1`/`dvh1` because LocalProxy patches the init segment's
    /// sample entry the same way (Apple's HLS only accepts the in-band-parameter-set-free forms).
    public static func videoCodecAttributes(_ v: HLSVideoRendition) -> (codecs: String, supplemental: String?, range: VideoDynamicRange) {
        let primary = InitSegmentPatcher.patchCodecs(v.codecs)
        guard let dv = v.dolbyVision else { return (primary, nil, v.dynamicRange) }
        let level = String(format: "%02d", dv.level)
        switch dv.profile {
        case 5:
            return (primary.hasPrefix("dvh1") ? primary : "dvh1.05.\(level)", nil, .pq)
        case 8:
            let base = v.baseLayerCodecs.map(InitSegmentPatcher.patchCodecs)
                ?? (primary.hasPrefix("hvc1") ? primary : "hvc1.2.4.L153.b0")
            let (brand, range): (String, VideoDynamicRange) = switch dv.compatibilityID {
            case 2: ("db2g", .sdr)
            case 4: ("db4h", .hlg)
            default: ("db1p", .pq)
            }
            return (base, "dvh1.08.\(level)/\(brand)", range)
        case 10:
            return (primary.hasPrefix("dav1") ? primary : "dav1.10.\(level)", nil, .pq)
        default:
            return (primary, nil, v.dynamicRange == .sdr ? .pq : v.dynamicRange)
        }
    }

    /// Peak / average bits per second from segment sizes; declared bandwidth when none.
    public static func bitrates(segments: [HLSSegment], declared: Int) -> (peak: Int, average: Int) {
        let usable = segments.filter { $0.duration > 0 }
        guard !usable.isEmpty else { return (declared, declared) }
        let peak = usable.map { Double($0.range.length * 8) / $0.duration }.max()!
        let bytes = usable.reduce(0) { $0 + $1.range.length }
        let seconds = usable.reduce(0) { $0 + $1.duration }
        return (Int(peak.rounded(.up)), Int((Double(bytes * 8) / seconds).rounded(.up)))
    }

    static func audioFamily(_ codecs: String) -> String {
        String(codecs.split(separator: ".").first ?? "audio").lowercased().replacingOccurrences(of: "-", with: "")
    }

    static func quote(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "'") + "\"" }

    /// Master playlist. Each audio codec family gets its own group; each video rendition is
    /// listed once per group (Apple requires a variant's CODECS to cover its audio group).
    public static func masterPlaylist(videos: [HLSVideoRendition], audios: [HLSAudioRendition],
                                      iframes: [HLSVideoRendition] = []) -> String {
        var lines = ["#EXTM3U", "#EXT-X-VERSION:\(version)", "#EXT-X-INDEPENDENT-SEGMENTS"]
        var groups: [(id: String, family: String, audios: [HLSAudioRendition])] = []
        for a in audios {
            let family = audioFamily(a.codecs)
            if let i = groups.firstIndex(where: { $0.family == family }) { groups[i].audios.append(a) }
            else { groups.append(("aud-\(family)", family, [a])) }
        }
        // AVPlayer starts with the first variant it can play, so list the richer audio (E-AC-3 /
        // FLAC) first and plain AAC last, as the fallback.
        groups.sort { ($0.family == "mp4a" ? 1 : 0) < ($1.family == "mp4a" ? 1 : 0) }
        for g in groups {
            let defaultIndex = g.audios.firstIndex(where: \.isDefault) ?? 0
            for (i, a) in g.audios.enumerated() {
                var attrs = ["TYPE=AUDIO", "GROUP-ID=\(quote(g.id))", "NAME=\(quote(a.name))"]
                if let lang = a.language { attrs.append("LANGUAGE=\(quote(lang))") }
                attrs.append("DEFAULT=\(i == defaultIndex ? "YES" : "NO")")
                attrs.append("AUTOSELECT=YES")
                if a.isAtmos { attrs.append("CHANNELS=\(quote("16/JOC"))") }
                else if let ch = a.channels { attrs.append("CHANNELS=\(quote(String(ch)))") }
                attrs.append("URI=\(quote(a.playlistURI))")
                lines.append("#EXT-X-MEDIA:" + attrs.joined(separator: ","))
            }
        }
        let audioChoices: [(id: String, codecs: String, peak: Int, average: Int)?] = groups.isEmpty ? [nil] : groups.map { g in
            let rates = g.audios.map { bitrates(segments: $0.segments, declared: $0.bandwidth) }
            return (g.id, InitSegmentPatcher.patchCodecs(g.audios[0].codecs), rates.map(\.peak).max() ?? 0, rates.map(\.average).max() ?? 0)
        }
        for v in videos.sorted(by: { ($0.height, $0.bandwidth) > ($1.height, $1.bandwidth) }) {
            let attrs = videoCodecAttributes(v)
            let rates = bitrates(segments: v.segments, declared: v.bandwidth)
            for audio in audioChoices {
                var a = ["BANDWIDTH=\(rates.peak + (audio?.peak ?? 0))", "AVERAGE-BANDWIDTH=\(rates.average + (audio?.average ?? 0))"]
                let codecs = [attrs.codecs, audio?.codecs].compactMap { $0 }.joined(separator: ",")
                a.append("CODECS=\(quote(codecs))")
                if let s = attrs.supplemental { a.append("SUPPLEMENTAL-CODECS=\(quote(s))") }
                a.append("RESOLUTION=\(v.width)x\(v.height)")
                if let fr = v.frameRate, fr > 0 { a.append("FRAME-RATE=\(String(format: "%.3f", fr))") }
                a.append("VIDEO-RANGE=\(attrs.range.rawValue)")
                if let audio { a.append("AUDIO=\(quote(audio.id))") }
                lines.append("#EXT-X-STREAM-INF:" + a.joined(separator: ","))
                lines.append(v.playlistURI)
            }
        }
        // Scrubbing thumbnails: AVPlayer reads these only in trick-play / while scrubbing.
        for f in iframes {
            let attrs = videoCodecAttributes(f)
            let rates = bitrates(segments: f.segments, declared: f.bandwidth)
            var a = ["BANDWIDTH=\(rates.peak)", "CODECS=\(quote(attrs.codecs))", "RESOLUTION=\(f.width)x\(f.height)"]
            a.append("VIDEO-RANGE=\(attrs.range.rawValue)")
            a.append("URI=\(quote(f.playlistURI))")
            lines.append("#EXT-X-I-FRAME-STREAM-INF:" + a.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// I-frame playlist: one entry per (low-res) fragment, each pointing at `keyframeURI`, which
    /// the proxy answers with just the fragment's keyframe (see `KeyframeTrimmer`). The sizes
    /// aren't known until the fragment is read, so these are whole resources, not byte ranges.
    public static func iFramePlaylist(_ v: HLSVideoRendition) -> String {
        let target = Int((v.segments.map(\.duration).max() ?? 1).rounded(.up))
        var lines = [
            "#EXTM3U", "#EXT-X-VERSION:\(version)", "#EXT-X-TARGETDURATION:\(max(1, target))",
            "#EXT-X-MEDIA-SEQUENCE:0", "#EXT-X-PLAYLIST-TYPE:VOD", "#EXT-X-I-FRAMES-ONLY", "#EXT-X-INDEPENDENT-SEGMENTS",
            "#EXT-X-MAP:URI=\(quote(v.mediaURI)),BYTERANGE=\(quote(v.initRange.hlsByteRange))",
        ]
        for (i, s) in v.segments.enumerated() {
            lines.append("#EXTINF:\(String(format: "%.5f", s.duration)),")
            lines.append(keyframeURI(mediaURI: v.mediaURI, index: i))
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
    }

    static let keyframePrefix = "/keyframe"

    /// `/keyframe/media/<id>.m4s/<n>`: the keyframe of fragment `n` of the resource at `mediaURI`.
    public static func keyframeURI(mediaURI: String, index: Int) -> String { "\(keyframePrefix)\(mediaURI)/\(index)" }

    /// Inverse of `keyframeURI`.
    static func parseKeyframeURI(_ path: String) -> (mediaURI: String, index: Int)? {
        guard path.hasPrefix(keyframePrefix + "/"), let slash = path.lastIndex(of: "/"),
              let index = Int(path[path.index(after: slash)...]) else { return nil }
        let media = String(path[path.index(path.startIndex, offsetBy: keyframePrefix.count)..<slash])
        return media.isEmpty ? nil : (media, index)
    }

    /// VOD media playlist with one EXT-X-MAP (init range) and one byte-range segment per sidx reference.
    public static func mediaPlaylist(mediaURI: String, initRange: ByteRange, segments: [HLSSegment]) -> String {
        let target = Int((segments.map(\.duration).max() ?? 1).rounded(.up))
        var lines = [
            "#EXTM3U", "#EXT-X-VERSION:\(version)", "#EXT-X-TARGETDURATION:\(max(1, target))",
            "#EXT-X-MEDIA-SEQUENCE:0", "#EXT-X-PLAYLIST-TYPE:VOD", "#EXT-X-INDEPENDENT-SEGMENTS",
            "#EXT-X-MAP:URI=\(quote(mediaURI)),BYTERANGE=\(quote(initRange.hlsByteRange))",
        ]
        for s in segments {
            lines.append("#EXTINF:\(String(format: "%.5f", s.duration)),")
            lines.append("#EXT-X-BYTERANGE:\(s.range.hlsByteRange)")
            lines.append(mediaURI)
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
    }

    public static func mediaPlaylist(_ v: HLSVideoRendition) -> String { mediaPlaylist(mediaURI: v.mediaURI, initRange: v.initRange, segments: v.segments) }
    public static func mediaPlaylist(_ a: HLSAudioRendition) -> String { mediaPlaylist(mediaURI: a.mediaURI, initRange: a.initRange, segments: a.segments) }
}
