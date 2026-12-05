import Foundation

// Browsing the six PGC channels: featured banners, the hot ranking, the recommended feed, the
// new-episode timetable and the filterable index. All anonymous GETs (checked 2026-12-02).

// MARK: - Banners

/// A featured season at the top of a channel page.
public struct PGCBanner: Sendable, Hashable, Identifiable {
    /// "ss<season>" or "ep<episode>".
    public let id: String
    public let title: String
    /// Line under the title, e.g. "美少女枪手们的日常".
    public let tagline: String?
    /// Wide key art: 16:9 (1600×900) on 番剧 and 国创, about 4:1 (4028×988) on the other channels.
    public let image: URL?
    /// Title logo artwork (番剧 and 国创 only).
    public let logo: URL?
    /// At least one id is set. Open with ``BiliClient/pgcSeason(seasonID:)`` or ``BiliClient/pgcSeason(episodeID:)``.
    public let seasonID: Int?
    public let episodeID: Int?

    public init(title: String, tagline: String?, image: URL?, logo: URL? = nil, seasonID: Int?, episodeID: Int? = nil) {
        self.title = title; self.tagline = tagline; self.image = image; self.logo = logo
        self.seasonID = seasonID; self.episodeID = episodeID
        id = seasonID.map { "ss\($0)" } ?? "ep\(episodeID ?? 0)"
    }
}

/// `pgc/page/web/v3` (番剧, 国创) and `pgc/page/web/v2` (the others): the modules of a channel page.
/// Only the banner module is used; banners that open a web page instead of a season are skipped.
struct PGCChannelPage: Decodable {
    struct Module: Decodable {
        let style: String?
        let items: LossyArray<Item>?
    }
    struct Item: Decodable {
        let title: String?
        /// Tagline in `web_banner_v4`.
        let play_title: String?
        /// Tagline in `web_banner_v2`.
        let sub_title: String?
        let cover: String?
        let title_logo: String?
        let season_id: FlexInt?
        let link: String?
    }
    let modules: LossyArray<Module>?

    var banners: [PGCBanner] {
        let items = (modules?.elements ?? []).filter { $0.style?.hasPrefix("web_banner") == true }
            .flatMap { $0.items?.elements ?? [] }
        return items.compactMap { i in
            guard let title = PGCDecode.nonEmpty(i.title) else { return nil }
            let target = PGCDecode.playTarget(i.link)
            let season = i.season_id?.value.flatMap { $0 > 0 ? $0 : nil } ?? target.seasonID
            guard season != nil || target.episodeID != nil else { return nil }
            return PGCBanner(title: title, tagline: PGCDecode.nonEmpty(i.play_title) ?? PGCDecode.nonEmpty(i.sub_title),
                             image: BiliFormat.imageURL(i.cover), logo: BiliFormat.imageURL(i.title_logo),
                             seasonID: season, episodeID: season == nil ? target.episodeID : nil)
        }
    }
}

// MARK: - Ranking

/// `pgc/season/rank/web/list`: the channel's top 100 over the last three days.
struct PGCRankList: Decodable {
    struct Item: Decodable {
        struct NewEp: Decodable { let index_show: String? }
        struct Stat: Decodable { let view: FlexInt? }
        struct IconFont: Decodable { let text: String? }
        let season_id: FlexInt?
        let title: String?
        let cover: String?
        let ss_horizontal_cover: String?
        let badge: String?
        let badge_info: PGCBadgeInfo?
        let new_ep: NewEp?
        let rating: FlexText?
        let rank: FlexInt?
        let stat: Stat?
        let icon_font: IconFont?
    }
    let list: LossyArray<Item>?

