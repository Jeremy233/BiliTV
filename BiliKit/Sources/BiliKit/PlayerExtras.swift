import Foundation

// What the player shows around the stream: chapters, subtitles, resume point, interactive flag
// (`x/player/wbi/v2`), the 正在看 count (`x/player/online/total`) and the AI summary
// (`x/web-interface/view/conclusion/get`, login only).
//
// The old high-energy curve (`bvc.bilivideo.com/pbp/data`) answers 404 and the current web player no
// longer requests it; its 高能 markers are the type-1 view points, exposed here as `highlights`.

// MARK: - Models

public struct PlayerExtras: Sendable {
    /// 分段章节 in playback order.
    public let chapters: [VideoChapter]
    /// 高能 moments the web player marks on the progress bar.
    public let highlights: [VideoChapter]
    /// CC and AI subtitle tracks (load lines with `subtitleLines`).
    public let subtitles: [SubtitleTrack]
    /// The part has subtitles that are only listed after login.
    public let subtitlesNeedLogin: Bool
    /// Where the logged-in user stopped: the part and the position in seconds. `nil` when unknown.
    public let resumeCID: Int?
    public let resumeSeconds: Int?
    /// 互动视频: the part is the first node of a branch graph.
    public let isInteractive: Bool

    public init(chapters: [VideoChapter] = [], highlights: [VideoChapter] = [], subtitles: [SubtitleTrack] = [],
                subtitlesNeedLogin: Bool = false, resumeCID: Int? = nil, resumeSeconds: Int? = nil, isInteractive: Bool = false) {
        self.chapters = chapters; self.highlights = highlights; self.subtitles = subtitles
        self.subtitlesNeedLogin = subtitlesNeedLogin; self.resumeCID = resumeCID; self.resumeSeconds = resumeSeconds
        self.isInteractive = isInteractive
    }
}

public struct VideoChapter: Sendable, Hashable {
    public let title: String
    public let start: Int
    public let end: Int
    public let thumbnail: URL?

    public init(title: String, start: Int, end: Int, thumbnail: URL? = nil) {
        self.title = title; self.start = start; self.end = end; self.thumbnail = thumbnail
    }
}

/// AI 视频总结: a summary paragraph plus an outline with jump points.
public struct AISummary: Sendable, Hashable {
    public struct Section: Sendable, Hashable {
        public let title: String
        public let start: Int
        public let points: [Point]

        public init(title: String, start: Int, points: [Point]) { self.title = title; self.start = start; self.points = points }
    }

    public struct Point: Sendable, Hashable {
        public let text: String
        public let start: Int

        public init(text: String, start: Int) { self.text = text; self.start = start }
    }

    public let summary: String
    public let outline: [Section]

    public init(summary: String, outline: [Section]) { self.summary = summary; self.outline = outline }
}

// MARK: - Decoding

struct PlayerV2DTO: Decodable {
    struct ViewPoint: Decodable {
        let type: FlexInt?
        let from: FlexInt?
        let to: FlexInt?
        let content: String?
        let imgURL: String?

        enum CodingKeys: String, CodingKey { case type, from, to, content, imgUrl, img_url }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = try c.decodeIfPresent(FlexInt.self, forKey: .type)
            from = try c.decodeIfPresent(FlexInt.self, forKey: .from)
            to = try c.decodeIfPresent(FlexInt.self, forKey: .to)
            content = try c.decodeIfPresent(String.self, forKey: .content)
            imgURL = try c.decodeIfPresent(String.self, forKey: .imgUrl) ?? c.decodeIfPresent(String.self, forKey: .img_url)
        }
    }
    struct Subtitles: Decodable {
        struct Track: Decodable { let lan: String?; let lan_doc: String?; let subtitle_url: String?; let type: FlexInt? }
        let subtitles: LossyArray<Track>?
    }
    struct Interaction: Decodable {}

    /// Milliseconds.
    let last_play_time: FlexInt?
    let last_play_cid: FlexInt?
    let need_login_subtitle: FlexBool?
    let subtitle: Subtitles?
    let view_points: LossyArray<ViewPoint>?
    let interaction: Interaction?

    var extras: PlayerExtras {
        let points = view_points?.elements ?? []
        func chapters(ofType type: Int) -> [VideoChapter] {
            points.filter { $0.type?.value == type }.compactMap { p in
                guard let start = p.from?.value else { return nil }
                return VideoChapter(title: p.content ?? "", start: start, end: p.to?.value ?? start,
                                    thumbnail: BiliFormat.imageURL(p.imgURL))
            }.sorted { $0.start < $1.start }
        }
        let tracks: [SubtitleTrack] = (subtitle?.subtitles?.elements ?? []).compactMap { t in
            guard let url = BiliFormat.imageURL(t.subtitle_url) else { return nil }
            let lan = t.lan ?? ""
            return SubtitleTrack(lan: lan, name: t.lan_doc ?? lan, url: url, isAI: lan.hasPrefix("ai-") || t.type?.value == 1)
        }
        let ms = last_play_time?.value ?? 0
        let cid = last_play_cid?.value ?? 0
        return PlayerExtras(chapters: chapters(ofType: 2), highlights: chapters(ofType: 1), subtitles: tracks,
                            subtitlesNeedLogin: need_login_subtitle?.value ?? false,
                            resumeCID: cid > 0 ? cid : nil, resumeSeconds: ms > 0 ? ms / 1000 : nil,
                            isInteractive: interaction != nil)
    }
}

