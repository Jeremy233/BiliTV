import Foundation

// Zones (分区) after the 2025 reorganisation, and the feed each zone page shows.

/// A video zone with its new id (1001–1031). The pre-2025 ids (1 动画, 4 游戏, 129 舞蹈…) are
/// gone from the site.
public struct Zone: Sendable, Hashable, Identifiable {
    public let tid: Int
    public let name: String
    /// The zone page is `https://www.bilibili.com/c/<route>/`.
    public let route: String
    public var id: Int { tid }
    public init(tid: Int, name: String, route: String) { self.tid = tid; self.name = name; self.route = route }

    /// The zones of the home page channel list, in the site's order, as the `channel_list` config
    /// embedded in https://www.bilibili.com/ lists them (checked 2026-12-02). Names are the labels the
    /// page renders: the config calls 1016 "户外潮流", the page shows "户外". Not included: the PGC
    /// channels before 动画 (番剧, 电影…, see ``RankingTab``), 公益, 超高清 and 视频播客, which link to
    /// special pages and have no zone id, and 神秘学 (1028), which the config hides.
    public static let all: [Zone] = [
        Zone(tid: 1005, name: "动画", route: "douga"),
        Zone(tid: 1008, name: "游戏", route: "game"),
        Zone(tid: 1007, name: "鬼畜", route: "kichiku"),
        Zone(tid: 1003, name: "音乐", route: "music"),
        Zone(tid: 1004, name: "舞蹈", route: "dance"),
        Zone(tid: 1001, name: "影视", route: "cinephile"),
        Zone(tid: 1002, name: "娱乐", route: "ent"),
        Zone(tid: 1010, name: "知识", route: "knowledge"),
        Zone(tid: 1012, name: "科技数码", route: "tech"),
        Zone(tid: 1009, name: "资讯", route: "information"),
        Zone(tid: 1020, name: "美食", route: "food"),
        Zone(tid: 1021, name: "小剧场", route: "shortplay"),
        Zone(tid: 1013, name: "汽车", route: "car"),
        Zone(tid: 1014, name: "时尚美妆", route: "fashion"),
        Zone(tid: 1018, name: "体育运动", route: "sports"),
        Zone(tid: 1024, name: "动物", route: "animal"),
        Zone(tid: 1029, name: "vlog", route: "vlog"),
        Zone(tid: 1006, name: "绘画", route: "painting"),
        Zone(tid: 1011, name: "人工智能", route: "ai"),
        Zone(tid: 1015, name: "家装房产", route: "home"),
        Zone(tid: 1016, name: "户外", route: "outdoors"),
        Zone(tid: 1017, name: "健身", route: "gym"),
        Zone(tid: 1019, name: "手工", route: "handmake"),
        Zone(tid: 1022, name: "旅游出行", route: "travel"),
        Zone(tid: 1023, name: "三农", route: "rural"),
        Zone(tid: 1025, name: "亲子", route: "parenting"),
        Zone(tid: 1026, name: "健康", route: "health"),
        Zone(tid: 1027, name: "情感", route: "emotion"),
        Zone(tid: 1030, name: "生活兴趣", route: "life_joy"),
        Zone(tid: 1031, name: "生活经验", route: "life_experience"),
    ]
}

/// One page of a zone feed.
public struct ZonePage: Sendable {
    public let cards: [VideoCard]
    /// nil when the zone has nothing more to show.
    public let nextPage: Int?
    public init(cards: [VideoCard], nextPage: Int?) { self.cards = cards; self.nextPage = nextPage }
}

/// `x/web-interface/region/feed/rcmd`.
struct ZoneFeed: Decodable {
    struct Archive: Decodable {
        struct Author: Decodable { let mid: FlexInt?; let name: String?; let face: String? }
        struct Stat: Decodable { let view: FlexInt? }
        let bvid: String?
        let title: String?
        let cover: String?
        let duration: FlexInt?
        let pubdate: FlexInt?
        let author: Author?
        let stat: Stat?
        let goto: String?

        var card: VideoCard? {
            guard (goto ?? "av") == "av", let bv = bvid, !bv.isEmpty, let title else { return nil }
            let seconds = duration?.value
            return VideoCard(bvid: bv, title: title, cover: BiliFormat.imageURL(cover), ownerName: author?.name ?? "",
                             ownerMID: author?.mid?.value ?? 0, ownerFace: BiliFormat.imageURL(author?.face),
                             durationText: seconds.map(BiliFormat.duration), durationSeconds: seconds,
                             viewsText: stat?.view?.value.map(BiliFormat.count), published: Lenient.date(pubdate))
        }
    }
    let archives: [Lenient.Item<Archive>]?

    /// The feed answers 62013 (暂时没有更多内容了) once a zone is exhausted.
    static func page(_ env: Envelope<ZoneFeed>, requested page: Int) throws -> ZonePage {
        if env.code == 62013 { return ZonePage(cards: [], nextPage: nil) }
        let cards = (try env.unwrap().archives ?? []).compactMap { $0.value?.card }
        return ZonePage(cards: cards, nextPage: cards.isEmpty ? nil : page + 1)
    }
}

extension BiliClient {
    /// The recommended videos a zone page shows, 15 per page. Only zone ids work: sub-zone ids
    /// are rejected with -400.
    public func zoneVideos(tid: Int, page: Int = 1) async throws -> ZonePage {
        try await ensureBuvid()
        let env = try await getEnvelope(ZoneFeed.self, "https://api.bilibili.com/x/web-interface/region/feed/rcmd", query: [
            "display_id": String(page), "request_cnt": "15", "from_region": String(tid), "device": "web", "plat": "30",
        ])
        return try ZoneFeed.page(env, requested: page)
    }
}