    func cards(seasonType: Int) -> [PGCSeasonCard] {
        (list?.elements ?? []).compactMap { i in
            guard let id = i.season_id?.value, let title = i.title else { return nil }
            return PGCSeasonCard(seasonID: id, title: title, cover: BiliFormat.imageURL(i.cover),
                                 horizontalCover: BiliFormat.imageURL(i.ss_horizontal_cover),
                                 badge: PGCDecode.badge(i.badge_info, fallback: i.badge),
                                 progressText: PGCDecode.nonEmpty(i.new_ep?.index_show),
                                 rating: PGCDecode.rating(i.rating?.value),
                                 statText: PGCDecode.nonEmpty(i.icon_font?.text) ?? i.stat?.view?.value.map(BiliFormat.count),
                                 rank: i.rank?.value, seasonType: seasonType)
        }
    }
}

// MARK: - Recommended feed

/// One page of a channel's recommendations.
public struct PGCFeedPage: Sendable {
    public let cards: [PGCSeasonCard]
    /// Pass to ``BiliClient/pgcRecommended(_:cursor:)`` for the next page; nil at the end.
    public let nextCursor: Int?
    public init(cards: [PGCSeasonCard], nextCursor: Int?) { self.cards = cards; self.nextCursor = nextCursor }
}

/// `pgc/page/web/v3/feed` (番剧, 国创: cards grouped in `sub_items`, mixed with nested ranking
/// cards, which are skipped) and `pgc/page/web/feed` (the others: flat items).
struct PGCFeed: Decodable {
    struct Item: Decodable {
        struct Hover: Decodable { let img: String?; let text: LossyArray<String>? }
        struct Stat: Decodable { let view: FlexInt? }
        let card_style: String?
        let season_id: FlexInt?
        let episode_id: FlexInt?
        let season_type: FlexInt?
        let title: String?
        let sub_title: String?
        let cover: String?
        let hover: Hover?
        let rating: FlexText?
        let stat: Stat?
        let sub_items: LossyArray<Item>?
    }
    let coursor: FlexInt?
    let has_next: FlexBool?
    let items: LossyArray<Item>?

    var page: PGCFeedPage {
        let flat = (items?.elements ?? []).flatMap { $0.sub_items?.elements ?? [$0] }
        let cards: [PGCSeasonCard] = flat.compactMap { i in
            guard i.card_style == nil || i.card_style == "v_card",
                  let id = i.season_id?.value, let title = i.title else { return nil }
            // No dedicated field: the hover tags end with the episode state ("更新至第1281话", "全24话").
            let progress = i.hover?.text?.elements.last { $0.hasPrefix("更新至") || $0.hasPrefix("全") }
            return PGCSeasonCard(seasonID: id, title: title, cover: BiliFormat.imageURL(i.cover),
                                 horizontalCover: BiliFormat.imageURL(i.hover?.img),
                                 subtitle: PGCDecode.nonEmpty(i.sub_title), progressText: progress,
                                 rating: PGCDecode.rating(i.rating?.value),
                                 statText: i.stat?.view?.value.flatMap { $0 > 0 ? BiliFormat.count($0) : nil },
                                 episodeID: i.episode_id?.value, seasonType: i.season_type?.value)
        }
        let more = (has_next?.value ?? false) && !flat.isEmpty
        return PGCFeedPage(cards: cards, nextCursor: more ? coursor?.value : nil)
    }
}

// MARK: - Timetable

/// One day of the new-episode timetable.
public struct PGCTimelineDay: Sendable, Hashable, Identifiable {
    public var id: Date { date }
    /// Midnight, Beijing time.
    public let date: Date
    /// "12-3".
    public let dateText: String
    /// 1 = Monday … 7 = Sunday.
    public let weekday: Int
    public let isToday: Bool
    public let episodes: [PGCTimelineEpisode]

    /// "周一" … "周日".
    public var weekdayText: String {
        let names = ["一", "二", "三", "四", "五", "六", "日"]
        return (1...7).contains(weekday) ? "周" + names[weekday - 1] : ""
    }

    public init(date: Date, dateText: String, weekday: Int, isToday: Bool, episodes: [PGCTimelineEpisode]) {
        self.date = date; self.dateText = dateText; self.weekday = weekday; self.isToday = isToday; self.episodes = episodes
    }
}

