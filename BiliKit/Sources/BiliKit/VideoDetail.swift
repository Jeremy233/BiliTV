import Foundation

// The video detail page from one `x/web-interface/wbi/view/detail` request: the `view` data plus
// the uploader card, tags and related videos. Verified anonymously on 2026-12-03.

// MARK: - Models

public struct VideoDetail: Sendable, Identifiable {
    public var id: String { bvid }
    public let bvid: String
    public let aid: Int
    /// cid of the first part.
    public let cid: Int
    public let title: String
    public let cover: URL?
    public let description: String
    public let published: Date?
    /// Total seconds over all parts.
    public let durationSeconds: Int
    public let stats: VideoStats
    public let owner: VideoOwner
    /// Co-creators of a 联合投稿, owner first; empty for a single uploader.
    public let staff: [VideoStaffMember]
    public let parts: [VideoPart]
    public let tags: [VideoTag]
    /// The 合集 the video belongs to, with every episode.
    public let collection: VideoCollection?
    /// e.g. "全站排行榜最高第31名", "热门收录".
    public let honours: [VideoHonour]
    /// `true` for 转载 (reposted), `false` for 自制.
    public let isRepost: Bool
    /// "未经作者授权，禁止转载" when the uploader forbids reposting.
    public let copyrightNote: String?
    /// 互动视频: the story is a branch graph, a plain player only shows the first node.
    public let isInteractive: Bool
    /// The warning the site shows under the title (争议/风险提示), if any.
    public let notice: String?
    public let related: [VideoCard]

    public init(bvid: String, aid: Int, cid: Int, title: String, cover: URL?, description: String, published: Date?,
                durationSeconds: Int, stats: VideoStats, owner: VideoOwner, staff: [VideoStaffMember] = [], parts: [VideoPart],
                tags: [VideoTag] = [], collection: VideoCollection? = nil, honours: [VideoHonour] = [], isRepost: Bool = false,
                copyrightNote: String? = nil, isInteractive: Bool = false, notice: String? = nil, related: [VideoCard] = []) {
        self.bvid = bvid; self.aid = aid; self.cid = cid; self.title = title; self.cover = cover; self.description = description
        self.published = published; self.durationSeconds = durationSeconds; self.stats = stats; self.owner = owner
        self.staff = staff; self.parts = parts; self.tags = tags; self.collection = collection; self.honours = honours
        self.isRepost = isRepost; self.copyrightNote = copyrightNote; self.isInteractive = isInteractive
        self.notice = notice; self.related = related
    }

    /// "12:34" / "1:02:03".
    public var durationText: String { BiliFormat.duration(durationSeconds) }
}

public struct VideoStats: Sendable, Hashable {
    public let views: Int
    public let danmaku: Int
    public let replies: Int
    public let favourites: Int
    public let coins: Int
    public let shares: Int
    public let likes: Int

    public init(views: Int, danmaku: Int, replies: Int, favourites: Int, coins: Int, shares: Int, likes: Int) {
        self.views = views; self.danmaku = danmaku; self.replies = replies; self.favourites = favourites
        self.coins = coins; self.shares = shares; self.likes = likes
    }
}

public struct VideoOwner: Sendable, Hashable, Identifiable {
    public var id: Int { mid }
    public let mid: Int
    public let name: String
    public let face: URL?
    public let followers: Int
    /// Whether the logged-in user follows the uploader (always `false` anonymously).
    public let isFollowing: Bool

    public init(mid: Int, name: String, face: URL?, followers: Int, isFollowing: Bool) {
        self.mid = mid; self.name = name; self.face = face; self.followers = followers; self.isFollowing = isFollowing
    }
}

public struct VideoStaffMember: Sendable, Hashable, Identifiable {
    public var id: Int { mid }
    public let mid: Int
    public let name: String
    public let face: URL?
    /// "UP主", "剪辑", "赞助商" …
    public let role: String
    public let followers: Int

    public init(mid: Int, name: String, face: URL?, role: String, followers: Int) {
        self.mid = mid; self.name = name; self.face = face; self.role = role; self.followers = followers
    }
}

public struct VideoPart: Sendable, Hashable, Identifiable {
    public var id: Int { cid }
    public let cid: Int
    /// 1-based.
    public let page: Int
    public let title: String
    public let durationSeconds: Int
    public let width: Int?
    public let height: Int?

    public init(cid: Int, page: Int, title: String, durationSeconds: Int, width: Int? = nil, height: Int? = nil) {
        self.cid = cid; self.page = page; self.title = title; self.durationSeconds = durationSeconds
        self.width = width; self.height = height
    }

