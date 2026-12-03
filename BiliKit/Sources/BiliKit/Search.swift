import Foundation

// Search (搜索): results by type, the combined first page, suggestions while typing and trending
// words. Endpoints and parameters are the ones search.bilibili.com calls; see docs/api/discovery.md.

// MARK: - Options

/// Sort orders of video search, as offered on search.bilibili.com.
public enum VideoSearchOrder: String, Sendable, CaseIterable, Identifiable {
    case relevance = "totalrank"
    case views = "click"
    case newest = "pubdate"
    case danmaku = "dm"
    case favorites = "stow"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .relevance: "综合排序"
        case .views: "最多播放"
        case .newest: "最新发布"
        case .danmaku: "最多弹幕"
        case .favorites: "最多收藏"
        }
    }
}

/// Duration filter of video search.
public enum VideoSearchDuration: Int, Sendable, CaseIterable, Identifiable {
    case all = 0
    case under10 = 1
    case from10To30 = 2
    case from30To60 = 3
    case over60 = 4

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .all: "全部时长"
        case .under10: "10分钟以下"
        case .from10To30: "10-30分钟"
        case .from30To60: "30-60分钟"
        case .over60: "60分钟以上"
        }
    }
}

/// Result types in the site's tab order (after 综合). Keys of ``SearchOverview/counts``.
public enum SearchType: String, Sendable, CaseIterable, Identifiable {
    case video
    case bangumi = "media_bangumi"
    case film = "media_ft"
    case liveRoom = "live_room"
    case user = "bili_user"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .video: "视频"
        case .bangumi: "番剧"
        case .film: "影视"
        case .liveRoom: "直播"
        case .user: "用户"
        }
    }
}

// MARK: - Models

/// A season found by search: 番剧 and 国创 (``BiliClient/searchBangumi(_:page:)``) or 电影, 电视剧,
/// 纪录片 and 综艺 (``BiliClient/searchFilms(_:page:)``).
public struct SeasonResult: Sendable, Hashable, Identifiable {
    public let seasonID: Int
    public let mediaID: Int
    /// Highlight markup removed.
    public let title: String
    /// Vertical poster.
    public let cover: URL?
    /// "中国大陆".
    public let areas: String
    /// "小说改/玄幻/热血".
    public let styles: String
    /// 0–10; nil while too few users have rated it.
    public let score: Double?
    /// "全12话", "更新至第202话".
    public let episodesText: String
    /// "番剧", "国创", "电影", "纪录片"…
    public let typeName: String
    /// First badge, e.g. "出品", "独家", "会员专享".
    public let badge: String?
    public var id: Int { seasonID }

    public init(seasonID: Int, mediaID: Int, title: String, cover: URL?, areas: String, styles: String, score: Double?,
                episodesText: String, typeName: String, badge: String?) {
        self.seasonID = seasonID; self.mediaID = mediaID; self.title = title; self.cover = cover; self.areas = areas
        self.styles = styles; self.score = score; self.episodesText = episodesText; self.typeName = typeName; self.badge = badge
    }
}

/// A live room, as search results and the dynamic feed show it.
public struct LiveRoomCard: Sendable, Hashable, Identifiable {
    public let roomID: Int
    /// Highlight markup removed.
    public let title: String
    public let cover: URL?
    public let streamerName: String
    public let streamerMID: Int
    public let streamerFace: URL?
    /// "1029人看过" when the service gives it, else the room's popularity ("1.4万"). nil when unknown.
    public let viewersText: String?
    /// Live area, e.g. "原神", "单机游戏"; nil when unknown.
    public let area: String?
    public let isLive: Bool
    public var id: Int { roomID }

    public init(roomID: Int, title: String, cover: URL?, streamerName: String, streamerMID: Int, streamerFace: URL?,
                viewersText: String?, area: String?, isLive: Bool) {
        self.roomID = roomID; self.title = title; self.cover = cover; self.streamerName = streamerName
        self.streamerMID = streamerMID; self.streamerFace = streamerFace; self.viewersText = viewersText
        self.area = area; self.isLive = isLive
    }
}

public struct SeasonSearchPage: Sendable {
    public let seasons: [SeasonResult]
    public let page: Int
    public let numPages: Int
    public init(seasons: [SeasonResult], page: Int, numPages: Int) { self.seasons = seasons; self.page = page; self.numPages = numPages }
}

public struct LiveSearchPage: Sendable {
    public let rooms: [LiveRoomCard]
    public let page: Int
    public let numPages: Int
    public init(rooms: [LiveRoomCard], page: Int, numPages: Int) { self.rooms = rooms; self.page = page; self.numPages = numPages }
}

