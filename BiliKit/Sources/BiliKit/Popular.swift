import Foundation

// 热门: 综合热门, 每周必看, 入站必刷, 排行榜 and 全站音乐榜, as https://www.bilibili.com/v/popular/
// loads them.

// MARK: - Models

/// A video in one of the 热门 lists, with the line the site shows under it.
public struct PopularVideo: Sendable, Hashable, Identifiable {
    public let card: VideoCard
    /// 综合热门: a tag such as "百万播放"; 每周必看: the editors' note; 入站必刷: the achievement.
    /// nil when the list gives none.
    public let reason: String?
    public var id: String { card.bvid }
    public init(card: VideoCard, reason: String?) { self.card = card; self.reason = reason }
}

/// One page of 综合热门.
public struct PopularPage: Sendable {
    public let videos: [PopularVideo]
    /// nil at the end of the list.
    public let nextPage: Int?
    public init(videos: [PopularVideo], nextPage: Int?) { self.videos = videos; self.nextPage = nextPage }
}

/// An issue of 每周必看.
public struct WeeklyIssue: Sendable, Hashable, Identifiable {
    public let number: Int
    /// The issue's title, e.g. "花瓣飘来的方向".
    public let title: String
    /// Issue and week as the site prints them, e.g. "2026第401期 11.20 - 11.26".
    public let period: String
    public var id: Int { number }
    public init(number: Int, title: String, period: String) { self.number = number; self.title = title; self.period = period }
}

/// A tab of the ranking page (https://www.bilibili.com/v/popular/rank/<route>).
public struct RankingTab: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable {
        /// A video ranking of a zone; tid 0 is the whole site.
        case videos(tid: Int)
        /// A season ranking: 1 番剧, 2 电影, 3 纪录片, 4 国创, 5 电视剧, 7 综艺.
        case seasons(seasonType: Int)
    }

    public let name: String
    public let route: String
    public let kind: Kind
    public var id: String { route }
    public init(name: String, route: String, kind: Kind) { self.name = name; self.route = route; self.kind = kind }

    /// The 21 tabs in the site's order (the `popular_page_sort` list of the home page's
    /// `channel_list` config, checked 2026-12-02). Zone ids are the new ones: the older
    /// ``RankingZone/all`` no longer matches the page.
    public static let all: [RankingTab] = [
        RankingTab(name: "全部", route: "all", kind: .videos(tid: 0)),
        RankingTab(name: "番剧", route: "anime", kind: .seasons(seasonType: 1)),
        RankingTab(name: "国创", route: "guochuang", kind: .seasons(seasonType: 4)),
        RankingTab(name: "纪录片", route: "documentary", kind: .seasons(seasonType: 3)),
        RankingTab(name: "电影", route: "movie", kind: .seasons(seasonType: 2)),
        RankingTab(name: "电视剧", route: "tv", kind: .seasons(seasonType: 5)),
        RankingTab(name: "综艺", route: "variety", kind: .seasons(seasonType: 7)),
        RankingTab(name: "动画", route: "douga", kind: .videos(tid: 1005)),
        RankingTab(name: "游戏", route: "game", kind: .videos(tid: 1008)),
        RankingTab(name: "鬼畜", route: "kichiku", kind: .videos(tid: 1007)),
        RankingTab(name: "音乐", route: "music", kind: .videos(tid: 1003)),
        RankingTab(name: "舞蹈", route: "dance", kind: .videos(tid: 1004)),
        RankingTab(name: "影视", route: "cinephile", kind: .videos(tid: 1001)),
        RankingTab(name: "娱乐", route: "ent", kind: .videos(tid: 1002)),
        RankingTab(name: "知识", route: "knowledge", kind: .videos(tid: 1010)),
        RankingTab(name: "科技数码", route: "tech", kind: .videos(tid: 1012)),
        RankingTab(name: "美食", route: "food", kind: .videos(tid: 1020)),
        RankingTab(name: "汽车", route: "car", kind: .videos(tid: 1013)),
        RankingTab(name: "时尚美妆", route: "fashion", kind: .videos(tid: 1014)),
        RankingTab(name: "体育运动", route: "sports", kind: .videos(tid: 1018)),
        RankingTab(name: "动物", route: "animal", kind: .videos(tid: 1024)),
    ]
}

