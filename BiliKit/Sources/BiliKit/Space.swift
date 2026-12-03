import Foundation

// An uploader's space, built only from endpoints that answer anonymous clients:
// - profile: `x/web-interface/card?photo=true` (name, avatar, banner, signature, level, 认证, follower and
//   following counts, 获赞) plus the live room from `api.live.bilibili.com/room/v1/Room/getRoomInfoOld`;
// - videos by 最新发布 / 最多播放 / 最多收藏: `x/v2/medialist/resource/list` (type 1), the list behind
//   the site's "播放全部" page;
// - collections: `x/polymer/web-space/seasons_series_list`, then `seasons_archives_list` (合集) or
//   `x/series/archives` (系列) for their videos.
// `x/space/wbi/acc/info` and `x/space/wbi/arc/search` answer -352 (risk control) to an anonymous client
// that does not send browser fingerprints, and `x/space/upstat` (total plays) an empty object, so none
// of them is used. See docs/api/video-library.md.

// MARK: - Models

public struct UploaderProfile: Sendable, Identifiable {
    public var id: Int { mid }
    public let mid: Int
    public let name: String
    public let face: URL?
    /// The space header image.
    public let banner: URL?
    public let sign: String
    public let level: Int
    /// 认证, e.g. "2025百大UP主、知名出行UP主".
    public let verification: String?
    /// "年度大会员" and the like.
    public let vipLabel: String?
    public let followers: Int
    public let following: Int
    /// 获赞 over all videos.
    public let likes: Int
    public let videoCount: Int
    /// Whether the logged-in user follows them (always `false` anonymously).
    public let isFollowing: Bool
    /// `nil` when the uploader has no live room or the live service did not answer.
    public let liveRoom: LiveRoom?

    public init(mid: Int, name: String, face: URL?, banner: URL?, sign: String, level: Int, verification: String?,
                vipLabel: String?, followers: Int, following: Int, likes: Int, videoCount: Int, isFollowing: Bool,
                liveRoom: LiveRoom?) {
        self.mid = mid; self.name = name; self.face = face; self.banner = banner; self.sign = sign; self.level = level
        self.verification = verification; self.vipLabel = vipLabel; self.followers = followers; self.following = following
        self.likes = likes; self.videoCount = videoCount; self.isFollowing = isFollowing; self.liveRoom = liveRoom
    }
}

public struct LiveRoom: Sendable, Hashable, Identifiable {
    public var id: Int { roomID }
    public let roomID: Int
    public let isLive: Bool
    public let title: String
    public let cover: URL?

    public init(roomID: Int, isLive: Bool, title: String, cover: URL?) {
        self.roomID = roomID; self.isLive = isLive; self.title = title; self.cover = cover
    }
}

public enum SpaceVideoOrder: Sendable, Hashable, CaseIterable {
    case newest, mostPlayed, mostFavourited

    public var title: String {
        switch self {
        case .newest: "最新发布"
        case .mostPlayed: "最多播放"
        case .mostFavourited: "最多收藏"
        }
    }

    var sortField: String {
        switch self {
        case .newest: "1"
        case .mostPlayed: "2"
        case .mostFavourited: "3"
        }
    }
}

/// Where the next page of an uploader's videos starts.
public struct SpaceVideoCursor: Sendable, Hashable {
    let lastAID: Int

    public init(lastAID: Int) { self.lastAID = lastAID }
}

public struct SpaceVideoPage: Sendable {
    public let cards: [VideoCard]
    /// All videos of the uploader.
    public let total: Int
    /// `nil` at the end.
    public let next: SpaceVideoCursor?

    public init(cards: [VideoCard], total: Int, next: SpaceVideoCursor?) { self.cards = cards; self.total = total; self.next = next }
}

/// A 合集 (season) or 系列 (series) on an uploader's space.
public struct UploaderCollection: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable {
        /// 合集: ordered episodes, also shown on the video page.
        case season
        /// 系列: a looser list of videos.
        case series
    }

    public var id: String { "\(kind == .season ? "season" : "series")-\(collectionID)" }
    public let kind: Kind
    public let collectionID: Int
    public let ownerMID: Int
    public let title: String
    public let cover: URL?
    /// Number of videos.
    public let count: Int
    public let intro: String

    public init(kind: Kind, collectionID: Int, ownerMID: Int, title: String, cover: URL?, count: Int, intro: String) {
        self.kind = kind; self.collectionID = collectionID; self.ownerMID = ownerMID; self.title = title
        self.cover = cover; self.count = count; self.intro = intro
    }
}

public struct UploaderCollectionPage: Sendable {
    public let collections: [UploaderCollection]
    public let total: Int
    public let nextPage: Int?

    public init(collections: [UploaderCollection], total: Int, nextPage: Int?) {
        self.collections = collections; self.total = total; self.nextPage = nextPage
    }
}