/// The 综合 tab: the first page of each result type in one request.
public struct SearchOverview: Sendable {
    /// Page 1 of the videos; continue with ``BiliClient/searchVideos(_:order:duration:page:)`` at page 2.
    public let videos: SearchPage
    public let bangumi: [SeasonResult]
    public let films: [SeasonResult]
    public let users: [UserResult]
    /// Live rooms the combined page mixes into its video results (often none).
    public let liveRooms: [LiveRoomCard]
    /// Hits per type for the tab titles (the service caps them at 1000).
    public let counts: [SearchType: Int]

    public init(videos: SearchPage, bangumi: [SeasonResult], films: [SeasonResult], users: [UserResult],
                liveRooms: [LiveRoomCard], counts: [SearchType: Int]) {
        self.videos = videos; self.bangumi = bangumi; self.films = films; self.users = users
        self.liveRooms = liveRooms; self.counts = counts
    }
}

/// One trending search word (热搜).
public struct TrendingSearch: Sendable, Hashable, Identifiable {
    /// What to search for.
    public let keyword: String
    /// What to show; sometimes longer than `keyword`.
    public let title: String
    /// 1-based rank; nil for entries pinned above the ranking.
    public let rank: Int?
    /// The badge image the site shows after the word (热, 新, 首发, a live icon…); nil for none.
    public let markIcon: URL?
    public var id: String { keyword }

    public init(keyword: String, title: String, rank: Int?, markIcon: URL?) {
        self.keyword = keyword; self.title = title; self.rank = rank; self.markIcon = markIcon
    }
}

// MARK: - Lenient decoding shared by the discovery files

/// JSON helpers for the discovery endpoints (search, popular, zones, dynamics), whose payloads mix
/// numbers and strings and change shape between endpoints.
enum Lenient {
    /// Decodes to nil instead of throwing, so one malformed list item cannot fail a whole page.
    struct Item<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    /// A string that may arrive as a number (ids, offsets, baselines).
    struct Text: Decodable, Sendable {
        let value: String?
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) { value = s }
            else if let i = try? c.decode(Int.self) { value = String(i) }
            else { value = nil }
        }
    }

    /// A number that may arrive as an integer, a float or a string.
    struct Number: Decodable, Sendable {
        let value: Double?
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let d = try? c.decode(Double.self) { value = d }
            else if let s = try? c.decode(String.self) { value = Double(s) }
            else { value = nil }
        }
    }

    /// A flag sent as `true`/`false` or `1`/`0`.
    struct Flag: Decodable, Sendable {
        let value: Bool?
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let b = try? c.decode(Bool.self) { value = b }
            else if let i = try? c.decode(Int.self) { value = i != 0 }
            else { value = nil }
        }
    }

    /// nil for nil, empty and blank strings.
    static func text(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    /// Unix seconds → Date; nil for missing or zero.
    static func date(_ seconds: FlexInt?) -> Date? {
        seconds?.value.flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }
    }
}

// MARK: - DTOs

/// `x/web-interface/wbi/search/type` pages: `result` is missing when nothing matched.
struct SearchTypeResult<Item: Decodable>: Decodable {
    let page: FlexInt?
    let numPages: FlexInt?
    let result: [Lenient.Item<Item>]?

    var items: [Item] { (result ?? []).compactMap(\.value) }
}

struct SearchVideoItem: Decodable {
    let type: String?
    let bvid: String?
    let title: String?
    let pic: String?
    let author: String?
    let mid: FlexInt?
    let upic: String?
    let play: FlexInt?
    /// "11:19"; minutes may exceed 59.
    let duration: String?
    let pubdate: FlexInt?

    var card: VideoCard? {
        guard (type ?? "video") == "video", let bv = bvid, !bv.isEmpty, let title else { return nil }
        let parts = (duration ?? "").split(separator: ":").compactMap { Int($0) }
        let seconds = parts.isEmpty ? nil : parts.reduce(0) { $0 * 60 + $1 }
        return VideoCard(bvid: bv, title: BiliFormat.stripHTML(title), cover: BiliFormat.imageURL(pic),
                         ownerName: author ?? "", ownerMID: mid?.value ?? 0, ownerFace: BiliFormat.imageURL(upic),
                         durationText: seconds.map(BiliFormat.duration), durationSeconds: seconds,
                         viewsText: play?.value.map(BiliFormat.count), published: Lenient.date(pubdate))
    }
}

struct SearchSeasonItem: Decodable {
    struct Score: Decodable { let score: Lenient.Number?; let user_count: FlexInt? }
    struct Badge: Decodable { let text: String? }
    let media_id: FlexInt?
    let season_id: FlexInt?
    let title: String?
    let cover: String?
    let areas: String?
    let styles: String?
    let media_score: Score?
    let index_show: String?
    let season_type_name: String?
    let badges: [Lenient.Item<Badge>]?