/// A season in a PGC ranking.
public struct RankedSeason: Sendable, Hashable, Identifiable {
    public let rank: Int
    public let seasonID: Int
    public let title: String
    /// Vertical poster.
    public let cover: URL?
    /// "更新至第12话", "全6集".
    public let episodesText: String?
    /// "9.4分"; nil when not rated.
    public let rating: String?
    /// "15.3亿".
    public let viewsText: String?
    /// Followers (追番/追剧), "525.9万".
    public let followersText: String?
    /// "大会员", "出品", "独家"…
    public let badge: String?
    public var id: Int { seasonID }

    public init(rank: Int, seasonID: Int, title: String, cover: URL?, episodesText: String?, rating: String?,
                viewsText: String?, followersText: String?, badge: String?) {
        self.rank = rank; self.seasonID = seasonID; self.title = title; self.cover = cover; self.episodesText = episodesText
        self.rating = rating; self.viewsText = viewsText; self.followersText = followersText; self.badge = badge
    }
}

/// One ranking, in rank order (the first element is rank 1).
public enum Ranking: Sendable {
    case videos([VideoCard])
    case seasons([RankedSeason])
}

/// An issue of 全站音乐榜, published weekly.
public struct MusicChartIssue: Sendable, Hashable, Identifiable {
    /// Pass to ``BiliClient/musicChart(issueID:)``.
    public let id: Int
    /// The issue number (第233期).
    public let number: Int
    public let published: Date
    public init(id: Int, number: Int, published: Date) { self.id = id; self.number = number; self.published = published }
}

/// A song on 全站音乐榜.
public struct MusicChartEntry: Sendable, Hashable, Identifiable {
    public let musicID: String
    public let rank: Int
    public let title: String
    public let singer: String
    public let album: String?
    /// The video the chart links the song to; nil when it has none.
    public let video: VideoCard?
    public var id: String { musicID }

    public init(musicID: String, rank: Int, title: String, singer: String, album: String?, video: VideoCard?) {
        self.musicID = musicID; self.rank = rank; self.title = title; self.singer = singer; self.album = album; self.video = video
    }
}

// MARK: - DTOs

/// `rcmd_reason` is `{content, corner_mark}` in 综合热门 and a plain string in 每周必看.
struct PopularReason: Decodable {
    let text: String?
    init(from decoder: Decoder) throws {
        struct Tag: Decodable { let content: String? }
        if let s = try? decoder.singleValueContainer().decode(String.self) { text = Lenient.text(s) }
        else { text = Lenient.text((try? Tag(from: decoder))?.content) }
    }
}

/// An archive of `popular`, `popular/series/one`, `popular/precious` and `ranking/v2`.
struct PopularArchive: Decodable {
    struct Owner: Decodable { let mid: FlexInt?; let name: String?; let face: String? }
    struct Stat: Decodable { let view: FlexInt? }
    let bvid: String?
    let title: String?
    let pic: String?
    let duration: FlexInt?
    let pubdate: FlexInt?
    let owner: Owner?
    let stat: Stat?
    let rcmd_reason: PopularReason?
    let achievement: String?

    var card: VideoCard? {
        guard let bv = bvid, !bv.isEmpty, let title else { return nil }
        let seconds = duration?.value
        return VideoCard(bvid: bv, title: title, cover: BiliFormat.imageURL(pic), ownerName: owner?.name ?? "",
                         ownerMID: owner?.mid?.value ?? 0, ownerFace: BiliFormat.imageURL(owner?.face),
                         durationText: seconds.map(BiliFormat.duration), durationSeconds: seconds,
                         viewsText: stat?.view?.value.map(BiliFormat.count), published: Lenient.date(pubdate))
    }