    public var durationText: String { BiliFormat.duration(durationSeconds) }
}

public struct VideoTag: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable {
        case tag
        /// 话题: `jumpURL` opens the topic page.
        case topic
        /// The background music (发现《…》).
        case music
    }

    public let id: Int
    public let name: String
    public let kind: Kind
    public let jumpURL: URL?

    public init(id: Int, name: String, kind: Kind, jumpURL: URL? = nil) {
        self.id = id; self.name = name; self.kind = kind; self.jumpURL = jumpURL
    }
}

public struct VideoHonour: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        /// 入站必刷
        case mustWatch
        /// 每周必看
        case weekly
        /// 全站排行榜
        case ranking
        case other
    }

    public let kind: Kind
    public let text: String

    public init(kind: Kind, text: String) { self.kind = kind; self.text = text }
}

/// A 合集 (`ugc_season`) as listed on the detail page.
public struct VideoCollection: Sendable, Hashable, Identifiable {
    public struct Section: Sendable, Hashable, Identifiable {
        public let id: Int
        public let title: String
        public let episodes: [Episode]

        public init(id: Int, title: String, episodes: [Episode]) { self.id = id; self.title = title; self.episodes = episodes }
    }

    public struct Episode: Sendable, Hashable, Identifiable {
        public let id: Int
        public let aid: Int
        public let bvid: String
        public let cid: Int
        public let title: String
        public let cover: URL?
        public let durationSeconds: Int
        public let views: Int?
        public let published: Date?

        public init(id: Int, aid: Int, bvid: String, cid: Int, title: String, cover: URL?, durationSeconds: Int,
                    views: Int? = nil, published: Date? = nil) {
            self.id = id; self.aid = aid; self.bvid = bvid; self.cid = cid; self.title = title; self.cover = cover
            self.durationSeconds = durationSeconds; self.views = views; self.published = published
        }

        public var durationText: String { BiliFormat.duration(durationSeconds) }
    }

    /// season id.
    public let id: Int
    public let ownerMID: Int
    public let title: String
    public let cover: URL?
    public let intro: String
    public let episodeCount: Int
    public let sections: [Section]

    public init(id: Int, ownerMID: Int, title: String, cover: URL?, intro: String, episodeCount: Int, sections: [Section]) {
        self.id = id; self.ownerMID = ownerMID; self.title = title; self.cover = cover; self.intro = intro
        self.episodeCount = episodeCount; self.sections = sections
    }

    /// Every episode in order, across sections.
    public var episodes: [Episode] { sections.flatMap(\.episodes) }

    /// The same collection as listed on the uploader's space, for paging with `collectionVideos`.
    public var spaceCollection: UploaderCollection {
        UploaderCollection(kind: .season, collectionID: id, ownerMID: ownerMID, title: title, cover: cover,
                           count: episodeCount, intro: intro)
    }
}

// MARK: - Decoding

struct ViewDetailResponse: Decodable {
    let view: ViewDTO?
    let card: CardDTO?
    let tags: LossyArray<TagDTO>?
    let related: LossyArray<RelatedDTO>?

    enum CodingKeys: String, CodingKey { case view = "View", card = "Card", tags = "Tags", related = "Related" }

    struct CardDTO: Decodable {
        let following: FlexBool?
        let follower: FlexInt?
    }

    struct TagDTO: Decodable {
        let tag_id: FlexInt?
        let tag_name: String?
        let tag_type: String?
        let jump_url: String?
    }

    struct RelatedDTO: Decodable {
        struct Owner: Decodable { let mid: FlexInt?; let name: String?; let face: String? }
        struct Stat: Decodable { let view: FlexInt? }
        let bvid: String?
        let title: String?
        let pic: String?
        let duration: FlexInt?
        let pubdate: FlexInt?
        let owner: Owner?
        let stat: Stat?
        let is_ogv: FlexBool?
    }

    struct ViewDTO: Decodable {
        struct Owner: Decodable { let mid: FlexInt?; let name: String?; let face: String? }
        struct Stat: Decodable {
            let view, danmaku, reply, favorite, coin, share, like: FlexInt?
        }
        struct Page: Decodable {
            struct Dimension: Decodable { let width: FlexInt?; let height: FlexInt?; let rotate: FlexInt? }
            let cid: FlexInt?
            let page: FlexInt?
            let part: String?
            let duration: FlexInt?
            let dimension: Dimension?
        }
        struct Staff: Decodable { let mid: FlexInt?; let title: String?; let name: String?; let face: String?; let follower: FlexInt? }
        struct Rights: Decodable { let no_reprint: FlexBool?; let is_stein_gate: FlexBool? }
        struct Honours: Decodable {
            struct Honour: Decodable { let type: FlexInt?; let desc: String? }
            let honor: LossyArray<Honour>?
        }
        struct Argue: Decodable { let argue_msg: String? }

