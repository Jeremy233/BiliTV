import Foundation

// MARK: - Constants

/// `qn` values.
public enum Quality: Int, Sendable, CaseIterable {
    case p360 = 16, p480 = 32, p720 = 64, p720_60 = 74, p1080 = 80, aiRestored = 100
    case p1080Plus = 112, p1080_60 = 116, uhd4K = 120, hdr = 125, dolbyVision = 126, uhd8K = 127, hdrVivid = 129

    public var label: String {
        switch self {
        case .p360: "360P"
        case .p480: "480P"
        case .p720: "720P"
        case .p720_60: "720P60"
        case .p1080: "1080P"
        case .aiRestored: "AI修复"
        case .p1080Plus: "1080P+"
        case .p1080_60: "1080P60"
        case .uhd4K: "4K"
        case .hdr: "HDR"
        case .dolbyVision: "Dolby Vision"
        case .uhd8K: "8K"
        case .hdrVivid: "HDR Vivid"
        }
    }
}

/// `fnval` bit flags.
public struct FnVal: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let mp4 = FnVal(rawValue: 1)
    public static let dash = FnVal(rawValue: 16)
    public static let hdr = FnVal(rawValue: 64)
    public static let fourK = FnVal(rawValue: 128)
    public static let dolbyAudio = FnVal(rawValue: 256)
    public static let dolbyVision = FnVal(rawValue: 512)
    public static let eightK = FnVal(rawValue: 1024)
    public static let av1 = FnVal(rawValue: 2048)
    /// 4048 – every DASH stream the account may see.
    public static let allDash: FnVal = [.dash, .hdr, .fourK, .dolbyAudio, .dolbyVision, .eightK, .av1]
}

/// Audio stream ids.
public enum AudioQuality: Int, Sendable {
    case k64 = 30216, k132 = 30232, k192 = 30280, dolbyAtmos = 30250, hiResFlac = 30251

    public var label: String {
        switch self {
        case .k64: "64K"
        case .k132: "132K"
        case .k192: "192K"
        case .dolbyAtmos: "Dolby Atmos"
        case .hiResFlac: "Hi-Res FLAC"
        }
    }
}

// MARK: - Models

public struct PlayURLData: Decodable, Sendable {
    public let quality: Int
    public let format: String?
    /// Milliseconds.
    public let timelength: Int?
    public let acceptQuality: [Int]
    public let acceptDescription: [String]
    public let videoCodecid: Int?
    public let dash: DashInfo?
    public let supportFormats: [SupportFormat]?
    public let lastPlayTime: Int?
    public let lastPlayCid: Int?

    enum CodingKeys: String, CodingKey {
        case quality, format, timelength, dash
        case acceptQuality = "accept_quality", acceptDescription = "accept_description"
        case videoCodecid = "video_codecid", supportFormats = "support_formats"
        case lastPlayTime = "last_play_time", lastPlayCid = "last_play_cid"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        quality = try c.decode(Int.self, forKey: .quality)
        format = try c.decodeIfPresent(String.self, forKey: .format)
        timelength = try c.decodeIfPresent(Int.self, forKey: .timelength)
        acceptQuality = try c.decodeIfPresent([Int].self, forKey: .acceptQuality) ?? []
        acceptDescription = try c.decodeIfPresent([String].self, forKey: .acceptDescription) ?? []
        videoCodecid = try c.decodeIfPresent(Int.self, forKey: .videoCodecid)
        dash = try c.decodeIfPresent(DashInfo.self, forKey: .dash)
        supportFormats = try c.decodeIfPresent([SupportFormat].self, forKey: .supportFormats)
        lastPlayTime = try c.decodeIfPresent(Int.self, forKey: .lastPlayTime)
        lastPlayCid = try c.decodeIfPresent(Int.self, forKey: .lastPlayCid)
    }
}

public struct SupportFormat: Decodable, Sendable {
    public let quality: Int
    public let format: String?
    public let newDescription: String?
    public let displayDesc: String?
    public let codecs: [String]?

    enum CodingKeys: String, CodingKey {
        case quality, format, codecs
        case newDescription = "new_description", displayDesc = "display_desc"
    }
}

public struct DashInfo: Decodable, Sendable {
    /// Seconds.
    public let duration: Int?
    public let minBufferTime: Double?
    public let video: [DashStream]
    public let audio: [DashStream]
    public let dolby: Dolby?
    public let flac: Flac?