    var popular: PopularVideo? {
        card.map { PopularVideo(card: $0, reason: Lenient.text(achievement) ?? rcmd_reason?.text) }
    }
}

struct PopularArchiveList: Decodable {
    let list: [Lenient.Item<PopularArchive>]?
    let no_more: Bool?
    /// 入站必刷's one-line summary.
    let explain: String?

    var videos: [PopularVideo] { (list ?? []).compactMap { $0.value?.popular } }
    var cards: [VideoCard] { (list ?? []).compactMap { $0.value?.card } }

    func popularPage(requested page: Int) -> PopularPage {
        let videos = videos
        return PopularPage(videos: videos, nextPage: (no_more ?? false) || videos.isEmpty ? nil : page + 1)
    }
}

/// `popular/series/list`.
struct WeeklySeriesList: Decodable {
    struct Issue: Decodable { let number: FlexInt?; let subject: String?; let name: String? }
    let list: [Lenient.Item<Issue>]?

    var issues: [WeeklyIssue] {
        (list ?? []).compactMap(\.value).compactMap { i in
            guard let n = i.number?.value else { return nil }
            return WeeklyIssue(number: n, title: i.subject ?? "", period: i.name ?? "")
        }
    }
}

/// `pgc/web/rank/list` (`result`) and `pgc/season/rank/web/list` (`data`).
struct SeasonRankList: Decodable {
    struct Item: Decodable {
        struct NewEp: Decodable { let index_show: String? }
        struct Stat: Decodable { let view: FlexInt?; let follow: FlexInt? }
        struct Badge: Decodable { let text: String? }
        let season_id: FlexInt?
        let title: String?
        let cover: String?
        let rank: FlexInt?
        let rating: String?
        let badge: String?
        let badge_info: Badge?
        let new_ep: NewEp?
        let desc: String?
        let stat: Stat?
    }
    let list: [Lenient.Item<Item>]?

    var seasons: [RankedSeason] {
        (list ?? []).compactMap(\.value).enumerated().compactMap { index, i in
            guard let id = i.season_id?.value, id > 0, let title = i.title else { return nil }
            return RankedSeason(rank: i.rank?.value ?? index + 1, seasonID: id, title: title,
                                cover: BiliFormat.imageURL(i.cover),
                                episodesText: Lenient.text(i.new_ep?.index_show) ?? Lenient.text(i.desc),
                                rating: Lenient.text(i.rating), viewsText: i.stat?.view?.value.map(BiliFormat.count),
                                followersText: i.stat?.follow?.value.map(BiliFormat.count),
                                badge: Lenient.text(i.badge_info?.text) ?? Lenient.text(i.badge))
        }
    }
}

/// `copyright-music-publicity/toplist/all_period`: issues grouped by year.
struct MusicChartPeriods: Decodable {
    struct Period: Decodable { let ID: FlexInt?; let priod: FlexInt?; let publish_time: FlexInt? }
    let list: [String: [Lenient.Item<Period>]]?

    var issues: [MusicChartIssue] {
        (list ?? [:]).values.joined().compactMap(\.value).compactMap { p -> MusicChartIssue? in
            guard let id = p.ID?.value, let published = Lenient.date(p.publish_time) else { return nil }
            return MusicChartIssue(id: id, number: p.priod?.value ?? 0, published: published)
        }
        .sorted { $0.published > $1.published }
    }
}

/// `copyright-music-publicity/toplist/music_list`.
struct MusicChartList: Decodable {
    struct Song: Decodable {
        let music_id: String?
        let music_title: String?
        let singer: String?
        let album: String?
        let rank: FlexInt?
        let creation_bvid: String?
        let creation_title: String?
        let creation_cover: String?
        let creation_nickname: String?
        let creation_up: FlexInt?
        let creation_duration: FlexInt?
        let creation_play: FlexInt?