    var result: SeasonResult? {
        guard let id = season_id?.value, id > 0, let title else { return nil }
        let score = media_score?.score?.value
        return SeasonResult(seasonID: id, mediaID: media_id?.value ?? 0, title: BiliFormat.stripHTML(title),
                            cover: BiliFormat.imageURL(cover), areas: areas ?? "", styles: styles ?? "",
                            score: (score ?? 0) > 0 && (media_score?.user_count?.value ?? 0) > 0 ? score : nil,
                            episodesText: index_show ?? "", typeName: season_type_name ?? "",
                            badge: badges?.lazy.compactMap { Lenient.text($0.value?.text) }.first)
    }
}

struct SearchLiveRoomItem: Decodable {
    struct Watched: Decodable {
        let isOn: Lenient.Flag?
        let text_large: String?
        enum CodingKeys: String, CodingKey { case isOn = "switch", text_large }
    }
    /// "live_room"; the combined page mixes rooms into its video group.
    let type: String?
    let roomid: FlexInt?
    let title: String?
    let uname: String?
    let uid: FlexInt?
    let uface: String?
    /// The cover the streamer set; `cover` is a key frame.
    let user_cover: String?
    let cover: String?
    let online: FlexInt?
    let cate_name: String?
    let live_status: FlexInt?
    let watched_show: Watched?

    var card: LiveRoomCard? {
        guard (type ?? "live_room") == "live_room", let id = roomid?.value, id > 0 else { return nil }
        let watched = watched_show?.isOn?.value == true ? Lenient.text(watched_show?.text_large) : nil
        return LiveRoomCard(roomID: id, title: BiliFormat.stripHTML(title ?? ""),
                            cover: BiliFormat.imageURL(Lenient.text(user_cover) ?? cover),
                            streamerName: BiliFormat.stripHTML(uname ?? ""), streamerMID: uid?.value ?? 0,
                            streamerFace: BiliFormat.imageURL(uface),
                            viewersText: watched ?? online?.value.map(BiliFormat.count),
                            area: Lenient.text(cate_name).map(BiliFormat.stripHTML), isLive: live_status?.value == 1)
    }
}

extension UserSearchResult.Item {
    var userResult: UserResult? {
        guard let mid, let uname else { return nil }
        return UserResult(mid: mid, name: BiliFormat.stripHTML(uname), face: BiliFormat.imageURL(upic),
                          sign: usign ?? "", fans: fans ?? 0, videos: videos ?? 0)
    }
}

/// `x/web-interface/wbi/search/all/v2`: `result` is a list of `{result_type, data}` groups.
struct SearchAllResult: Decodable {
    struct Group: Decodable {
        var videos: [SearchVideoItem] = []
        var seasons: [SearchSeasonItem] = []
        var users: [UserSearchResult.Item] = []
        var rooms: [SearchLiveRoomItem] = []
        var type: String?

        enum CodingKeys: String, CodingKey { case result_type, data }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = try? c.decode(String.self, forKey: .result_type)
            func list<T: Decodable>(_: T.Type) -> [T] {
                ((try? c.decode([Lenient.Item<T>].self, forKey: .data)) ?? []).compactMap(\.value)
            }
            switch type {
            case "video":
                videos = list(SearchVideoItem.self)
                rooms = list(SearchLiveRoomItem.self)
            case "media_bangumi", "media_ft": seasons = list(SearchSeasonItem.self)
            case "bili_user": users = list(UserSearchResult.Item.self)
            case "live_room": rooms = list(SearchLiveRoomItem.self)
            default: break
            }
        }
    }

    let numPages: FlexInt?
    let result: [Lenient.Item<Group>]?
    let top_tlist: [String: FlexInt]?

    var overview: SearchOverview {
        let groups = (result ?? []).compactMap(\.value)
        func seasons(_ type: String) -> [SeasonResult] {
            groups.filter { $0.type == type }.flatMap(\.seasons).compactMap(\.result)
        }
        let videos = groups.flatMap(\.videos).compactMap(\.card)
        var counts: [SearchType: Int] = [:]
        for type in SearchType.allCases {
            if let n = top_tlist?[type.rawValue]?.value { counts[type] = n }
        }
        let videoPage = SearchPage(cards: videos, page: 1, numPages: numPages?.value ?? (videos.isEmpty ? 0 : 1))
        return SearchOverview(videos: videoPage, bangumi: seasons("media_bangumi"), films: seasons("media_ft"),
                              users: groups.flatMap(\.users).compactMap(\.userResult),
                              liveRooms: groups.flatMap(\.rooms).compactMap(\.card), counts: counts)
    }
}

/// `x/web-interface/suggest`.
struct SuggestResult: Decodable {
    struct Result: Decodable {
        struct Tag: Decodable { let value: String? }
        let tag: [Lenient.Item<Tag>]?
    }
    /// An object normally; tolerate other shapes when there is nothing to suggest.
    let result: Lenient.Item<Result>?