    public struct Dolby: Decodable, Sendable {
        /// 0 none, 1 Dolby, 2 Dolby Atmos.
        public let type: Int
        public let audio: [DashStream]
        enum CodingKeys: String, CodingKey { case type, audio }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = try c.decodeIfPresent(Int.self, forKey: .type) ?? 0
            audio = try c.decodeIfPresent([DashStream].self, forKey: .audio) ?? []
        }
    }

    public struct Flac: Decodable, Sendable {
        public let display: Bool
        public let audio: DashStream?
        enum CodingKeys: String, CodingKey { case display, audio }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            display = try c.decodeIfPresent(Bool.self, forKey: .display) ?? false
            audio = try c.decodeIfPresent(DashStream.self, forKey: .audio)
        }
    }

    enum CodingKeys: String, CodingKey {
        case duration, minBufferTime, min_buffer_time, video, audio, dolby, flac
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        duration = try c.decodeIfPresent(Int.self, forKey: .duration)
        minBufferTime = try c.decodeIfPresent(Double.self, forKey: .min_buffer_time)
            ?? c.decodeIfPresent(Double.self, forKey: .minBufferTime)
        video = try c.decodeIfPresent([DashStream].self, forKey: .video) ?? []
        audio = try c.decodeIfPresent([DashStream].self, forKey: .audio) ?? []
        dolby = try c.decodeIfPresent(Dolby.self, forKey: .dolby)
        flac = try c.decodeIfPresent(Flac.self, forKey: .flac)
    }

    /// Normal + Dolby + FLAC audio, in that order.
    public var allAudio: [DashStream] {
        audio + (dolby?.audio ?? []) + (flac?.audio.map { [$0] } ?? [])
    }
}

/// One DASH representation (video or audio). Each is a single fragmented MP4 (`.m4s`) with one `sidx`.
public struct DashStream: Decodable, Sendable, Hashable {
    /// Video: qn (see ``Quality``). Audio: see ``AudioQuality``.
    public let id: Int
    public let baseURL: URL
    public let backupURLs: [URL]
    /// Bits per second (despite the docs saying bytes).
    public let bandwidth: Int
    public let mimeType: String
    public let codecs: String
    public let width: Int?
    public let height: Int?
    /// String in the API (e.g. "29.970"); parsed.
    public let frameRate: String?
    public let sar: String?
    public let startWithSap: Int?
    public let segmentBase: SegmentBase?
    /// 7 AVC, 12 HEVC, 13 AV1, 0 audio.
    public let codecid: Int?

    public struct SegmentBase: Sendable, Hashable {
        /// Inclusive byte range of ftyp+moov.
        public let initialization: ClosedRange<Int>
        /// Inclusive byte range of the sidx box.
        public let indexRange: ClosedRange<Int>

        public init(initialization: ClosedRange<Int>, indexRange: ClosedRange<Int>) {
            self.initialization = initialization; self.indexRange = indexRange
        }

        static func range(_ s: String) -> ClosedRange<Int>? {
            let parts = s.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 2, parts[0] <= parts[1] else { return nil }
            return parts[0]...parts[1]
        }
    }

    private enum K: String, CodingKey {
        case id, baseUrl, base_url, backupUrl, backup_url, bandwidth, mimeType, mime_type, codecs
        case width, height, frameRate, frame_rate, sar, startWithSap, start_with_sap
        case SegmentBase, segment_base, codecid
    }

    private enum SegK: String, CodingKey { case initialization, index_range, Initialization, indexRange }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        func str(_ a: K, _ b: K) throws -> String? {
            try c.decodeIfPresent(String.self, forKey: a) ?? c.decodeIfPresent(String.self, forKey: b)
        }
        id = try c.decode(Int.self, forKey: .id)
        guard let base = try str(.base_url, .baseUrl), let u = URL(string: base) else {
            throw DecodingError.keyNotFound(K.base_url, .init(codingPath: c.codingPath, debugDescription: "no base_url"))
        }
        baseURL = u
        let backups = try c.decodeIfPresent([String].self, forKey: .backup_url)
            ?? c.decodeIfPresent([String].self, forKey: .backupUrl) ?? []
        backupURLs = backups.compactMap(URL.init(string:))
        bandwidth = try c.decodeIfPresent(Int.self, forKey: .bandwidth) ?? 0
        mimeType = try str(.mime_type, .mimeType) ?? ""
        codecs = try c.decodeIfPresent(String.self, forKey: .codecs) ?? ""
        width = try c.decodeIfPresent(Int.self, forKey: .width)
        height = try c.decodeIfPresent(Int.self, forKey: .height)
        frameRate = try str(.frame_rate, .frameRate)
        sar = try c.decodeIfPresent(String.self, forKey: .sar)
        startWithSap = try c.decodeIfPresent(Int.self, forKey: .start_with_sap)
            ?? c.decodeIfPresent(Int.self, forKey: .startWithSap)
        codecid = try c.decodeIfPresent(Int.self, forKey: .codecid)

