import BiliKit
import BTRCore
import Foundation

/// Which DASH streams of a playurl response go into the HLS master playlist.
public struct StreamSelection: Sendable {
    public enum VideoCodec: String, Sendable, CaseIterable { case hevc = "HEVC", avc = "AVC", av1 = "AV1" }

    /// Requested qn (126 = Dolby Vision, 125 = HDR, 120 = 4K …). The best available ≤ this is used.
    public var quality: Int
    /// Codec order to try. AV1 is last: Apple TV 4K has no AV1 hardware decoder.
    public var codecPreference: [VideoCodec] = [.hevc, .avc, .av1]
    /// Add Dolby audio (E-AC-3 / Atmos) as a second audio group when the video has it.
    public var includeDolbyAudio = true
    /// Use Hi-Res FLAC (instead of Dolby) when the video has it.
    public var includeHiResAudio = false

    public init(quality: Int = Quality.dolbyVision.rawValue) { self.quality = quality }

    public struct Picked: Sendable {
        public var video: DashStream
        public var audio: [DashStream]
        /// Low-resolution stream for the scrubbing thumbnails (I-frame playlist), if any.
        public var thumbnails: DashStream? = nil
    }

    /// Streams above this frame rate are skipped unless nothing else exists: Apple TV 4K plays at
    /// most 60 fps, and a 4K 120 fps variant is refused outright ("Cannot Open").
    public var maxFrameRate: Double = 61

    /// Add an I-frame stream for scrubbing thumbnails.
    public var includeThumbnails = true

    public enum SelectionError: Error, CustomStringConvertible {
        case noDash, noVideo
        public var description: String {
            switch self {
            case .noDash: "playurl returned no DASH data"
            case .noVideo: "no playable video stream"
            }
        }
    }

    public func pick(from dash: DashInfo) throws -> Picked {
        let playable = dash.video.filter { ($0.frameRateValue ?? 0) <= maxFrameRate }
        let pool = playable.isEmpty ? dash.video : playable
        let available = Set(pool.map(\.id))
        guard let qn = available.filter({ $0 <= quality }).max() ?? available.min() else { throw SelectionError.noVideo }
        let candidates = pool.filter { $0.id == qn }
        let rank: (DashStream) -> Int = { s in
            codecPreference.firstIndex { $0.rawValue == s.codecName } ?? codecPreference.count
        }
        guard let video = candidates.min(by: { (rank($0), -$0.bandwidth) < (rank($1), -$1.bandwidth) }) else {
            throw SelectionError.noVideo
        }
        var audio: [DashStream] = []
        if let aac = dash.audio.max(by: { $0.bandwidth < $1.bandwidth }) { audio.append(aac) }
        // Dolby and FLAC are never offered together: with both supported, which one AVPlayer
        // picks can't be controlled. Each sits in its own group next to AAC, so a device that
        // can't play it falls back to AAC.
        if includeHiResAudio, let flac = dash.flac?.audio {
            audio.append(flac)
        } else if includeDolbyAudio, let dolby = dash.dolby?.audio.max(by: { $0.bandwidth < $1.bandwidth }) {
            audio.append(dolby)
        }
        var picked = Picked(video: video, audio: audio)
        if includeThumbnails { picked.thumbnails = Self.thumbnailStream(in: dash, playing: video) }
        return picked
    }

    /// The smallest AVC (else HEVC) stream at least 360 lines tall: its fragments are ~100–200 KB,
    /// cheap enough to fetch whole for each thumbnail. AV1 is skipped (no hardware decoder).
    static func thumbnailStream(in dash: DashInfo, playing: DashStream) -> DashStream? {
        let usable = dash.video.filter { $0.codecName != "AV1" && ($0.height ?? 0) >= 360 && $0.segmentBase != nil }
        let avc = usable.filter { $0.codecName == "AVC" }
        let pool = avc.isEmpty ? usable : avc
        guard let s = pool.min(by: { $0.bandwidth < $1.bandwidth }), s.id != playing.id || s.codecs != playing.codecs else { return nil }
        return s
    }

    /// Map BiliKit streams to BTRCore tracks. Dolby Vision profile/level are read later from the
    /// init segment by `BTRPlaybackSession` (the API only reports the base-layer codec).
    public static func tracks(_ p: Picked) -> [DashTrack] {
        var out: [DashTrack] = []
        let v = p.video
        var vt = DashTrack(id: "v\(v.id)-\(v.codecName.lowercased())", kind: .video,
                           source: MediaSource(primary: v.baseURL, backups: v.backupURLs),
                           codecs: v.codecs, bandwidth: v.bandwidth)
        vt.width = v.width ?? 0
        vt.height = v.height ?? 0
        vt.frameRate = v.frameRateValue
        vt.dynamicRange = v.id == Quality.hdr.rawValue ? .pq : .sdr
        vt.initRange = v.segmentBase.map { ByteRange(start: $0.initialization.lowerBound, end: $0.initialization.upperBound) }
        vt.indexRange = v.segmentBase.map { ByteRange(start: $0.indexRange.lowerBound, end: $0.indexRange.upperBound) }
        out.append(vt)
        for (i, a) in p.audio.enumerated() {
            var at = DashTrack(id: "a\(a.id)", kind: .audio,
                               source: MediaSource(primary: a.baseURL, backups: a.backupURLs),
                               codecs: a.codecs, bandwidth: a.bandwidth)
            let isDolby = a.codecs.hasPrefix("ec-3") || a.codecs.hasPrefix("ac-3") || a.audioQuality == .dolbyAtmos
            at.name = a.audioQuality?.label ?? (isDolby ? "Dolby" : "Stereo")
            at.channels = isDolby ? 6 : 2
            at.isAtmos = a.audioQuality == .dolbyAtmos
            at.isDefault = i == 0
            at.initRange = a.segmentBase.map { ByteRange(start: $0.initialization.lowerBound, end: $0.initialization.upperBound) }
            at.indexRange = a.segmentBase.map { ByteRange(start: $0.indexRange.lowerBound, end: $0.indexRange.upperBound) }
            out.append(at)
        }
        if let f = p.thumbnails {
            var it = DashTrack(id: "i\(f.id)-\(f.codecName.lowercased())", kind: .iframe,
                               source: MediaSource(primary: f.baseURL, backups: f.backupURLs),
                               codecs: f.codecs, bandwidth: f.bandwidth)
            it.width = f.width ?? 0
            it.height = f.height ?? 0
            it.initRange = f.segmentBase.map { ByteRange(start: $0.initialization.lowerBound, end: $0.initialization.upperBound) }
            it.indexRange = f.segmentBase.map { ByteRange(start: $0.indexRange.lowerBound, end: $0.indexRange.upperBound) }
            out.append(it)
        }
        return out
    }
}
