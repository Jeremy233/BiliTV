import Foundation

// 动态 (needs login): the feed of followed uploaders and seasons, the followed-uploader list with
// its "updated" dots, the followed streamers who are live, and the new-item count.
//
// Not verified with a logged-in session: anonymously every endpoint here answers -101. The shapes
// come from the existing `followedVideos` decoder, the t.bilibili.com scripts (2026-12-02) and the
// anonymous `feed/hot` list; docs/api/discovery.md lists what is still an assumption.

// MARK: - Models

/// The feed tabs of t.bilibili.com (专栏 is left out: articles are not shown on TV).
public enum DynamicFeedType: String, Sendable, CaseIterable, Identifiable {
    case all
    case video
    /// Episode updates of followed 番剧 and 影视.
    case pgc

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: "全部"
        case .video: "视频投稿"
        case .pgc: "追番追剧"
        }
    }
}

/// A new episode of a followed season.
public struct DynamicEpisode: Sendable, Hashable {
    public let seasonID: Int
    public let episodeID: Int
    /// The episode's title as the feed shows it.
    public let title: String
    public let cover: URL?
    /// "番剧", "国创", "电视剧"…
    public let badge: String?

    public init(seasonID: Int, episodeID: Int, title: String, cover: URL?, badge: String?) {
        self.seasonID = seasonID; self.episodeID = episodeID; self.title = title; self.cover = cover; self.badge = badge
    }
}

/// One feed item. Text, image, article and forwarded posts are skipped.
public struct DynamicItem: Sendable, Hashable, Identifiable {
    public enum Content: Sendable, Hashable {
        case video(VideoCard)
        case episode(DynamicEpisode)
        /// A followed streamer went live (or the stream has ended, see ``LiveRoomCard/isLive``).
        case live(LiveRoomCard)
    }

    public let id: String
    /// For an episode, the season's name.
    public let authorName: String
    public let authorMID: Int
    public let authorFace: URL?
    /// The feed's own time text: "5分钟前", "昨天 20:15", "2022年10月25日".
    public let publishedText: String
    public let published: Date?
    public let content: Content

    public init(id: String, authorName: String, authorMID: Int, authorFace: URL?, publishedText: String, published: Date?,
                content: Content) {
        self.id = id; self.authorName = authorName; self.authorMID = authorMID; self.authorFace = authorFace
        self.publishedText = publishedText; self.published = published; self.content = content
    }
}

/// One page of the dynamic feed.
public struct DynamicFeedPage: Sendable {
    public let items: [DynamicItem]
    /// Pass back as `offset` for the next page; nil at the end.
    public let nextOffset: String?
    /// Keep the first page's value and pass it to ``BiliClient/newDynamicsCount(_:since:)``.
    public let updateBaseline: String?

    public init(items: [DynamicItem], nextOffset: String?, updateBaseline: String?) {
        self.items = items; self.nextOffset = nextOffset; self.updateBaseline = updateBaseline
    }
}

/// A followed uploader in the row above the feed.
public struct FollowedUploader: Sendable, Hashable, Identifiable {
    public let mid: Int
    public let name: String
    public let face: URL?
    /// Posted something the user has not seen yet (the dot on the site).
    public let hasUpdate: Bool
    public var id: Int { mid }

    public init(mid: Int, name: String, face: URL?, hasUpdate: Bool) {
        self.mid = mid; self.name = name; self.face = face; self.hasUpdate = hasUpdate
    }
}

/// The side panels of t.bilibili.com.
public struct DynamicPortal: Sendable {
    /// Followed uploaders, recently active first.
    public let uploaders: [FollowedUploader]
    /// Pass to ``BiliClient/followedUploaders(after:)`` for the rest of the list; nil when complete.
    public let moreUploaders: String?
    /// Followed streamers who are live now. Cover, area and viewer count are not part of this list.
    public let liveNow: [LiveRoomCard]

    public init(uploaders: [FollowedUploader], moreUploaders: String?, liveNow: [LiveRoomCard]) {
        self.uploaders = uploaders; self.moreUploaders = moreUploaders; self.liveNow = liveNow
    }
}

// MARK: - DTOs

/// `x/polymer/web-dynamic/v1/feed/all`.
struct DynamicFeedResult: Decodable {
    struct Item: Decodable {
        struct Modules: Decodable {
            struct Author: Decodable {
                let mid: FlexInt?
                let name: String?
                let face: String?
                let pub_ts: FlexInt?
                let pub_time: String?
            }
            struct Dynamic: Decodable { let major: Major? }
            let module_author: Author?
            let module_dynamic: Dynamic?
        }
        let id_str: Lenient.Text?
        let visible: Bool?
        let modules: Modules?
    }