        var seg: SegmentBase?
        for key in [K.segment_base, K.SegmentBase] where seg == nil && c.contains(key) {
            guard try !c.decodeNil(forKey: key) else { continue }
            let s = try c.nestedContainer(keyedBy: SegK.self, forKey: key)
            let ini = try s.decodeIfPresent(String.self, forKey: .initialization)
                ?? s.decodeIfPresent(String.self, forKey: .Initialization)
            let idx = try s.decodeIfPresent(String.self, forKey: .index_range)
                ?? s.decodeIfPresent(String.self, forKey: .indexRange)
            if let ini, let idx, let i = SegmentBase.range(ini), let x = SegmentBase.range(idx) {
                seg = SegmentBase(initialization: i, indexRange: x)
            }
        }
        segmentBase = seg
    }

    /// Audio streams often carry `width: 0` / `height: 0`, so don't rely on presence of width.
    public var isVideo: Bool {
        if !mimeType.isEmpty { return mimeType.hasPrefix("video") }
        return (width ?? 0) > 0
    }
    public var quality: Quality? { Quality(rawValue: id) }
    public var audioQuality: AudioQuality? { AudioQuality(rawValue: id) }
    public var frameRateValue: Double? { frameRate.flatMap(Double.init) }
    public var allURLs: [URL] { [baseURL] + backupURLs }

    /// `deadline` query param (unix seconds) of the base URL – when the signed URL expires.
    public var deadline: Date? {
        URLComponents(url: baseURL, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == "deadline" }?.value.flatMap(TimeInterval.init)
            .map(Date.init(timeIntervalSince1970:))
    }

    public var codecName: String {
        switch codecid {
        case 7: "AVC"
        case 12: "HEVC"
        case 13: "AV1"
        default:
            if codecs.hasPrefix("avc") { "AVC" }
            else if codecs.hasPrefix("hev") || codecs.hasPrefix("hvc") { "HEVC" }
            else if codecs.hasPrefix("av01") { "AV1" }
            else if codecs.hasPrefix("dvh") { "Dolby Vision" }
            else { codecs }
        }
    }
}

// MARK: - API

extension BiliClient {
    /// `x/player/wbi/playurl` (WBI signed). Defaults request every DASH stream incl. 4K/HDR/DV/Dolby/FLAC.
    public func fetchPlayURL(bvid: String, cid: Int, qn: Int = Quality.uhd8K.rawValue,
                             fnval: FnVal = .allDash, fourk: Bool = true) async throws -> PlayURLData {
        try await getSigned(PlayURLData.self, "https://api.bilibili.com/x/player/wbi/playurl", query: [
            "bvid": bvid,
            "cid": String(cid),
            "qn": String(qn),
            "fnval": String(fnval.rawValue),
            "fnver": "0",
            "fourk": fourk ? "1" : "0",
        ])
    }

    /// Convenience: view → first page cid → playurl.
    public func fetchPlayURL(bvid: String, page: Int = 1) async throws -> (VideoView, PlayURLData) {
        let v = try await view(bvid: bvid)
        let cid = v.pages?.first { $0.page == page }?.cid ?? v.cid
        return (v, try await fetchPlayURL(bvid: bvid, cid: cid))
    }

    /// `pgc/player/web/playurl` (bangumi / film). No WBI; payload is under `result`.
    public func fetchPGCPlayURL(epID: Int, qn: Int = Quality.uhd8K.rawValue,
                                fnval: FnVal = .allDash, fourk: Bool = true) async throws -> PlayURLData {
        try await get(PlayURLData.self, "https://api.bilibili.com/pgc/player/web/playurl", query: [
            "ep_id": String(epID),
            "qn": String(qn),
            "fnval": String(fnval.rawValue),
            "fnver": "0",
            "fourk": fourk ? "1" : "0",
            "from_client": "BROWSER",
            "drm_tech_type": "2",
        ])
    }
}