        let bvid: String?
        let aid: FlexInt?
        let cid: FlexInt?
        let title: String?
        let pic: String?
        let desc: String?
        let pubdate: FlexInt?
        let duration: FlexInt?
        let copyright: FlexInt?
        let owner: Owner?
        let stat: Stat?
        let pages: LossyArray<Page>?
        let staff: LossyArray<Staff>?
        let rights: Rights?
        let honor_reply: Honours?
        let argue_info: Argue?
        let ugc_season: SeasonDTO?
    }

    struct SeasonDTO: Decodable {
        struct Section: Decodable {
            struct Episode: Decodable {
                struct Arc: Decodable {
                    struct Stat: Decodable { let view: FlexInt? }
                    let pic: String?
                    let duration: FlexInt?
                    let pubdate: FlexInt?
                    let stat: Stat?
                }
                let id: FlexInt?
                let aid: FlexInt?
                let cid: FlexInt?
                let bvid: String?
                let title: String?
                let arc: Arc?
            }
            let id: FlexInt?
            let title: String?
            let episodes: LossyArray<Episode>?
        }
        let id: FlexInt?
        let mid: FlexInt?
        let title: String?
        let cover: String?
        let intro: String?
        let ep_count: FlexInt?
        let sections: LossyArray<Section>?

        var collection: VideoCollection? {
            guard let id = id?.value, let title else { return nil }
            let sections: [VideoCollection.Section] = (sections?.elements ?? []).map { s in
                let episodes: [VideoCollection.Episode] = (s.episodes?.elements ?? []).compactMap { e in
                    guard let bvid = e.bvid, !bvid.isEmpty, let aid = e.aid?.value, let cid = e.cid?.value else { return nil }
                    return VideoCollection.Episode(id: e.id?.value ?? aid, aid: aid, bvid: bvid, cid: cid, title: e.title ?? "",
                                                   cover: BiliFormat.imageURL(e.arc?.pic),
                                                   durationSeconds: e.arc?.duration?.value ?? 0,
                                                   views: e.arc?.stat?.view?.value,
                                                   published: e.arc?.pubdate?.value.map { Date(timeIntervalSince1970: TimeInterval($0)) })
                }
                return VideoCollection.Section(id: s.id?.value ?? 0, title: s.title ?? "", episodes: episodes)
            }
            return VideoCollection(id: id, ownerMID: mid?.value ?? 0, title: title, cover: BiliFormat.imageURL(cover),
                                   intro: intro ?? "", episodeCount: ep_count?.value ?? sections.reduce(0) { $0 + $1.episodes.count },
                                   sections: sections)
        }
    }

