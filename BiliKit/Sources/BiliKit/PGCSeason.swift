import Foundation

// Season detail (`pgc/view/web/season`, by season, episode or media id) and related seasons.
// Anonymous GETs, checked 2026-12-02. The view also works for seasons that are region-locked
// here: their episodes carry `area_limit` and a 受限 badge.

/// Everything the season page shows.
public struct PGCSeason: Sendable, Identifiable {
    public var id: Int { seasonID }
    public let seasonID: Int
    public let mediaID: Int
    /// Bilibili `season_type`; see ``channel``.
    public let seasonType: Int
    public let title: String
    /// Original title (`jp_title`), when sent.
    public let originalTitle: String?
    /// Vertical poster.
    public let cover: URL?
    /// 16:9 artwork when the service has one; otherwise fall back to `cover` or an episode still.
    public let horizontalCover: URL?
    public let synopsis: String
    /// Score out of 10; nil while unrated.
    public let rating: Double?
    public let ratingCount: Int?
    public let stats: PGCSeasonStats
    /// When it started or starts: "2019年10月13日23:30", "11月05日11:00".
    public let publishText: String?
    /// Update state: "已完结, 全12话", "每周四11:00更新", "12月09日10:00上映".
    public let updateText: String?
    public let isFinished: Bool
    /// False for a season that is announced but not out yet (then `episodes` is empty).
    public let isStarted: Bool
    /// "日本", "中国大陆".
    public let areas: [String]
    /// "漫画改", "运动".
    public let styles: [String]
    /// Staff credits, one "role：name" per line.
    public let staff: String
    /// Cast, one "character：actor" per line.
    public let cast: String
    /// The main episodes (正片).
    public let episodes: [PGCEpisode]
    /// Extra sections: 预告花絮 (PV), SP, 幕后花絮, …
    public let sections: [PGCSection]
    /// Other seasons of the same series, this one included.
    public let siblings: [PGCSeasonCard]
    public let user: PGCUserStatus
    public let rights: PGCRights

    public init(seasonID: Int, mediaID: Int, seasonType: Int, title: String, originalTitle: String?, cover: URL?,
                horizontalCover: URL?, synopsis: String, rating: Double?, ratingCount: Int?, stats: PGCSeasonStats,
                publishText: String?, updateText: String?, isFinished: Bool, isStarted: Bool, areas: [String],
                styles: [String], staff: String, cast: String, episodes: [PGCEpisode], sections: [PGCSection],
                siblings: [PGCSeasonCard], user: PGCUserStatus, rights: PGCRights) {
        self.seasonID = seasonID; self.mediaID = mediaID; self.seasonType = seasonType; self.title = title
        self.originalTitle = originalTitle; self.cover = cover; self.horizontalCover = horizontalCover
        self.synopsis = synopsis; self.rating = rating; self.ratingCount = ratingCount; self.stats = stats
        self.publishText = publishText; self.updateText = updateText; self.isFinished = isFinished
        self.isStarted = isStarted; self.areas = areas; self.styles = styles; self.staff = staff; self.cast = cast
        self.episodes = episodes; self.sections = sections; self.siblings = siblings; self.user = user; self.rights = rights
    }

    public var channel: PGCChannel? { PGCChannel(rawValue: seasonType) }

    /// An episode of the main list or of a section.
    public func episode(id: Int) -> PGCEpisode? {
        episodes.first { $0.id == id } ?? sections.lazy.flatMap(\.episodes).first { $0.id == id }
    }

    /// Why the season as a whole can't be played yet: not started (coming soon), or every main
    /// episode is region-locked here. Per-episode refusals come from ``BiliClient/pgcPlayURL(episodeID:)``.
    public var unavailableReason: PGCPlaybackError? {
        if !isStarted { return .notYetPublished(releaseText: updateText ?? publishText) }
        if !episodes.isEmpty && episodes.allSatisfy(\.isRegionLimited) { return .regionLocked }
        return nil
    }
}