        var entry: MusicChartEntry? {
            guard let id = Lenient.text(music_id), let title = music_title, let rank = rank?.value else { return nil }
            var video: VideoCard?
            if let bv = Lenient.text(creation_bvid) {
                let seconds = creation_duration?.value
                video = VideoCard(bvid: bv, title: creation_title ?? title, cover: BiliFormat.imageURL(creation_cover),
                                  ownerName: creation_nickname ?? "", ownerMID: creation_up?.value ?? 0,
                                  durationText: seconds.map(BiliFormat.duration), durationSeconds: seconds,
                                  viewsText: creation_play?.value.map(BiliFormat.count), published: nil)
            }
            return MusicChartEntry(musicID: id, rank: rank, title: title, singer: singer ?? "",
                                   album: Lenient.text(album), video: video)
        }
    }
    let list: [Lenient.Item<Song>]?

    var entries: [MusicChartEntry] { (list ?? []).compactMap { $0.value?.entry } }
}

// MARK: - Requests

extension BiliClient {
    /// 综合热门 with each video's recommendation tag, 20 per page.
    public func popularVideos(page: Int = 1) async throws -> PopularPage {
        try await ensureBuvid()
        return try await get(PopularArchiveList.self, "https://api.bilibili.com/x/web-interface/popular",
                             query: ["ps": "20", "pn": String(page)]).popularPage(requested: page)
    }

    /// Every issue of 每周必看, newest first.
    public func weeklyIssues() async throws -> [WeeklyIssue] {
        try await ensureBuvid()
        return try await get(WeeklySeriesList.self, "https://api.bilibili.com/x/web-interface/popular/series/list").issues
    }

    /// The videos of one 每周必看 issue, with the editors' notes.
    public func weeklyVideos(issue number: Int) async throws -> [PopularVideo] {
        try await ensureBuvid()
        return try await get(PopularArchiveList.self, "https://api.bilibili.com/x/web-interface/popular/series/one",
                             query: ["number": String(number)]).videos
    }

    /// 入站必刷: a fixed list (about 100 videos) with what each one achieved, and the page's summary line.
    public func mustWatchVideos() async throws -> (summary: String, videos: [PopularVideo]) {
        try await ensureBuvid()
        let r = try await get(PopularArchiveList.self, "https://api.bilibili.com/x/web-interface/popular/precious",
                              query: ["page_size": "100", "page": "1"])
        return (r.explain ?? "", r.videos)
    }

    /// One tab of the ranking page: up to 100 videos, or up to 100 seasons for the PGC tabs.
    public func ranking(_ tab: RankingTab) async throws -> Ranking {
        try await ensureBuvid()
        switch tab.kind {
        case let .videos(tid):
            return .videos(try await get(PopularArchiveList.self, "https://api.bilibili.com/x/web-interface/ranking/v2",
                                         query: ["rid": String(tid), "type": "all"]).cards)
        case let .seasons(seasonType):
            // The site asks the older endpoint for 番剧 and the newer one for the rest.
            let url = seasonType == 1 ? "https://api.bilibili.com/pgc/web/rank/list"
                                      : "https://api.bilibili.com/pgc/season/rank/web/list"
            return .seasons(try await get(SeasonRankList.self, url,
                                          query: ["day": "3", "season_type": String(seasonType)]).seasons)
        }
    }

    /// Every issue of 全站音乐榜, newest first.
    public func musicChartIssues() async throws -> [MusicChartIssue] {
        try await ensureBuvid()
        return try await get(MusicChartPeriods.self, "https://api.bilibili.com/x/copyright-music-publicity/toplist/all_period",
                             query: ["list_type": "1"]).issues
    }

    /// The songs of one 全站音乐榜 issue, in rank order.
    public func musicChart(issueID: Int) async throws -> [MusicChartEntry] {
        try await ensureBuvid()
        return try await get(MusicChartList.self, "https://api.bilibili.com/x/copyright-music-publicity/toplist/music_list",
                             query: ["list_id": String(issueID)]).entries
    }
}