    struct Major: Decodable {
        struct Archive: Decodable {
            struct Stat: Decodable { let play: Lenient.Text? }
            let bvid: String?
            let title: String?
            let cover: String?
            let duration_text: String?
            let stat: Stat?
        }
        struct PGC: Decodable {
            struct Badge: Decodable { let text: String? }
            let season_id: FlexInt?
            let epid: FlexInt?
            let title: String?
            let cover: String?
            let badge: Badge?
        }
        /// `MAJOR_TYPE_LIVE`: a live card.
        struct Live: Decodable {
            let id: FlexInt?
            let title: String?
            let cover: String?
            /// Area name.
            let desc_first: String?
            /// "1.2万人看过".
            let desc_second: String?
            let live_state: FlexInt?
        }
        /// `MAJOR_TYPE_LIVE_RCMD`: `content` is a JSON document inside a string.
        struct LiveRcmd: Decodable {
            struct Payload: Decodable { let live_play_info: Info? }
            struct Info: Decodable {
                struct Watched: Decodable { let text_large: String? }
                let room_id: FlexInt?
                let title: String?
                let cover: String?
                let area_name: String?
                let online: FlexInt?
                let watched_show: Watched?
                let live_status: FlexInt?
            }
            let info: Info?

            enum CodingKeys: String, CodingKey { case content }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                if let json = try? c.decode(String.self, forKey: .content) {
                    info = (try? JSONDecoder().decode(Payload.self, from: Data(json.utf8)))?.live_play_info
                } else {
                    info = (try? c.decode(Payload.self, forKey: .content))?.live_play_info
                }
            }
        }
        let archive: Archive?
        let pgc: PGC?
        let live: Live?
        let live_rcmd: LiveRcmd?
    }

    let has_more: Bool?
    let offset: Lenient.Text?
    let update_baseline: Lenient.Text?
    let items: [Lenient.Item<Item>]?

    var page: DynamicFeedPage {
        let list = (items ?? []).compactMap { $0.value.flatMap(Self.item) }
        let next = (has_more ?? false) ? Lenient.text(offset?.value) : nil
        return DynamicFeedPage(items: list, nextOffset: next, updateBaseline: Lenient.text(update_baseline?.value))
    }

    static func item(_ i: Item) -> DynamicItem? {
        guard i.visible != false, let id = Lenient.text(i.id_str?.value), let major = i.modules?.module_dynamic?.major
        else { return nil }
        let author = i.modules?.module_author
        let name = author?.name ?? "", mid = author?.mid?.value ?? 0, face = BiliFormat.imageURL(author?.face)
        let published = Lenient.date(author?.pub_ts)
        let content: DynamicItem.Content
        if let a = major.archive, let bv = Lenient.text(a.bvid), let title = a.title {
            content = .video(VideoCard(bvid: bv, title: title, cover: BiliFormat.imageURL(a.cover), ownerName: name,
                                       ownerMID: mid, ownerFace: face,
                                       durationText: a.duration_text.map(SearchResult.normaliseDuration),
                                       viewsText: Lenient.text(a.stat?.play?.value), published: published))
        } else if let p = major.pgc, let season = p.season_id?.value, let ep = p.epid?.value {
            content = .episode(DynamicEpisode(seasonID: season, episodeID: ep, title: p.title ?? "",
                                              cover: BiliFormat.imageURL(p.cover), badge: Lenient.text(p.badge?.text)))
        } else if let r = major.live_rcmd?.info, let room = r.room_id?.value, room > 0 {
            content = .live(LiveRoomCard(roomID: room, title: r.title ?? "", cover: BiliFormat.imageURL(r.cover),
                                         streamerName: name, streamerMID: mid, streamerFace: face,
                                         viewersText: Lenient.text(r.watched_show?.text_large).map(BiliFormat.siteCount)
                                             ?? r.online?.value.map(BiliFormat.count),
                                         area: Lenient.text(r.area_name), isLive: r.live_status?.value == 1))
        } else if let l = major.live, let room = l.id?.value, room > 0 {
            content = .live(LiveRoomCard(roomID: room, title: l.title ?? "", cover: BiliFormat.imageURL(l.cover),
                                         streamerName: name, streamerMID: mid, streamerFace: face,
                                         viewersText: Lenient.text(l.desc_second), area: Lenient.text(l.desc_first),
                                         isLive: l.live_state?.value == 1))
        } else {
            return nil
        }
        return DynamicItem(id: id, authorName: name, authorMID: mid, authorFace: face,
                           publishedText: author?.pub_time ?? "", published: published, content: content)
    }
}