public struct PGCSeasonStats: Sendable, Hashable {
    public let views: Int
    public let danmakus: Int
    /// 追番 / 追剧 count.
    public let followers: Int
    public let coins: Int
    public let likes: Int
    public let replies: Int
    public let shares: Int
    /// "26万追番", "416.3万系列追剧".
    public let followText: String?

    public init(views: Int, danmakus: Int, followers: Int, coins: Int, likes: Int, replies: Int, shares: Int, followText: String?) {
        self.views = views; self.danmakus = danmakus; self.followers = followers; self.coins = coins
        self.likes = likes; self.replies = replies; self.shares = shares; self.followText = followText
    }
}

/// Rights flags of a season.
public struct PGCRights: Sendable, Hashable {
    /// Some main episodes refuse to play in the user's region (shown as 受限).
    public let regionLimited: Bool
    /// Users without the right membership or purchase get a preview (试看) instead.
    public let allowsPreview: Bool
    /// The season is 大会员 content.
    public let requiresMembership: Bool
    /// The season is sold (单片付费), e.g. a film at ¥6.
    public let isPaid: Bool
    /// "6.0" when sold.
    public let price: String?
    /// "大会员专享观看特权哦~".
    public let paymentTip: String?

    public init(regionLimited: Bool, allowsPreview: Bool, requiresMembership: Bool, isPaid: Bool, price: String?, paymentTip: String?) {
        self.regionLimited = regionLimited; self.allowsPreview = allowsPreview; self.requiresMembership = requiresMembership
        self.isPaid = isPaid; self.price = price; self.paymentTip = paymentTip
    }
}

/// What the logged-in user has done with the season. Anonymous answers leave everything false/nil.
public struct PGCUserStatus: Sendable, Hashable {
    public let isLoggedIn: Bool
    public let isFollowing: Bool
    public let followStatus: PGCFollowStatus?
    public let hasPaid: Bool
    /// Last watched episode (login only; unverified, not sent to anonymous users).
    public let lastEpisodeID: Int?
    /// Seconds into ``lastEpisodeID``.
    public let lastPosition: TimeInterval?

    public init(isLoggedIn: Bool, isFollowing: Bool, followStatus: PGCFollowStatus?, hasPaid: Bool,
                lastEpisodeID: Int?, lastPosition: TimeInterval?) {
        self.isLoggedIn = isLoggedIn; self.isFollowing = isFollowing; self.followStatus = followStatus
        self.hasPaid = hasPaid; self.lastEpisodeID = lastEpisodeID; self.lastPosition = lastPosition
    }
}

/// A named group of extra episodes.
public struct PGCSection: Sendable, Hashable, Identifiable {
    public let id: Int
    /// "预告花絮", "SP·总集篇", "幕后花絮".
    public let title: String
    public let episodes: [PGCEpisode]

    public init(id: Int, title: String, episodes: [PGCEpisode]) { self.id = id; self.title = title; self.episodes = episodes }
}

public struct PGCEpisode: Sendable, Hashable, Identifiable {
    /// ep_id: play it with `BiliPlayer.prepare(epID:)`.
    public let id: Int
    public let aid: Int
    public let bvid: String
    public let cid: Int
    /// Short title: "1", "7.5", "PV1", "原版".
    public let title: String
    /// "什么是光线"; empty when there is none.
    public let longTitle: String
    /// As the site shows it: "第1话 什么是光线".
    public let displayTitle: String
    /// 16:9 still.
    public let cover: URL?
    /// Seconds.
    public let duration: TimeInterval
    /// 会员, 预告, 付费, or 受限 when region-locked here.
    public let badge: PGCBadge?
    /// Raw `status`; see ``access``.
    public let status: Int
    /// The episode refuses to play in the user's region.
    public let isRegionLimited: Bool
    public let published: Date?
    /// Intro to skip, in seconds into the episode, when the service marks one.
    public let opening: ClosedRange<TimeInterval>?
    /// Outro to skip, in seconds.
    public let ending: ClosedRange<TimeInterval>?

    public var access: PGCAccess { PGCAccess(status: status) }