// MARK: - Decoding

struct SpaceCardDTO: Decodable {
    struct Card: Decodable {
        struct Level: Decodable { let current_level: FlexInt? }
        struct Verify: Decodable { let title: String?; let desc: String? }
        struct Vip: Decodable { struct Label: Decodable { let text: String? }; let label: Label? }
        let mid: FlexInt?
        let name: String?
        let face: String?
        let sign: String?
        let level_info: Level?
        let official: Verify?
        let official_verify: Verify?
        let vip: Vip?
        let attention: FlexInt?
        let fans: FlexInt?

        enum CodingKeys: String, CodingKey {
            case mid, name, face, sign, level_info, official = "Official", official_verify, vip, attention, fans
        }
    }
    struct Space: Decodable { let l_img: String?; let s_img: String? }
    let card: Card?
    let space: Space?
    let following: FlexBool?
    let archive_count: FlexInt?
    let follower: FlexInt?
    let like_num: FlexInt?

    func profile(mid: Int, liveRoom: LiveRoom?) -> UploaderProfile {
        let verification = [card?.official?.title, card?.official_verify?.desc].compactMap { $0 }.first { !$0.isEmpty }
        let vipLabel = card?.vip?.label?.text.flatMap { $0.isEmpty ? nil : $0 }
        return UploaderProfile(mid: card?.mid?.value ?? mid, name: card?.name ?? "", face: BiliFormat.imageURL(card?.face),
                               banner: BiliFormat.imageURL(space?.l_img ?? space?.s_img), sign: card?.sign ?? "",
                               level: card?.level_info?.current_level?.value ?? 0, verification: verification, vipLabel: vipLabel,
                               followers: follower?.value ?? card?.fans?.value ?? 0, following: card?.attention?.value ?? 0,
                               likes: like_num?.value ?? 0, videoCount: archive_count?.value ?? 0,
                               isFollowing: following?.value ?? false, liveRoom: liveRoom)
    }
}

struct LiveRoomDTO: Decodable {
    let roomStatus: FlexInt?
    let liveStatus: FlexInt?
    let roomid: FlexInt?
    let title: String?
    let cover: String?

    var room: LiveRoom? {
        guard roomStatus?.value == 1, let id = roomid?.value, id > 0 else { return nil }
        return LiveRoom(roomID: id, isLive: liveStatus?.value == 1, title: title ?? "", cover: BiliFormat.imageURL(cover))
    }
}

struct MediaListDTO: Decodable {
    struct Media: Decodable {
        struct Upper: Decodable { let mid: FlexInt?; let name: String?; let face: String? }
        struct Count: Decodable { let play: FlexInt? }
        let id: FlexInt?
        let bv_id: String?
        let title: String?
        let cover: String?
        let duration: FlexInt?
        let pubtime: FlexInt?
        /// 2 = video.
        let type: FlexInt?
        let upper: Upper?
        let cnt_info: Count?
    }
    let media_list: LossyArray<Media>?
    let has_more: FlexBool?
    let total_count: FlexInt?

    var page: SpaceVideoPage {
        let media = media_list?.elements ?? []
        let cards = media.filter { ($0.type?.value ?? 2) == 2 }.compactMap { m in
            VideoCard.archive(bvid: m.bv_id, title: m.title, cover: m.cover, ownerName: m.upper?.name, ownerMID: m.upper?.mid?.value,
                              ownerFace: m.upper?.face, duration: m.duration?.value, views: m.cnt_info?.play?.value,
                              published: m.pubtime?.value)
        }
        let next = (has_more?.value ?? false) ? media.last?.id?.value.map(SpaceVideoCursor.init) : nil
        return SpaceVideoPage(cards: cards, total: total_count?.value ?? cards.count, next: next)
    }
}

struct SeasonsSeriesDTO: Decodable {
    struct Lists: Decodable {
        struct Page: Decodable { let page_num: FlexInt?; let page_size: FlexInt?; let total: FlexInt? }
        struct Meta: Decodable {
            let season_id: FlexInt?
            let series_id: FlexInt?
            let mid: FlexInt?
            let title: String?
            let name: String?
            let cover: String?
            let total: FlexInt?
            let description: String?
        }
        struct Item: Decodable { let meta: Meta? }
        let page: Page?
        let seasons_list: LossyArray<Item>?
        let series_list: LossyArray<Item>?
    }
    let items_lists: Lists?

