import Foundation

// Write actions (like / coin / favourite / follow / watch later / progress) and the read
// endpoints that go with them (relation state, comments, uploader space, favourite folders).
// All writes are POST forms with `csrf` = the `bili_jct` cookie.

// MARK: - Relation state for one video

/// `x/web-interface/archive/relation`: what the logged-in user has done to a video.
public struct VideoRelation: Decodable, Sendable, Equatable {
    public var attention: Bool
    public var favorite: Bool
    public var like: Bool
    public var coin: Int

    public init(attention: Bool = false, favorite: Bool = false, like: Bool = false, coin: Int = 0) {
        self.attention = attention; self.favorite = favorite; self.like = like; self.coin = coin
    }

    enum CodingKeys: String, CodingKey { case attention, favorite, like, coin }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        attention = (try? c.decode(Bool.self, forKey: .attention)) ?? false
        favorite = (try? c.decode(Bool.self, forKey: .favorite)) ?? false
        like = (try? c.decode(Bool.self, forKey: .like)) ?? false
        coin = (try? c.decode(Int.self, forKey: .coin)) ?? 0
    }
}

/// A favourite folder (收藏夹).
public struct FavFolder: Decodable, Sendable, Hashable, Identifiable {
    public let id: Int
    public let title: String
    public let mediaCount: Int
    /// Only when listed for a specific video: 1 = that video is in this folder.
    public let favState: Int?

    enum CodingKeys: String, CodingKey { case id, title, mediaCount = "media_count", favState = "fav_state" }
    public init(id: Int, title: String, mediaCount: Int, favState: Int? = nil) {
        self.id = id; self.title = title; self.mediaCount = mediaCount; self.favState = favState
    }
}

// MARK: - Comments

public struct Comment: Sendable, Identifiable, Hashable {
    public let id: Int
    public let userName: String
    public let avatar: URL?
    public let message: String
    public let likes: Int
    public let time: Date
    /// Total replies under this comment.
    public let replyCount: Int
    /// The few replies the list endpoint includes.
    public let replies: [Comment]

    public init(id: Int, userName: String, avatar: URL?, message: String, likes: Int, time: Date, replyCount: Int, replies: [Comment]) {
        self.id = id; self.userName = userName; self.avatar = avatar; self.message = message
        self.likes = likes; self.time = time; self.replyCount = replyCount; self.replies = replies
    }
}

public struct CommentPage: Sendable {
    public let comments: [Comment]
    public let total: Int
    /// Next page number, or nil at the end.
    public let nextPage: Int?
    public init(comments: [Comment], total: Int, nextPage: Int?) { self.comments = comments; self.total = total; self.nextPage = nextPage }
}

struct ReplyList: Decodable {
    struct Reply: Decodable {
        struct Member: Decodable { let uname: String?; let avatar: String? }
        struct Content: Decodable { let message: String? }
        let rpid: Int
        let ctime: Int?
        let like: Int?
        let rcount: Int?
        let member: Member?
        let content: Content?
        let replies: [Reply]?

        var comment: Comment {
            Comment(id: rpid, userName: member?.uname ?? "", avatar: BiliFormat.imageURL(member?.avatar),
                    message: content?.message ?? "", likes: like ?? 0,
                    time: Date(timeIntervalSince1970: TimeInterval(ctime ?? 0)), replyCount: rcount ?? 0,
                    replies: (replies ?? []).map(\.comment))
        }
    }
    struct Page: Decodable { let num: Int?; let size: Int?; let count: Int? }
    let page: Page?
    let replies: [Reply]?

    func commentPage(requested pn: Int) -> CommentPage {
        let list = (replies ?? []).map(\.comment)
        let total = page?.count ?? list.count
        let size = page?.size ?? 20
        let more = !list.isEmpty && pn * size < total
        return CommentPage(comments: list, total: total, nextPage: more ? pn + 1 : nil)
    }
}

// MARK: - Uploader

/// `x/web-interface/card`: name, avatar, signature, follower count, and whether we follow.
public struct UploaderCard: Sendable {
    public let mid: Int
    public let name: String
    public let face: URL?
    public let sign: String
    public let fans: Int
    public let archiveCount: Int?
    public let following: Bool

    public init(mid: Int, name: String, face: URL?, sign: String, fans: Int, archiveCount: Int?, following: Bool) {
        self.mid = mid; self.name = name; self.face = face; self.sign = sign; self.fans = fans
        self.archiveCount = archiveCount; self.following = following
    }
}

struct CardResponse: Decodable {
    struct Card: Decodable {
        let mid: FlexInt?
        let name: String?
        let face: String?
        let sign: String?
        let fans: Int?
    }
    let card: Card
    let following: Bool?
    let archive_count: Int?
    let follower: Int?
}