    public init(id: Int, aid: Int, bvid: String, cid: Int, title: String, longTitle: String, displayTitle: String,
                cover: URL?, duration: TimeInterval, badge: PGCBadge?, status: Int, isRegionLimited: Bool,
                published: Date?, opening: ClosedRange<TimeInterval>? = nil, ending: ClosedRange<TimeInterval>? = nil) {
        self.id = id; self.aid = aid; self.bvid = bvid; self.cid = cid; self.title = title; self.longTitle = longTitle
        self.displayTitle = displayTitle; self.cover = cover; self.duration = duration; self.badge = badge
        self.status = status; self.isRegionLimited = isRegionLimited; self.published = published
        self.opening = opening; self.ending = ending
    }
}

/// `pgc/view/web/season` `result`.
struct PGCSeasonDTO: Decodable {
    struct Named: Decodable { let name: String? }
    struct Rating: Decodable { let score: FlexText?; let count: FlexInt? }
    struct Stat: Decodable {
        let views: FlexInt?
        let danmakus: FlexInt?
        let favorites: FlexInt?
        let coins: FlexInt?
        let likes: FlexInt?
        let reply: FlexInt?
        let share: FlexInt?
        let follow_text: String?
    }
    struct Publish: Decodable { let is_finish: FlexBool?; let is_started: FlexBool?; let pub_time_show: String? }
    struct NewEp: Decodable { let desc: String? }
    struct Rights: Decodable { let is_preview: FlexBool? }
    struct Payment: Decodable { let price: FlexText?; let tip: String? }
    struct UserStatus: Decodable {
        struct Progress: Decodable { let last_ep_id: FlexInt?; let last_time: FlexInt? }
        let login: FlexBool?
        let follow: FlexBool?
        let follow_status: FlexInt?
        let pay: FlexBool?
        let progress: Progress?
    }
    struct Episode: Decodable {
        struct Rights: Decodable { let area_limit: FlexInt? }
        struct Skip: Decodable {
            struct Span: Decodable { let start: FlexInt?; let end: FlexInt? }
            let op: Span?
            let ed: Span?
        }
        let id: FlexInt?
        let ep_id: FlexInt?
        let aid: FlexInt?
        let bvid: String?
        let cid: FlexInt?
        let title: String?
        let long_title: String?
        let show_title: String?
        let cover: String?
        /// Milliseconds.
        let duration: FlexInt?
        let badge: String?
        let badge_info: PGCBadgeInfo?
        let status: FlexInt?
        let rights: Rights?
        let pub_time: FlexInt?
        let skip: Skip?
    }
    struct Section: Decodable {
        let id: FlexInt?
        let title: String?
        let episodes: LossyArray<Episode>?
    }
    struct Sibling: Decodable {
        struct NewEp: Decodable { let index_show: String? }
        struct IconFont: Decodable { let text: String? }
        let season_id: FlexInt?
        let season_title: String?
        let title: String?
        let season_type: FlexInt?
        let cover: String?
        let horizontal_cover_169: String?
        let horizontal_cover_1610: String?
        let badge: String?
        let badge_info: PGCBadgeInfo?
        let new_ep: NewEp?
        let icon_font: IconFont?

        var horizontalCover: URL? {
            BiliFormat.imageURL(PGCDecode.nonEmpty(horizontal_cover_169) ?? horizontal_cover_1610)
        }
    }

    let season_id: FlexInt?
    let media_id: FlexInt?
    let type: FlexInt?
    let title: String?
    let jp_title: String?
    let cover: String?
    let bkg_cover: String?
    let evaluate: String?
    let rating: Rating?
    let stat: Stat?
    let publish: Publish?
    let new_ep: NewEp?
    let areas: LossyArray<Named>?
    let styles: LossyArray<String>?
    let staff: String?
    let actors: String?
    let status: FlexInt?
    let rights: Rights?
    let payment: Payment?
    let user_status: UserStatus?
    let episodes: LossyArray<Episode>?
    let section: LossyArray<Section>?
    let seasons: LossyArray<Sibling>?