    func page(requested pn: Int, mid: Int) -> UploaderCollectionPage {
        func collection(_ m: Lists.Meta?, kind: UploaderCollection.Kind) -> UploaderCollection? {
            guard let m, let id = (kind == .season ? m.season_id : m.series_id)?.value else { return nil }
            return UploaderCollection(kind: kind, collectionID: id, ownerMID: m.mid?.value ?? mid,
                                      title: m.title ?? m.name ?? "", cover: BiliFormat.imageURL(m.cover),
                                      count: m.total?.value ?? 0, intro: m.description ?? "")
        }
        let lists = items_lists
        let all = (lists?.seasons_list?.elements ?? []).compactMap { collection($0.meta, kind: .season) }
            + (lists?.series_list?.elements ?? []).compactMap { collection($0.meta, kind: .series) }
        let total = lists?.page?.total?.value ?? all.count
        let size = lists?.page?.page_size?.value ?? 20
        return UploaderCollectionPage(collections: all, total: total, nextPage: !all.isEmpty && pn * size < total ? pn + 1 : nil)
    }
}

/// `seasons_archives_list` (page_num/page_size) and `series/archives` (num/size) share the item shape.
struct CollectionArchivesDTO: Decodable {
    struct Page: Decodable {
        let page_num: FlexInt?, page_size: FlexInt?, num: FlexInt?, size: FlexInt?, total: FlexInt?
    }
    struct Archive: Decodable {
        struct Stat: Decodable { let view: FlexInt? }
        let bvid: String?
        let title: String?
        let pic: String?
        let duration: FlexInt?
        let pubdate: FlexInt?
        let stat: Stat?
    }
    let archives: LossyArray<Archive>?
    let page: Page?

    func spacePage(requested pn: Int) -> SpacePage {
        let cards = (archives?.elements ?? []).compactMap { a in
            VideoCard.archive(bvid: a.bvid, title: a.title, cover: a.pic, ownerName: nil, ownerMID: nil,
                              duration: a.duration?.value, views: a.stat?.view?.value, published: a.pubdate?.value)
        }
        let size = page?.page_size?.value ?? page?.size?.value ?? 30
        let total = page?.total?.value ?? 0
        return SpacePage(cards: cards, nextPage: !cards.isEmpty && pn * size < total ? pn + 1 : nil)
    }
}

// MARK: - Requests

extension BiliClient {
    /// The space header: profile, counts, banner and live room. Works logged out.
    public func uploaderProfile(mid: Int) async throws -> UploaderProfile {
        try await ensureBuvid()
        async let room = try? liveRoom(mid: mid)
        let card = try await get(SpaceCardDTO.self, "https://api.bilibili.com/x/web-interface/card",
                                 query: ["mid": String(mid), "photo": "true"])
        return card.profile(mid: mid, liveRoom: await room)
    }

    func liveRoom(mid: Int) async throws -> LiveRoom? {
        try await get(LiveRoomDTO.self, "https://api.live.bilibili.com/room/v1/Room/getRoomInfoOld", query: ["mid": String(mid)]).room
    }

    /// An uploader's videos in the given order. Pass the previous page's `next` to continue.
    public func spaceVideos(mid: Int, order: SpaceVideoOrder = .newest, after cursor: SpaceVideoCursor? = nil,
                            pageSize: Int = 20) async throws -> SpaceVideoPage {
        try await ensureBuvid()
        var q = ["mobi_app": "web", "type": "1", "biz_id": String(mid), "ps": String(pageSize), "desc": "true",
                 "sort_field": order.sortField, "tid": "0", "otype": "2", "with_current": "false", "direction": "false"]
        if let cursor { q["oid"] = String(cursor.lastAID) }
        return try await get(MediaListDTO.self, "https://api.bilibili.com/x/v2/medialist/resource/list", query: q).page
    }

    /// 合集 first, then 系列, paged together.
    public func uploaderCollections(mid: Int, page: Int = 1, pageSize: Int = 20) async throws -> UploaderCollectionPage {
        try await ensureBuvid()
        return try await get(SeasonsSeriesDTO.self, "https://api.bilibili.com/x/polymer/web-space/seasons_series_list", query: [
            "mid": String(mid), "page_num": String(page), "page_size": String(pageSize),
        ]).page(requested: page, mid: mid)
    }

    /// The videos of a 合集 in episode order, or of a 系列 newest first (the site's default order).
    public func collectionVideos(_ collection: UploaderCollection, page: Int = 1, pageSize: Int = 30) async throws -> SpacePage {
        try await ensureBuvid()
        let r: CollectionArchivesDTO = switch collection.kind {
        case .season:
            try await get(CollectionArchivesDTO.self, "https://api.bilibili.com/x/polymer/web-space/seasons_archives_list", query: [
                "mid": String(collection.ownerMID), "season_id": String(collection.collectionID), "sort_reverse": "false",
                "page_num": String(page), "page_size": String(pageSize),
            ])
        case .series:
            try await get(CollectionArchivesDTO.self, "https://api.bilibili.com/x/series/archives", query: [
                "mid": String(collection.ownerMID), "series_id": String(collection.collectionID), "only_normal": "true",
                "sort": "desc", "pn": String(page), "ps": String(pageSize),
            ])
        }
        return r.spacePage(requested: page)
    }
}