/// A scheduled episode. Unpublished and delayed entries can't be played yet: the playurl answers
/// "啥都木有" (-404) for them.
public struct PGCTimelineEpisode: Sendable, Hashable, Identifiable {
    public var id: String { "\(seasonID)-\(episodeTitle)" }
    public let seasonID: Int
    /// nil for a delayed entry (the service sends 0).
    public let episodeID: Int?
    /// Season title.
    public let title: String
    /// "第22话".
    public let episodeTitle: String
    /// "17:00", Beijing time.
    public let time: String
    public let publishDate: Date?
    public let isPublished: Bool
    /// Vertical season poster.
    public let cover: URL?
    /// 16:9 still of the episode.
    public let episodeCover: URL?
    public let isDelayed: Bool
    /// "数码修复，本周停更".
    public let delayReason: String?

    public init(seasonID: Int, episodeID: Int?, title: String, episodeTitle: String, time: String, publishDate: Date?,
                isPublished: Bool, cover: URL?, episodeCover: URL?, isDelayed: Bool = false, delayReason: String? = nil) {
        self.seasonID = seasonID; self.episodeID = episodeID; self.title = title; self.episodeTitle = episodeTitle
        self.time = time; self.publishDate = publishDate; self.isPublished = isPublished; self.cover = cover
        self.episodeCover = episodeCover; self.isDelayed = isDelayed; self.delayReason = delayReason
    }
}

/// One element of `pgc/web/timeline` `result`.
struct PGCTimelineDTO: Decodable {
    struct Episode: Decodable {
        let season_id: FlexInt?
        let episode_id: FlexInt?
        let title: String?
        let pub_index: String?
        let pub_time: String?
        let pub_ts: FlexInt?
        let published: FlexBool?
        let cover: String?
        let ep_cover: String?
        let delay: FlexBool?
        let delay_index: String?
        let delay_reason: String?
    }
    let date: String?
    let date_ts: FlexInt?
    let day_of_week: FlexInt?
    let is_today: FlexBool?
    let episodes: LossyArray<Episode>?

    var day: PGCTimelineDay? {
        guard let ts = date_ts?.value else { return nil }
        let episodes: [PGCTimelineEpisode] = (episodes?.elements ?? []).compactMap { e in
            guard let season = e.season_id?.value, let title = e.title else { return nil }
            let delayed = e.delay?.value ?? false
            return PGCTimelineEpisode(
                seasonID: season, episodeID: e.episode_id?.value.flatMap { $0 > 0 ? $0 : nil }, title: title,
                episodeTitle: PGCDecode.nonEmpty(e.pub_index) ?? e.delay_index ?? "", time: e.pub_time ?? "",
                publishDate: PGCDecode.date(e.pub_ts?.value), isPublished: e.published?.value ?? false,
                cover: BiliFormat.imageURL(e.cover), episodeCover: BiliFormat.imageURL(e.ep_cover),
                isDelayed: delayed, delayReason: delayed ? PGCDecode.nonEmpty(e.delay_reason) : nil)
        }
        return PGCTimelineDay(date: Date(timeIntervalSince1970: TimeInterval(ts)), dateText: date ?? "",
                              weekday: day_of_week?.value ?? 0, isToday: is_today?.value ?? false, episodes: episodes)
    }
}

// MARK: - Index

/// The filters and sort orders a channel's index offers (they differ per channel).
public struct PGCIndexFilters: Sendable {
    public let filters: [PGCIndexFilter]
    public let orders: [PGCIndexOrder]
    public init(filters: [PGCIndexFilter], orders: [PGCIndexOrder]) { self.filters = filters; self.orders = orders }
}