    func season() throws -> PGCSeason {
        guard let id = season_id?.value else { throw BiliError.invalidResponse }
        let episodes = (self.episodes?.elements ?? []).compactMap(\.episode)
        let sections: [PGCSection] = (section?.elements ?? []).compactMap { s in
            guard let sid = s.id?.value else { return nil }
            return PGCSection(id: sid, title: s.title ?? "", episodes: (s.episodes?.elements ?? []).compactMap(\.episode))
        }
        let siblingDTOs = seasons?.elements ?? []
        let siblings: [PGCSeasonCard] = siblingDTOs.compactMap { s in
            guard let sid = s.season_id?.value, let t = PGCDecode.nonEmpty(s.season_title) ?? s.title else { return nil }
            return PGCSeasonCard(seasonID: sid, title: t, cover: BiliFormat.imageURL(s.cover), horizontalCover: s.horizontalCover,
                                 badge: PGCDecode.badge(s.badge_info, fallback: s.badge),
                                 progressText: PGCDecode.nonEmpty(s.new_ep?.index_show),
                                 statText: PGCDecode.nonEmpty(s.icon_font?.text), seasonType: s.season_type?.value)
        }
        let price = PGCDecode.nonEmpty(payment?.price?.value).flatMap { (Double($0) ?? 0) > 0 ? $0 : nil }
        let user = user_status
        return PGCSeason(
            seasonID: id, mediaID: media_id?.value ?? 0, seasonType: type?.value ?? 0, title: title ?? "",
            originalTitle: PGCDecode.nonEmpty(jp_title), cover: BiliFormat.imageURL(cover),
            horizontalCover: siblingDTOs.first { $0.season_id?.value == id }?.horizontalCover ?? BiliFormat.imageURL(bkg_cover),
            synopsis: evaluate ?? "", rating: PGCDecode.rating(rating?.score?.value), ratingCount: rating?.count?.value,
            stats: PGCSeasonStats(views: stat?.views?.value ?? 0, danmakus: stat?.danmakus?.value ?? 0,
                                  followers: stat?.favorites?.value ?? 0, coins: stat?.coins?.value ?? 0,
                                  likes: stat?.likes?.value ?? 0, replies: stat?.reply?.value ?? 0,
                                  shares: stat?.share?.value ?? 0, followText: PGCDecode.nonEmpty(stat?.follow_text)),
            publishText: PGCDecode.nonEmpty(publish?.pub_time_show), updateText: PGCDecode.nonEmpty(new_ep?.desc),
            isFinished: publish?.is_finish?.value ?? false, isStarted: publish?.is_started?.value ?? true,
            areas: (areas?.elements ?? []).compactMap { PGCDecode.nonEmpty($0.name) },
            styles: (styles?.elements ?? []).filter { !$0.isEmpty },
            staff: staff ?? "", cast: actors ?? "", episodes: episodes, sections: sections, siblings: siblings,
            user: PGCUserStatus(isLoggedIn: user?.login?.value ?? false, isFollowing: user?.follow?.value ?? false,
                                followStatus: user?.follow_status?.value.flatMap(PGCFollowStatus.init(rawValue:)),
                                hasPaid: user?.pay?.value ?? false,
                                lastEpisodeID: user?.progress?.last_ep_id?.value.flatMap { $0 > 0 ? $0 : nil },
                                lastPosition: user?.progress?.last_time?.value.map { TimeInterval($0) }),
            rights: PGCRights(regionLimited: episodes.contains(where: \.isRegionLimited),
                              allowsPreview: rights?.is_preview?.value ?? false,
                              requiresMembership: PGCAccess(status: status?.value ?? 0) == .membership,
                              isPaid: price != nil, price: price, paymentTip: PGCDecode.nonEmpty(payment?.tip)))
    }
}

