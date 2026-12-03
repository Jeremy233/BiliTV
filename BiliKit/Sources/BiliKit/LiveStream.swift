import Foundation

/// A live picture quality (`qn`), e.g. 10000 原画.
public struct LiveQuality: Sendable, Hashable, Identifiable {
    public var id: Int { qn }
    public let qn: Int
    /// 原画, 蓝光, 超清, 高清, 流畅, 4K, 杜比 … as the server names it.
    public let label: String

    public init(qn: Int, label: String) { self.qn = qn; self.label = label }

    /// Asks for the best quality; the server answers with the best one allowed.
    public static let best = 10000
}

/// One HLS rendition of the current quality, reachable on several CDN lines.
public struct LiveStreamVariant: Sendable, Hashable {
    public enum Container: String, Sendable { case fmp4, ts }
    public enum Codec: String, Sendable { case hevc, avc }

    public let container: Container
    public let codec: Codec
    /// One playlist URL per CDN line (线路), the server's preferred line first. URLs expire after about an hour.
    public let urls: [URL]

    public init(container: Container, codec: Codec, urls: [URL]) {
        self.container = container; self.codec = codec; self.urls = urls
    }
}

/// What the player needs to start a live room.
public struct LivePlayInfo: Sendable {
    public let roomID: Int
    public let status: LiveStatus
    /// Qualities this stream offers, best first. Switch by calling ``BiliClient/livePlayInfo(roomID:quality:)`` again.
    public let qualities: [LiveQuality]
    /// The quality the ``variants`` play.
    public let current: LiveQuality?
    /// Playable renditions, best first: highest quality, then fMP4 HEVC, fMP4 AVC, TS AVC.
    /// FLV and HEVC in TS are left out because AVPlayer can't play them.
    public let variants: [LiveStreamVariant]
    /// Send these with every playlist and segment request (`AVURLAssetHTTPHeaderFieldsKey`).
    public let headers: [String: String]

    public init(roomID: Int, status: LiveStatus, qualities: [LiveQuality], current: LiveQuality?,
                variants: [LiveStreamVariant], headers: [String: String]) {
        self.roomID = roomID; self.status = status; self.qualities = qualities; self.current = current
        self.variants = variants; self.headers = headers
    }
}

/// `xlive/web-room/v2/index/getRoomPlayInfo`.
struct LivePlayInfoDTO: Decodable {
    struct PlayURLInfo: Decodable {
        struct PlayURL: Decodable {
            struct QnDesc: Decodable { let qn: FlexInt?; let desc: String? }
            struct Stream: Decodable {
                struct Format: Decodable {
                    struct Codec: Decodable {
                        struct URLInfo: Decodable { let host: String?; let extra: String? }
                        let codec_name: String?
                        let current_qn: FlexInt?
                        let accept_qn: [FlexInt]?
                        let base_url: String?
                        let url_info: LiveLossyList<URLInfo>?
                    }
                    let format_name: String?
                    let codec: LiveLossyList<Codec>?
                }
                let protocol_name: String?
                let format: LiveLossyList<Format>?
            }
            let g_qn_desc: LiveLossyList<QnDesc>?
            let stream: LiveLossyList<Stream>?
        }
        let playurl: PlayURL?
    }

    let room_id: FlexInt?
    let live_status: FlexInt?
    let is_locked: Bool?
    let encrypted: Bool?
    let pwd_verified: Bool?
    let playurl_info: PlayURLInfo?

    func playInfo(headers: [String: String]) throws -> LivePlayInfo {
        let status = LiveStatus(rawValue: live_status?.value ?? 0) ?? .offline
        if is_locked == true { throw LiveError.locked }
        if encrypted == true, pwd_verified != true { throw LiveError.encrypted }
        guard status != .offline else { throw LiveError.offline }
        guard let playURL = playurl_info?.playurl else { throw LiveError.noPlayableStream }

        // The first description per qn is the SDR one ("原画"); HDR variants repeat the qn.
        var labels: [Int: String] = [:]
        for d in playURL.g_qn_desc?.elements ?? [] {
            if let qn = d.qn?.value, let desc = d.desc, labels[qn] == nil { labels[qn] = desc }
        }
        func quality(_ qn: Int) -> LiveQuality { LiveQuality(qn: qn, label: labels[qn] ?? String(qn)) }

        var variants: [(rank: Int, qn: Int, variant: LiveStreamVariant)] = []
        var offered = Set<Int>()
        for stream in playURL.stream?.elements ?? [] where stream.protocol_name == "http_hls" {
            for format in stream.format?.elements ?? [] {
                guard let container = format.format_name.flatMap(LiveStreamVariant.Container.init) else { continue }
                for c in format.codec?.elements ?? [] {
                    guard let codec = c.codec_name.flatMap(LiveStreamVariant.Codec.init), let base = c.base_url else { continue }
                    let rank: Int
                    switch (container, codec) {
                    case (.fmp4, .hevc): rank = 0
                    case (.fmp4, .avc): rank = 1
                    case (.ts, .avc): rank = 2
                    case (.ts, .hevc): continue
                    }
                    let urls = (c.url_info?.elements ?? []).compactMap { u -> URL? in
                        guard let host = u.host else { return nil }
                        return URL(string: host + base + (u.extra ?? ""))
                    }
                    guard !urls.isEmpty else { continue }
                    offered.formUnion((c.accept_qn ?? []).compactMap(\.value))
                    variants.append((rank, c.current_qn?.value ?? 0, LiveStreamVariant(container: container, codec: codec, urls: urls)))
                }
            }
        }
        // Higher picture first: HEVC is often only offered at a lower qn than AVC.
        variants.sort { ($0.qn, -$0.rank) > ($1.qn, -$1.rank) }
        guard let best = variants.first else { throw LiveError.noPlayableStream }
        return LivePlayInfo(roomID: room_id?.value ?? 0, status: status,
                            qualities: offered.sorted(by: >).map(quality), current: best.qn > 0 ? quality(best.qn) : nil,
                            variants: variants.map(\.variant), headers: headers)
    }
}

extension BiliClient {
    /// Headers the live CDN expects on playlist and segment requests.
    public static let liveMediaHeaders: [String: String] = [
        "Referer": "https://live.bilibili.com/",
        "User-Agent": userAgent,
    ]

    /// Stream URLs for `quality` (a ``LiveQuality/qn``; default the best allowed). Needs the long room id.
    public func livePlayInfo(roomID: Int, quality: Int = LiveQuality.best) async throws -> LivePlayInfo {
        try await live {
            try await getSigned(LivePlayInfoDTO.self, "https://api.live.bilibili.com/xlive/web-room/v2/index/getRoomPlayInfo", query: [
                "room_id": String(roomID), "protocol": "0,1", "format": "0,1,2", "codec": "0,1",
                "qn": String(quality), "platform": "web", "ptype": "8", "dolby": "5", "panorama": "1",
                "web_location": "444.8",
            ])
        }.playInfo(headers: Self.liveMediaHeaders)
    }
}