/// One `x/player/wbi/v2` answer, read once for both of its readers: the player's extras and the
/// person mask (``DanmakuMaskPlayerDTO``). A mask that does not decode is no mask.
struct PlayerV2Answer: Decodable, Sendable {
    let extras: PlayerExtras
    let mask: DanmakuMaskInfo?

    init(from decoder: Decoder) throws {
        extras = try PlayerV2DTO(from: decoder).extras
        mask = (try? DanmakuMaskPlayerDTO(from: decoder))?.info
    }
}

struct OnlineTotalDTO: Decodable {
    struct Switch: Decodable { let total: FlexBool? }
    let total: String?
    let show_switch: Switch?

    /// "6", "1000+", "10万+"; `nil` when the site hides the count.
    var text: String? {
        guard show_switch?.total?.value ?? true, let total, !total.isEmpty, total != "-" else { return nil }
        return total
    }
}

struct ConclusionDTO: Decodable {
    struct Result: Decodable {
        struct Section: Decodable {
            struct Point: Decodable { let timestamp: FlexInt?; let content: String? }
            let title: String?
            let timestamp: FlexInt?
            let part_outline: LossyArray<Point>?
        }
        let summary: String?
        let outline: LossyArray<Section>?
    }
    /// 0 has a summary, 1 none yet, -1 not supported for this video.
    let code: FlexInt?
    let model_result: Result?

    var summary: AISummary? {
        guard code?.value == 0, let r = model_result, let text = r.summary, !text.isEmpty else { return nil }
        let outline: [AISummary.Section] = (r.outline?.elements ?? []).map { s in
            AISummary.Section(title: s.title ?? "", start: s.timestamp?.value ?? 0,
                              points: (s.part_outline?.elements ?? []).compactMap { p in
                                  guard let t = p.content, !t.isEmpty else { return nil }
                                  return AISummary.Point(text: t, start: p.timestamp?.value ?? 0)
                              })
        }
        return AISummary(summary: text, outline: outline)
    }
}

// MARK: - Requests

extension BiliClient {
    /// Chapters, subtitle tracks, resume point and the interactive flag of one part. Works logged out
    /// (the resume point and AI subtitles need login).
    public func playerExtras(aid: Int, cid: Int) async throws -> PlayerExtras {
        try await playerAnswer(aid: aid, cid: cid).extras
    }

    /// The part's `x/player/wbi/v2` answer, shared with the other reader of it for a few seconds.
    func playerAnswer(aid: Int, cid: Int) async throws -> PlayerV2Answer {
        let key = "\(aid)#\(cid)#\(await accountKey())"
        return try await playerAnswers.value(for: key) { [self] in
            try await getSigned(PlayerV2Answer.self, "https://api.bilibili.com/x/player/wbi/v2",
                                query: ["aid": String(aid), "cid": String(cid)])
        }
    }

    /// People watching right now across all platforms ("6", "1000+"); `nil` when the site hides it.
    public func watchingNow(bvid: String, cid: Int) async throws -> String? {
        try await get(OnlineTotalDTO.self, "https://api.bilibili.com/x/player/online/total",
                      query: ["bvid": bvid, "cid": String(cid)]).text
    }

    /// The AI summary of a part, `nil` when the video has none. Needs login (-101 otherwise).
    public func aiSummary(bvid: String, cid: Int, uploaderMID: Int) async throws -> AISummary? {
        try await getSigned(ConclusionDTO.self, "https://api.bilibili.com/x/web-interface/view/conclusion/get",
                            query: ["bvid": bvid, "cid": String(cid), "up_mid": String(uploaderMID)]).summary
    }
}