    var detail: VideoDetail? {
        guard let v = view, let bvid = v.bvid, !bvid.isEmpty, let aid = v.aid?.value, let title = v.title else { return nil }
        let parts: [VideoPart] = (v.pages?.elements ?? []).compactMap { p in
            guard let cid = p.cid?.value else { return nil }
            // A rotated video reports its stored size; swap so width/height match what is shown.
            let rotated = (p.dimension?.rotate?.value ?? 0) != 0
            let w = p.dimension?.width?.value, h = p.dimension?.height?.value
            return VideoPart(cid: cid, page: p.page?.value ?? 1, title: p.part ?? "", durationSeconds: p.duration?.value ?? 0,
                             width: rotated ? h : w, height: rotated ? w : h)
        }
        guard let cid = v.cid?.value ?? parts.first?.cid else { return nil }
        let s = v.stat
        let stats = VideoStats(views: s?.view?.value ?? 0, danmaku: s?.danmaku?.value ?? 0, replies: s?.reply?.value ?? 0,
                               favourites: s?.favorite?.value ?? 0, coins: s?.coin?.value ?? 0, shares: s?.share?.value ?? 0,
                               likes: s?.like?.value ?? 0)
        let owner = VideoOwner(mid: v.owner?.mid?.value ?? 0, name: v.owner?.name ?? "", face: BiliFormat.imageURL(v.owner?.face),
                               followers: card?.follower?.value ?? 0, isFollowing: card?.following?.value ?? false)
        let staff: [VideoStaffMember] = (v.staff?.elements ?? []).compactMap { m in
            guard let mid = m.mid?.value else { return nil }
            return VideoStaffMember(mid: mid, name: m.name ?? "", face: BiliFormat.imageURL(m.face), role: m.title ?? "",
                                    followers: m.follower?.value ?? 0)
        }
        let tags: [VideoTag] = (tags?.elements ?? []).compactMap { t in
            guard let name = t.tag_name, !name.isEmpty else { return nil }
            let kind: VideoTag.Kind = switch t.tag_type {
            case "bgm": .music
            case "topic": .topic
            default: .tag
            }
            return VideoTag(id: t.tag_id?.value ?? 0, name: name, kind: kind, jumpURL: BiliFormat.imageURL(t.jump_url))
        }
        let honours: [VideoHonour] = (v.honor_reply?.honor?.elements ?? []).compactMap { h in
            guard let text = h.desc, !text.isEmpty else { return nil }
            let kind: VideoHonour.Kind = switch h.type?.value {
            case 1: .mustWatch
            case 2: .weekly
            case 3: .ranking
            default: .other
            }
            return VideoHonour(kind: kind, text: text)
        }
        let related: [VideoCard] = (related?.elements ?? []).compactMap { r in
            guard r.is_ogv?.value != true else { return nil }
            return VideoCard.archive(bvid: r.bvid, title: r.title, cover: r.pic, ownerName: r.owner?.name,
                                     ownerMID: r.owner?.mid?.value, ownerFace: r.owner?.face, duration: r.duration?.value,
                                     views: r.stat?.view?.value, published: r.pubdate?.value)
        }
        let notice = v.argue_info?.argue_msg.flatMap { $0.isEmpty ? nil : $0 }
        return VideoDetail(bvid: bvid, aid: aid, cid: cid, title: title, cover: BiliFormat.imageURL(v.pic),
                           description: v.desc ?? "", published: v.pubdate?.value.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                           durationSeconds: v.duration?.value ?? parts.reduce(0) { $0 + $1.durationSeconds },
                           stats: stats, owner: owner, staff: staff, parts: parts, tags: tags, collection: v.ugc_season?.collection,
                           honours: honours, isRepost: v.copyright?.value == 2,
                           copyrightNote: v.rights?.no_reprint?.value == true ? "未经作者授权，禁止转载" : nil,
                           isInteractive: v.rights?.is_stein_gate?.value ?? false, notice: notice, related: related)
    }
}

// MARK: - Request

extension BiliClient {
    /// Everything the detail page shows, in one WBI-signed request. Works logged out.
    public func videoDetail(bvid: String) async throws -> VideoDetail {
        let r = try await getSigned(ViewDetailResponse.self, "https://api.bilibili.com/x/web-interface/wbi/view/detail",
                                    query: ["bvid": bvid, "platform": "web", "need_view": "1"])
        guard let detail = r.detail else { throw BiliError.emptyPayload }
        return detail
    }
}

// MARK: - Lenient decoding helpers (shared by the files of this feature set)

/// Lenient Bool: the same flag arrives as `true`, `1` or `"1"` depending on the endpoint.
struct FlexBool: Decodable, Sendable {
    let value: Bool
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { value = b }
        else if let i = try? c.decode(Int.self) { value = i != 0 }
        else if let s = try? c.decode(String.self) { value = s == "1" || s.lowercased() == "true" }
        else { value = false }
    }
}

/// An array that drops elements it cannot decode, so one odd item never fails a whole page.
struct LossyArray<Element: Decodable>: Decodable {
    let elements: [Element]
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var out: [Element] = []
        while !c.isAtEnd {
            if try c.decodeNil() { continue }
            if let e = try? c.decode(Element.self) { out.append(e) } else { _ = try c.decode(IgnoredPayload.self) }
        }
        elements = out
    }
}

extension VideoCard {
    /// A card for a plain archive entry; `nil` without a bvid or title.
    static func archive(bvid: String?, title: String?, cover: String?, ownerName: String?, ownerMID: Int?,
                        ownerFace: String? = nil, duration: Int?, views: Int?, published: Int?) -> VideoCard? {
        guard let bvid, !bvid.isEmpty, let title, !title.isEmpty else { return nil }
        return VideoCard(bvid: bvid, title: title, cover: BiliFormat.imageURL(cover), ownerName: ownerName ?? "",
                         ownerMID: ownerMID ?? 0, ownerFace: BiliFormat.imageURL(ownerFace),
                         durationText: duration.map(BiliFormat.duration), durationSeconds: duration,
                         viewsText: views.map(BiliFormat.count),
                         published: published.map { Date(timeIntervalSince1970: TimeInterval($0)) })
    }
}