/// One page of an uploader's videos.
public struct SpacePage: Sendable {
    public let cards: [VideoCard]
    public let nextPage: Int?
    public init(cards: [VideoCard], nextPage: Int?) { self.cards = cards; self.nextPage = nextPage }
}

struct SpaceArcSearch: Decodable {
    struct List: Decodable {
        struct V: Decodable {
            let bvid: String?
            let title: String?
            let pic: String?
            let length: String?
            let play: FlexInt?
            let created: Int?
            let author: String?
            let mid: Int?
        }
        let vlist: [V]?
    }
    struct Page: Decodable { let pn: Int?; let ps: Int?; let count: Int? }
    let list: List?
    let page: Page?

    func spacePage(requested pn: Int) -> SpacePage {
        let cards: [VideoCard] = (list?.vlist ?? []).compactMap { v in
            guard let bv = v.bvid, let t = v.title else { return nil }
            return VideoCard(bvid: bv, title: t, cover: BiliFormat.imageURL(v.pic), ownerName: v.author ?? "",
                             ownerMID: v.mid ?? 0, durationText: v.length.map(SearchResult.normaliseDuration),
                             viewsText: v.play?.value.map(BiliFormat.count),
                             published: v.created.map { Date(timeIntervalSince1970: TimeInterval($0)) })
        }
        let more = !cards.isEmpty && pn * (page?.ps ?? 30) < (page?.count ?? 0)
        return SpacePage(cards: cards, nextPage: more ? pn + 1 : nil)
    }
}

// MARK: - Favourites / watch later lists

struct FavResourceList: Decodable {
    struct Media: Decodable {
        struct Upper: Decodable { let mid: Int?; let name: String?; let face: String? }
        struct Cnt: Decodable { let play: Int? }
        let bvid: String?
        let type: Int?
        let title: String?
        let cover: String?
        let duration: Int?
        let upper: Upper?
        let cnt_info: Cnt?
        let pubtime: Int?
    }
    let medias: [Media]?
    let has_more: Bool?

    func page(requested pn: Int) -> SpacePage {
        let cards: [VideoCard] = (medias ?? []).compactMap { m in
            // type 2 = video; 12 = audio, 21 = collection.
            guard m.type == nil || m.type == 2, let bv = m.bvid, !bv.isEmpty, let t = m.title else { return nil }
            return VideoCard(bvid: bv, title: t, cover: BiliFormat.imageURL(m.cover), ownerName: m.upper?.name ?? "",
                             ownerMID: m.upper?.mid ?? 0, ownerFace: BiliFormat.imageURL(m.upper?.face),
                             durationText: m.duration.map(BiliFormat.duration), durationSeconds: m.duration,
                             viewsText: m.cnt_info?.play.map(BiliFormat.count),
                             published: m.pubtime.map { Date(timeIntervalSince1970: TimeInterval($0)) })
        }
        return SpacePage(cards: cards, nextPage: (has_more ?? false) ? pn + 1 : nil)
    }
}

struct ToViewList: Decodable {
    struct Item: Decodable {
        struct Owner: Decodable { let mid: Int?; let name: String?; let face: String? }
        struct Stat: Decodable { let view: Int? }
        let bvid: String?
        let title: String?
        let pic: String?
        let duration: Int?
        let owner: Owner?
        let stat: Stat?
        let progress: Int?
        let pubdate: Int?
    }
    let list: [Item]?

    var cards: [VideoCard] {
        (list ?? []).compactMap { i in
            guard let bv = i.bvid, let t = i.title else { return nil }
            return VideoCard(bvid: bv, title: t, cover: BiliFormat.imageURL(i.pic), ownerName: i.owner?.name ?? "",
                             ownerMID: i.owner?.mid ?? 0, ownerFace: BiliFormat.imageURL(i.owner?.face),
                             durationText: i.duration.map(BiliFormat.duration), durationSeconds: i.duration,
                             viewsText: i.stat?.view.map(BiliFormat.count),
                             published: i.pubdate.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                             progress: (i.progress ?? 0) != 0 ? i.progress : nil)
        }
    }
}

// MARK: - Requests

extension BiliClient {
    // Video relation + actions

    public func relation(bvid: String) async throws -> VideoRelation {
        try await get(VideoRelation.self, "https://api.bilibili.com/x/web-interface/archive/relation", query: ["bvid": bvid])
    }

    public func setLike(bvid: String, _ on: Bool) async throws {
        try await postAction("https://api.bilibili.com/x/web-interface/archive/like", form: ["bvid": bvid, "like": on ? "1" : "2"])
    }