    var terms: [String] { (result?.value?.tag ?? []).compactMap { Lenient.text($0.value?.value) } }
}

/// `x/web-interface/wbi/search/square`.
struct TrendingResult: Decodable {
    struct Trending: Decodable {
        struct Word: Decodable { let keyword: String?; let show_name: String?; let icon: String? }
        let list: [Lenient.Item<Word>]?
        let top_list: [Lenient.Item<Word>]?
    }
    let trending: Trending?

    var words: [TrendingSearch] {
        func make(_ w: Trending.Word, rank: Int?) -> TrendingSearch? {
            guard let keyword = Lenient.text(w.keyword) else { return nil }
            return TrendingSearch(keyword: keyword, title: Lenient.text(w.show_name) ?? keyword, rank: rank,
                                  markIcon: BiliFormat.imageURL(w.icon))
        }
        let pinned = (trending?.top_list ?? []).compactMap(\.value).compactMap { make($0, rank: nil) }
        let ranked = (trending?.list ?? []).compactMap(\.value).enumerated().compactMap { make($1, rank: $0 + 1) }
        return pinned + ranked
    }
}

// MARK: - Requests

extension BiliClient {
    private func searchByType<Item: Decodable>(_ type: String, _ keyword: String, page: Int,
                                                extra: [String: String] = [:]) async throws -> SearchTypeResult<Item> {
        try await ensureBuvid()
        let query = ["search_type": type, "keyword": keyword, "page": String(page), "web_location": "1430654"]
            .merging(extra) { $1 }
        return try await getSigned(SearchTypeResult<Item>.self,
                                   "https://api.bilibili.com/x/web-interface/wbi/search/type", query: query)
    }

    /// Video search with the site's sort orders and duration filter, 20 per page.
    public func searchVideos(_ keyword: String, order: VideoSearchOrder, duration: VideoSearchDuration = .all,
                             page: Int = 1) async throws -> SearchPage {
        let r: SearchTypeResult<SearchVideoItem> = try await searchByType(
            "video", keyword, page: page, extra: ["order": order.rawValue, "duration": String(duration.rawValue)])
        return SearchPage(cards: r.items.compactMap(\.card), page: r.page?.value ?? page, numPages: r.numPages?.value ?? 0)
    }

    /// 番剧 and 国创 seasons. Results depend on the network's region: licensed titles are hidden abroad.
    public func searchBangumi(_ keyword: String, page: Int = 1) async throws -> SeasonSearchPage {
        try await searchSeasons("media_bangumi", keyword, page: page)
    }

    /// 影视: films, TV series, documentaries and variety shows. Region-dependent like ``searchBangumi(_:page:)``.
    public func searchFilms(_ keyword: String, page: Int = 1) async throws -> SeasonSearchPage {
        try await searchSeasons("media_ft", keyword, page: page)
    }

    private func searchSeasons(_ type: String, _ keyword: String, page: Int) async throws -> SeasonSearchPage {
        let r: SearchTypeResult<SearchSeasonItem> = try await searchByType(type, keyword, page: page)
        return SeasonSearchPage(seasons: r.items.compactMap(\.result), page: r.page?.value ?? page,
                                numPages: r.numPages?.value ?? 0)
    }

    /// Live rooms, most popular first, 40 per page.
    public func searchLiveRooms(_ keyword: String, page: Int = 1) async throws -> LiveSearchPage {
        let r: SearchTypeResult<SearchLiveRoomItem> = try await searchByType("live_room", keyword, page: page,
                                                                             extra: ["order": "online"])
        return LiveSearchPage(rooms: r.items.compactMap(\.card), page: r.page?.value ?? page, numPages: r.numPages?.value ?? 0)
    }

    /// The 综合 tab: first page of videos plus the seasons, uploaders and rooms that match.
    public func searchAll(_ keyword: String) async throws -> SearchOverview {
        try await ensureBuvid()
        return try await getSigned(SearchAllResult.self, "https://api.bilibili.com/x/web-interface/wbi/search/all/v2",
                                   query: ["keyword": keyword, "page": "1", "web_location": "1430654"]).overview
    }

    /// Completions for what the user has typed so far (up to 10).
    public func searchSuggestions(_ term: String) async throws -> [String] {
        guard !term.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        try await ensureBuvid()
        return try await get(SuggestResult.self, "https://api.bilibili.com/x/web-interface/suggest",
                             query: ["term": term, "highlight": "0"]).terms
    }

    /// 热搜: pinned entries first, then the ranking.
    public func trendingSearches(limit: Int = 10) async throws -> [TrendingSearch] {
        try await ensureBuvid()
        return try await getSigned(TrendingResult.self, "https://api.bilibili.com/x/web-interface/wbi/search/square",
                                   query: ["limit": String(limit), "platform": "web"]).words
    }
}