/// One filter row, e.g. 地区 with 全部 / 日本 / 美国 / 其他.
public struct PGCIndexFilter: Sendable, Hashable, Identifiable {
    public var id: String { field }
    /// Query key: "area", "style_id", "year", "season_month", "is_finish", "season_status", …
    public let field: String
    /// "地区".
    public let name: String
    /// The first option is "全部" (value "-1").
    public let options: [PGCIndexOption]
    public init(field: String, name: String, options: [PGCIndexOption]) { self.field = field; self.name = name; self.options = options }
}

public struct PGCIndexOption: Sendable, Hashable, Identifiable {
    public var id: String { value }
    /// Sent as is: "-1", "2", "1,6,7", "[2026,2027)".
    public let value: String
    public let name: String
    public init(value: String, name: String) { self.value = value; self.name = name }
}

/// A sort order, e.g. 追番人数 ("3"), 更新时间 ("0"), 最高评分 ("4"), 播放数量 ("2"), 开播时间 ("5").
public struct PGCIndexOrder: Sendable, Hashable, Identifiable {
    public var id: String { field }
    public let field: String
    public let name: String
    /// False when only descending is offered (最高评分).
    public let allowsAscending: Bool
    public init(field: String, name: String, allowsAscending: Bool) { self.field = field; self.name = name; self.allowsAscending = allowsAscending }
}

public struct PGCIndexPage: Sendable {
    public let cards: [PGCSeasonCard]
    public let total: Int
    public let nextPage: Int?
    public init(cards: [PGCSeasonCard], total: Int, nextPage: Int?) { self.cards = cards; self.total = total; self.nextPage = nextPage }
}

/// `pgc/season/index/condition?type=1`.
struct PGCIndexConditionDTO: Decodable {
    struct Filter: Decodable {
        struct Value: Decodable { let keyword: FlexText?; let name: String? }
        let field: String?
        let name: String?
        let values: LossyArray<Value>?
    }
    struct Order: Decodable { let field: FlexText?; let name: String?; let sort: FlexText? }
    let filter: LossyArray<Filter>?
    let order: LossyArray<Order>?

    var filters: PGCIndexFilters {
        let filters: [PGCIndexFilter] = (filter?.elements ?? []).compactMap { f in
            guard let field = f.field, let name = f.name else { return nil }
            let options: [PGCIndexOption] = (f.values?.elements ?? []).compactMap { v in
                guard let value = v.keyword?.value, let n = v.name else { return nil }
                return PGCIndexOption(value: value, name: n)
            }
            return PGCIndexFilter(field: field, name: name, options: options)
        }
        let orders: [PGCIndexOrder] = (order?.elements ?? []).compactMap { o in
            guard let field = o.field?.value, let name = o.name else { return nil }
            return PGCIndexOrder(field: field, name: name,
                                 allowsAscending: (o.sort?.value ?? "").split(separator: ",").contains("1"))
        }
        return PGCIndexFilters(filters: filters, orders: orders)
    }
}

/// `pgc/season/index/result`.
struct PGCIndexResultDTO: Decodable {
    struct Item: Decodable {
        struct FirstEp: Decodable { let ep_id: FlexInt? }
        let season_id: FlexInt?
        let season_type: FlexInt?
        let title: String?
        let subTitle: String?
        let cover: String?
        let badge: String?
        let badge_info: PGCBadgeInfo?
        let index_show: String?
        let score: FlexText?
        let order: FlexText?
        let first_ep: FirstEp?
    }
    let has_next: FlexBool?
    let total: FlexInt?
    let list: LossyArray<Item>?

    func page(requested pn: Int) -> PGCIndexPage {
        let items = list?.elements ?? []
        let cards: [PGCSeasonCard] = items.compactMap { i in
            guard let id = i.season_id?.value, let title = i.title else { return nil }
            return PGCSeasonCard(seasonID: id, title: title, cover: BiliFormat.imageURL(i.cover),
                                 badge: PGCDecode.badge(i.badge_info, fallback: i.badge),
                                 subtitle: PGCDecode.nonEmpty(i.subTitle), progressText: PGCDecode.nonEmpty(i.index_show),
                                 rating: PGCDecode.rating(i.score?.value), statText: PGCDecode.nonEmpty(i.order?.value),
                                 episodeID: i.first_ep?.ep_id?.value, seasonType: i.season_type?.value)
        }
        let more = (has_next?.value ?? false) && !items.isEmpty
        return PGCIndexPage(cards: cards, total: total?.value ?? cards.count, nextPage: more ? pn + 1 : nil)
    }
}