    /// `count` is 1 or 2; `alsoLike` likes the video at the same time. Sent like the web player
    /// does (aid, extra flags, the video page as Referer): with only bvid it answered -401 非法访问.
    public func addCoins(aid: Int, bvid: String, count: Int, alsoLike: Bool) async throws {
        try await ensureBuvid()
        try await postAction("https://api.bilibili.com/x/web-interface/coin/add", form: [
            "aid": String(aid), "multiply": String(min(max(count, 1), 2)), "select_like": alsoLike ? "1" : "0",
            "cross_domain": "true", "eab_x": "2", "ramval": "0", "source": "web_normal", "ga": "1",
        ], referer: "https://www.bilibili.com/video/\(bvid)/")
    }

    /// 一键三连: like + 1–2 coins + favourite (default folder).
    public func triple(bvid: String) async throws {
        try await postAction("https://api.bilibili.com/x/web-interface/archive/like/triple", form: ["bvid": bvid])
    }

    /// The user's folders; with `aid`, `favState` tells whether that video is in each.
    public func favFolders(mid: Int, aid: Int? = nil) async throws -> [FavFolder] {
        struct R: Decodable { let list: [FavFolder]? }
        var q = ["up_mid": String(mid), "type": "2"]
        if let aid { q["rid"] = String(aid) }
        return try await get(R.self, "https://api.bilibili.com/x/v3/fav/folder/created/list-all", query: q).list ?? []
    }

    public func setFavourite(aid: Int, add: [Int], remove: [Int]) async throws {
        try await postAction("https://api.bilibili.com/x/v3/fav/resource/deal", form: [
            "rid": String(aid), "type": "2",
            "add_media_ids": add.map(String.init).joined(separator: ","),
            "del_media_ids": remove.map(String.init).joined(separator: ","),
        ])
    }

    public func setFollow(mid: Int, _ on: Bool) async throws {
        try await postAction("https://api.bilibili.com/x/relation/modify",
                             form: ["fid": String(mid), "act": on ? "1" : "2", "re_src": "11"])
    }

    // Watch later

    public func watchLater() async throws -> [VideoCard] {
        try await get(ToViewList.self, "https://api.bilibili.com/x/v2/history/toview").cards
    }

    public func addToWatchLater(bvid: String) async throws {
        try await postAction("https://api.bilibili.com/x/v2/history/toview/add", form: ["bvid": bvid])
    }

    // Progress

    /// Reports the playhead so the video shows up (with progress) in Bilibili's watch history.
    public func reportProgress(aid: Int, cid: Int, seconds: Int) async throws {
        try await postAction("https://api.bilibili.com/x/v2/history/report",
                             form: ["aid": String(aid), "cid": String(cid), "progress": String(max(seconds, 0))])
    }

    // Comments

    /// Comments of a video, most liked first.
    public func comments(aid: Int, page: Int = 1, pageSize: Int = 20) async throws -> CommentPage {
        try await get(ReplyList.self, "https://api.bilibili.com/x/v2/reply", query: [
            "type": "1", "oid": String(aid), "sort": "1", "pn": String(page), "ps": String(pageSize),
        ]).commentPage(requested: page)
    }

    // Uploader

    public func uploaderCard(mid: Int) async throws -> UploaderCard {
        let r = try await get(CardResponse.self, "https://api.bilibili.com/x/web-interface/card",
                              query: ["mid": String(mid), "photo": "false"])
        return UploaderCard(mid: r.card.mid?.value ?? mid, name: r.card.name ?? "", face: BiliFormat.imageURL(r.card.face),
                            sign: r.card.sign ?? "", fans: r.follower ?? r.card.fans ?? 0,
                            archiveCount: r.archive_count, following: r.following ?? false)
    }

    /// An uploader's videos, newest first. The endpoint wants a few browser-fingerprint params
    /// (`dm_*`) besides WBI, or it answers -352.
    public func uploaderVideos(mid: Int, page: Int = 1, pageSize: Int = 30) async throws -> SpacePage {
        try await ensureBuvid()
        return try await getSigned(SpaceArcSearch.self, "https://api.bilibili.com/x/space/wbi/arc/search", query: [
            "mid": String(mid), "pn": String(page), "ps": String(pageSize), "order": "pubdate",
            "platform": "web", "web_location": "1550101",
            "dm_img_list": "[]",
            "dm_img_str": "V2ViR0wgMS4wIChPcGVuR0wgRVMgMi4wIENocm9taXVtKQ",
            "dm_cover_img_str": "QU5HTEUgKEFwcGxlLCBBTkdMRSBNZXRhbCBSZW5kZXJlcjogQXBwbGUgTTEsIFVuc3BlY2lmaWVkIFZlcnNpb24pR29vZ2xlIEluYy4gKEFwcGxlKQ",
            "dm_img_inter": #"{"ds":[],"wh":[0,0,0],"of":[0,0,0]}"#,
        ]).spacePage(requested: page)
    }