/// `x/polymer/web-dynamic/v1/portal` and `…/uplist`.
struct DynamicPortalResult: Decodable {
    struct Up: Decodable {
        let mid: FlexInt?
        let uname: String?
        let face: String?
        let has_update: Lenient.Flag?

        var uploader: FollowedUploader? {
            guard let mid = mid?.value, mid > 0 else { return nil }
            return FollowedUploader(mid: mid, name: uname ?? "", face: BiliFormat.imageURL(face),
                                    hasUpdate: has_update?.value ?? false)
        }
    }

    /// A plain array without `up_list_more`, `{items, has_more, offset}` with it (and from `uplist`).
    struct UpList: Decodable {
        let uploaders: [FollowedUploader]
        let nextOffset: String?

        enum CodingKeys: String, CodingKey { case items, has_more, offset }
        init(from decoder: Decoder) throws {
            if let list = try? decoder.singleValueContainer().decode([Lenient.Item<Up>].self) {
                uploaders = list.compactMap { $0.value?.uploader }
                nextOffset = nil
                return
            }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            uploaders = ((try? c.decode([Lenient.Item<Up>].self, forKey: .items)) ?? []).compactMap { $0.value?.uploader }
            let more = (try? c.decode(Lenient.Flag.self, forKey: .has_more))?.value ?? false
            nextOffset = more ? Lenient.text((try? c.decode(Lenient.Text.self, forKey: .offset))?.value) : nil
        }
    }

    struct LiveUsers: Decodable {
        struct User: Decodable {
            let mid: FlexInt?
            let uname: String?
            let face: String?
            let room_id: FlexInt?
            let title: String?

            var card: LiveRoomCard? {
                guard let room = room_id?.value, room > 0 else { return nil }
                return LiveRoomCard(roomID: room, title: title ?? "", cover: nil, streamerName: uname ?? "",
                                    streamerMID: mid?.value ?? 0, streamerFace: BiliFormat.imageURL(face),
                                    viewersText: nil, area: nil, isLive: true)
            }
        }
        let items: [Lenient.Item<User>]?
    }

    let up_list: Lenient.Item<UpList>?
    let live_users: Lenient.Item<LiveUsers>?

    var portal: DynamicPortal {
        let ups = up_list?.value
        return DynamicPortal(uploaders: ups?.uploaders ?? [], moreUploaders: ups?.nextOffset,
                             liveNow: (live_users?.value?.items ?? []).compactMap { $0.value?.card })
    }
}

/// `x/polymer/web-dynamic/v1/feed/all/update`; the count may arrive as a string.
struct DynamicUpdateResult: Decodable {
    let update_num: FlexInt?
}

// MARK: - Requests

extension BiliClient {
    /// The dynamic feed (needs login). Pass the previous page's `nextOffset` to continue.
    public func dynamicFeed(_ type: DynamicFeedType = .all, offset: String? = nil) async throws -> DynamicFeedPage {
        try await ensureBuvid()
        var q = ["type": type.rawValue, "timezone_offset": "-480", "platform": "web", "features": "itemOpusStyle"]
        if let offset { q["offset"] = offset }
        return try await get(DynamicFeedResult.self, "https://api.bilibili.com/x/polymer/web-dynamic/v1/feed/all",
                             query: q).page
    }

    /// How many items arrived since `baseline` (a page's ``DynamicFeedPage/updateBaseline``). Needs login.
    public func newDynamicsCount(_ type: DynamicFeedType = .all, since baseline: String) async throws -> Int {
        try await ensureBuvid()
        return try await get(DynamicUpdateResult.self, "https://api.bilibili.com/x/polymer/web-dynamic/v1/feed/all/update",
                             query: ["type": type.rawValue, "update_baseline": baseline]).update_num?.value ?? 0
    }

    /// Followed uploaders with their "updated" flag and the followed streamers who are live (needs login).
    public func dynamicPortal() async throws -> DynamicPortal {
        try await ensureBuvid()
        return try await get(DynamicPortalResult.self, "https://api.bilibili.com/x/polymer/web-dynamic/v1/portal",
                             query: ["up_list_more": "1"]).portal
    }

    /// The rest of the followed-uploader list, from ``DynamicPortal/moreUploaders``. Needs login.
    public func followedUploaders(after offset: String) async throws -> (uploaders: [FollowedUploader], nextOffset: String?) {
        try await ensureBuvid()
        let r = try await get(DynamicPortalResult.UpList.self, "https://api.bilibili.com/x/polymer/web-dynamic/v1/uplist",
                              query: ["offset": offset, "platform": "web"])
        return (r.uploaders, r.nextOffset)
    }
}