extension PGCSeasonDTO.Episode {
    var episode: PGCEpisode? {
        guard let id = (ep_id ?? self.id)?.value, id > 0 else { return nil }
        let short = title ?? "", long = long_title ?? ""
        let display = PGCDecode.nonEmpty(show_title) ?? [short, long].filter { !$0.isEmpty }.joined(separator: " ")
        return PGCEpisode(id: id, aid: aid?.value ?? 0, bvid: bvid ?? "", cid: cid?.value ?? 0, title: short, longTitle: long,
                          displayTitle: display, cover: BiliFormat.imageURL(cover),
                          duration: TimeInterval(duration?.value ?? 0) / 1000,
                          badge: PGCDecode.badge(badge_info, fallback: badge), status: status?.value ?? 0,
                          isRegionLimited: (rights?.area_limit?.value ?? 0) != 0, published: PGCDecode.date(pub_time?.value),
                          opening: skip?.op?.seconds, ending: skip?.ed?.seconds)
    }
}

extension PGCSeasonDTO.Episode.Skip.Span {
    /// `{start:0,end:0}` means "not marked".
    var seconds: ClosedRange<TimeInterval>? {
        guard let s = start?.value, let e = end?.value, e > s else { return nil }
        return TimeInterval(s)...TimeInterval(e)
    }
}

/// `pgc/review/user` `result`: only used to turn a media id into a season id.
struct PGCReviewUser: Decodable {
    struct Media: Decodable { let season_id: FlexInt? }
    let media: Media?
}

/// `pgc/season/web/related/recommend` `data`.
struct PGCRelatedDTO: Decodable {
    struct Item: Decodable {
        struct NewEp: Decodable { let index_show: String? }
        struct IconFont: Decodable { let text: String? }
        let season_id: FlexInt?
        let season_type: FlexInt?
        let title: String?
        let subtitle: String?
        let cover: String?
        let badge: String?
        let badge_info: PGCBadgeInfo?
        let new_ep: NewEp?
        let icon_font: IconFont?
    }
    let season: LossyArray<Item>?

    var cards: [PGCSeasonCard] {
        (season?.elements ?? []).compactMap { i in
            guard let id = i.season_id?.value, let title = i.title else { return nil }
            return PGCSeasonCard(seasonID: id, title: title, cover: BiliFormat.imageURL(i.cover),
                                 badge: PGCDecode.badge(i.badge_info, fallback: i.badge), subtitle: PGCDecode.nonEmpty(i.subtitle),
                                 progressText: PGCDecode.nonEmpty(i.new_ep?.index_show),
                                 statText: PGCDecode.nonEmpty(i.icon_font?.text), seasonType: i.season_type?.value)
        }
    }
}

extension BiliClient {
    public func pgcSeason(seasonID: Int) async throws -> PGCSeason {
        try await get(PGCSeasonDTO.self, "https://api.bilibili.com/pgc/view/web/season",
                      query: ["season_id": String(seasonID)]).season()
    }

    /// The season an episode belongs to (find the episode with ``PGCSeason/episode(id:)``).
    public func pgcSeason(episodeID: Int) async throws -> PGCSeason {
        try await get(PGCSeasonDTO.self, "https://api.bilibili.com/pgc/view/web/season",
                      query: ["ep_id": String(episodeID)]).season()
    }

    /// By media id (the `md…` of `bangumi/media` links): two requests.
    public func pgcSeason(mediaID: Int) async throws -> PGCSeason {
        try await pgcSeason(seasonID: pgcSeasonID(mediaID: mediaID))
    }

    /// `pgc/review/user`: media id → season id.
    func pgcSeasonID(mediaID: Int) async throws -> Int {
        let r = try await get(PGCReviewUser.self, "https://api.bilibili.com/pgc/review/user", query: ["media_id": String(mediaID)])
        guard let id = r.media?.season_id?.value else { throw BiliError.emptyPayload }
        return id
    }

    /// Seasons recommended next to this one ("相关推荐").
    public func pgcRelated(seasonID: Int) async throws -> [PGCSeasonCard] {
        try await get(PGCRelatedDTO.self, "https://api.bilibili.com/pgc/season/web/related/recommend",
                      query: ["season_id": String(seasonID)]).cards
    }
}