    // Favourite folder contents

    public func favContents(folderID: Int, page: Int = 1, pageSize: Int = 20) async throws -> SpacePage {
        try await get(FavResourceList.self, "https://api.bilibili.com/x/v3/fav/resource/list", query: [
            "media_id": String(folderID), "pn": String(page), "ps": String(pageSize), "platform": "web",
        ]).page(requested: page)
    }
}

// MARK: - Followed uploaders

extension BiliClient {
    /// mids of every uploader the user follows (`x/relation/followings`, 50 per page). Capped at
    /// `maxPages` pages so a huge follow list can't stall the app.
    public func followedMIDs(mid: Int, maxPages: Int = 40) async throws -> Set<Int> {
        struct R: Decodable { struct U: Decodable { let mid: Int }; let list: [U]?; let total: Int? }
        var out = Set<Int>()
        for pn in 1...maxPages {
            let r = try await get(R.self, "https://api.bilibili.com/x/relation/followings",
                                  query: ["vmid": String(mid), "ps": "50", "pn": String(pn), "order": "desc"])
            let list = r.list ?? []
            out.formUnion(list.map(\.mid))
            if list.count < 50 || (r.total.map { out.count >= $0 } ?? false) { break }
        }
        return out
    }
}

// MARK: - Share

extension BiliClient {
    /// A `https://b23.tv/…` short link for `url`, as the app's "copy link" produces. Sent without
    /// cookies, so the link carries no account information.
    public func shortLink(for url: String) async throws -> String {
        var req = URLRequest(url: URL(string: "https://api.biliapi.net/x/share/click")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let form = ["build": "6700300", "buvid": "0", "oid": url, "platform": "android",
                    "share_channel": "COPY", "share_id": "public.webview.0.0.pv", "share_mode": "3"]
        req.httpBody = Data(form.sorted { $0.key < $1.key }
            .map { "\(WBISigner.encode($0.key))=\(WBISigner.encode($0.value))" }.joined(separator: "&").utf8)
        let (data, _) = try await session.data(for: req)
        struct R: Decodable { let content: String? }
        guard let link = try decoder.decode(Envelope<R>.self, from: data).unwrap().content,
              link.hasPrefix("https://") else { throw BiliError.emptyPayload }
        return link
    }
}

// MARK: - Subtitles

/// One CC / AI subtitle track of a video part.
public struct SubtitleTrack: Sendable, Hashable, Identifiable {
    public let lan: String
    /// e.g. "中文（自动生成）".
    public let name: String
    public let url: URL
    public let isAI: Bool
    public var id: String { lan + url.absoluteString }
}

public struct SubtitleLine: Sendable, Hashable {
    public let from: Double
    public let to: Double
    public let text: String
}

extension BiliClient {
    /// Subtitle tracks from `x/player/wbi/v2` (AI ones need login).
    public func subtitleTracks(aid: Int, cid: Int) async throws -> [SubtitleTrack] {
        struct R: Decodable {
            struct Sub: Decodable {
                struct T: Decodable { let lan: String?; let lan_doc: String?; let subtitle_url: String?; let ai_type: Int?; let type: Int? }
                let subtitles: [T]?
            }
            let subtitle: Sub?
        }
        let r = try await getSigned(R.self, "https://api.bilibili.com/x/player/wbi/v2",
                                    query: ["aid": String(aid), "cid": String(cid)])
        return (r.subtitle?.subtitles ?? []).compactMap { t in
            guard let u = BiliFormat.imageURL(t.subtitle_url) else { return nil }
            let lan = t.lan ?? ""
            return SubtitleTrack(lan: lan, name: t.lan_doc ?? lan, url: u, isAI: lan.hasPrefix("ai-") || (t.type ?? 0) == 1)
        }
    }

    /// The lines of one track (`{body:[{from,to,content}]}`).
    public func subtitleLines(_ track: SubtitleTrack) async throws -> [SubtitleLine] {
        struct R: Decodable { struct L: Decodable { let from: Double; let to: Double; let content: String }; let body: [L]? }
        let (data, _) = try await session.data(from: track.url)
        return (try decoder.decode(R.self, from: data).body ?? []).map { SubtitleLine(from: $0.from, to: $0.to, text: $0.content) }
    }
}