// MARK: - Requests

extension BiliClient {
    /// Featured banners of a channel page.
    public func pgcBanners(_ channel: PGCChannel) async throws -> [PGCBanner] {
        let page: PGCChannelPage
        switch channel {
        case .anime, .guochuang:
            // The site sends this experiment key for 番剧/国创; without it the page has no banner module.
            page = try await get(PGCChannelPage.self, "https://api.bilibili.com/pgc/page/web/v3", query: [
                "name": channel.pageName, "abtest_key": "ogv_channel_page_26_9", "abtest_result": "1",
            ])
        case .movie, .tv, .documentary, .variety:
            page = try await get(PGCChannelPage.self, "https://api.bilibili.com/pgc/page/web/v2",
                                 query: ["name": channel.pageName])
        }
        return page.banners
    }

    /// The channel's hot ranking: top 100 over the last three days, best first.
    public func pgcRanking(_ channel: PGCChannel) async throws -> [PGCSeasonCard] {
        try await get(PGCRankList.self, "https://api.bilibili.com/pgc/season/rank/web/list", query: [
            "season_type": String(channel.rawValue), "day": "3",
        ]).cards(seasonType: channel.rawValue)
    }

    /// Recommended seasons of a channel. Start with cursor 0, then pass the page's `nextCursor`.
    public func pgcRecommended(_ channel: PGCChannel, cursor: Int = 0) async throws -> PGCFeedPage {
        switch channel {
        case .anime, .guochuang:
            try await get(PGCFeed.self, "https://api.bilibili.com/pgc/page/web/v3/feed", query: [
                "name": channel.pageName, "coursor": String(cursor),
            ]).page
        case .movie, .tv, .documentary, .variety:
            try await get(PGCFeed.self, "https://api.bilibili.com/pgc/page/web/feed", query: [
                "name": channel.pageName, "coursor": String(cursor), "new_cursor_status": "true",
            ]).page
        }
    }

    /// New-episode timetable from six days ago to six days ahead (see ``PGCChannel/hasTimeline``).
    public func pgcTimeline(_ channel: PGCChannel) async throws -> [PGCTimelineDay] {
        try await get(LossyArray<PGCTimelineDTO>.self, "https://api.bilibili.com/pgc/web/timeline", query: [
            "types": String(channel.rawValue), "before": "6", "after": "6",
        ]).elements.compactMap(\.day)
    }

    /// The filters and sort orders of a channel's index.
    public func pgcIndexFilters(_ channel: PGCChannel) async throws -> PGCIndexFilters {
        try await get(PGCIndexConditionDTO.self, "https://api.bilibili.com/pgc/season/index/condition", query: [
            "season_type": String(channel.rawValue), "type": "1",
        ]).filters
    }

    /// One page of a channel's index. `order` is a ``PGCIndexOrder/field``; `filters` maps
    /// ``PGCIndexFilter/field`` to a chosen ``PGCIndexOption/value`` (leave a filter out for 全部).
    public func pgcIndex(_ channel: PGCChannel, order: String, ascending: Bool = false, filters: [String: String] = [:],
                         page: Int = 1, pageSize: Int = 20) async throws -> PGCIndexPage {
        var q = filters
        q.merge([
            "season_type": String(channel.rawValue), "st": String(channel.rawValue), "type": "1",
            "order": order, "sort": ascending ? "1" : "0", "page": String(page), "pagesize": String(pageSize),
        ]) { _, fixed in fixed }
        return try await get(PGCIndexResultDTO.self, "https://api.bilibili.com/pgc/season/index/result", query: q)
            .page(requested: page)
    }
}
