import Foundation

/// One video as shown in a grid (home feed, dynamics, search, history), normalised across the
/// differently shaped endpoints.
public struct VideoCard: Sendable, Hashable, Identifiable {
    public var id: String { bvid }
    public let bvid: String
    public let title: String
    /// https URL of the cover, without a size suffix (see ``coverURL(width:height:)``).
    public let cover: URL?
    public let ownerName: String
    public let ownerMID: Int
    public let ownerFace: URL?
    /// "12:34" / "1:02:03".
    public let durationText: String?
    public let durationSeconds: Int?
    /// "1.2万" style, already formatted.
    public let viewsText: String?
    public let published: Date?
    /// History only: seconds watched; `nil` elsewhere, `-1` = finished.
    public let progress: Int?
    /// History only: which part (1-based) was last watched.
    public let page: Int?

    public init(bvid: String, title: String, cover: URL?, ownerName: String, ownerMID: Int, ownerFace: URL? = nil,
                durationText: String?, durationSeconds: Int? = nil, viewsText: String?, published: Date?, progress: Int? = nil, page: Int? = nil) {
        self.bvid = bvid; self.title = title; self.cover = cover; self.ownerName = ownerName; self.ownerMID = ownerMID
        self.ownerFace = ownerFace; self.durationText = durationText; self.durationSeconds = durationSeconds; self.viewsText = viewsText
        self.published = published; self.progress = progress; self.page = page
    }

    /// Bilibili's image service resizes on the fly: `…jpg@672w_378h_1c.webp`.
    public func coverURL(width: Int, height: Int) -> URL? {
        cover.flatMap { URL(string: "\($0.absoluteString)@\(width)w_\(height)h_1c.webp") }
    }
}

/// Formatting helpers shared by the feed decoders.
public enum BiliFormat {
    /// "//i0.hdslb.com/…" or "http://…" → https URL.
    public static func imageURL(_ raw: String?) -> URL? {
        guard var s = raw?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        if s.hasPrefix("//") { s = "https:" + s }
        if s.hasPrefix("http://") { s = "https://" + s.dropFirst(7) }
        return URL(string: s)
    }

    /// 754 → "12:34", 3723 → "1:02:03".
    public static func duration(_ seconds: Int) -> String {
        let h = seconds / 3600, m = seconds % 3600 / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// 12345 → "1.2万", 123456789 → "1.2亿".
    public static func count(_ n: Int) -> String {
        if n >= 100_000_000 { return trimmed(Double(n) / 100_000_000) + "亿" }
        if n >= 10_000 { return trimmed(Double(n) / 10_000) + "万" }
        return String(n)
    }

    /// A count the site wrote itself, with ten thousand 万 or more said in 亿, as `count` says it:
    /// "35579.8万人看过" → "3.6亿人看过". Anything else comes back as it was.
    public static func siteCount(_ text: String) -> String {
        guard let match = text.firstMatch(of: /^(\d+(?:\.\d+)?)万/), let wan = Double(match.1), wan >= 10_000 else { return text }
        return count(Int((wan * 10_000).rounded())) + text[match.range.upperBound...]
    }

    private static func trimmed(_ v: Double) -> String {
        let s = String(format: "%.1f", v)
        return s.hasSuffix(".0") ? String(s.dropLast(2)) : s
    }

    /// Search titles come as HTML: `<em class="keyword">4K</em> &amp; …`.
    public static func stripHTML(_ s: String) -> String {
        var out = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (k, v) in ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&nbsp;": " "] {
            out = out.replacingOccurrences(of: k, with: v)
        }
        return out
    }
}

/// Lenient Int: some endpoints send numbers as strings (aid in dynamics), or omit them.
struct FlexInt: Decodable, Sendable {
    let value: Int?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let i = try? c.decode(Int.self) { value = i }
        else if let s = try? c.decode(String.self) { value = Int(s) }
        else { value = nil }
    }
}

// MARK: - Home recommendations

/// `x/web-interface/wbi/index/top/feed/rcmd`.
struct RcmdFeed: Decodable {
    struct Item: Decodable {
        struct Owner: Decodable { let mid: Int?; let name: String?; let face: String? }
        struct Stat: Decodable { let view: Int? }
        let bvid: String?
        let goto: String?
        let title: String?
        let pic: String?
        let duration: Int?
        let pubdate: Int?
        let owner: Owner?
        let stat: Stat?
    }
    let item: [Item]?

    var cards: [VideoCard] {
        (item ?? []).compactMap { i in
            // Skip ads, live rooms, bangumi: only plain videos have a bvid and goto "av".
            guard i.goto == "av", let bv = i.bvid, !bv.isEmpty, let title = i.title else { return nil }
            return VideoCard(bvid: bv, title: title, cover: BiliFormat.imageURL(i.pic),
                             ownerName: i.owner?.name ?? "", ownerMID: i.owner?.mid ?? 0,
                             ownerFace: BiliFormat.imageURL(i.owner?.face),
                             durationText: i.duration.map(BiliFormat.duration), durationSeconds: i.duration,
                             viewsText: i.stat?.view.map(BiliFormat.count),
                             published: i.pubdate.map { Date(timeIntervalSince1970: TimeInterval($0)) })
        }
    }
}

// MARK: - Followed uploaders' videos

/// One page of `x/polymer/web-dynamic/v1/feed/all?type=video`.
public struct DynamicPage: Sendable {
    public let cards: [VideoCard]
    /// Pass back as `offset` for the next page; `nil` when there is no more.
    public let nextOffset: String?
    public init(cards: [VideoCard], nextOffset: String?) { self.cards = cards; self.nextOffset = nextOffset }
}

struct DynamicFeed: Decodable {
    struct Item: Decodable {
        struct Modules: Decodable {
            struct Author: Decodable { let mid: Int?; let name: String?; let face: String?; let pub_ts: FlexInt? }
            struct Dyn: Decodable {
                struct Major: Decodable {
                    struct Archive: Decodable {
                        struct Stat: Decodable { let play: String? }
                        let bvid: String?
                        let title: String?
                        let cover: String?
                        let duration_text: String?
                        let stat: Stat?
                    }
                    let archive: Archive?
                }
                let major: Major?
            }
            let module_author: Author?
            let module_dynamic: Dyn?
        }
        let modules: Modules?
    }
    let has_more: Bool?
    let offset: String?
    let items: [Item]?

    var page: DynamicPage {
        let cards: [VideoCard] = (items ?? []).compactMap { item in
            guard let a = item.modules?.module_dynamic?.major?.archive, let bv = a.bvid, let title = a.title else { return nil }
            let author = item.modules?.module_author
            return VideoCard(bvid: bv, title: title, cover: BiliFormat.imageURL(a.cover),
                             ownerName: author?.name ?? "", ownerMID: author?.mid ?? 0,
                             ownerFace: BiliFormat.imageURL(author?.face),
                             durationText: a.duration_text.map(SearchResult.normaliseDuration), viewsText: a.stat?.play,
                             published: author?.pub_ts?.value.map { Date(timeIntervalSince1970: TimeInterval($0)) })
        }
        return DynamicPage(cards: cards, nextOffset: (has_more ?? false) ? offset.flatMap { $0.isEmpty ? nil : $0 } : nil)
    }
}

// MARK: - Search

public struct SearchPage: Sendable {
    public let cards: [VideoCard]
    public let page: Int
    public let numPages: Int
    public init(cards: [VideoCard], page: Int, numPages: Int) { self.cards = cards; self.page = page; self.numPages = numPages }
}

struct SearchResult: Decodable {
    struct Item: Decodable {
        let type: String?
        let bvid: String?
        let title: String?
        let pic: String?
        let author: String?
        let mid: Int?
        let play: FlexInt?
        let duration: String?
        let pubdate: Int?
    }
    let page: Int?
    let numPages: Int?
    let result: [Item]?

    var searchPage: SearchPage {
        let cards: [VideoCard] = (result ?? []).compactMap { i in
            guard (i.type ?? "video") == "video", let bv = i.bvid, !bv.isEmpty, let t = i.title else { return nil }
            return VideoCard(bvid: bv, title: BiliFormat.stripHTML(t), cover: BiliFormat.imageURL(i.pic),
                             ownerName: i.author ?? "", ownerMID: i.mid ?? 0,
                             durationText: i.duration.map(Self.normaliseDuration),
                             viewsText: i.play?.value.map(BiliFormat.count),
                             published: i.pubdate.map { Date(timeIntervalSince1970: TimeInterval($0)) })
        }
        return SearchPage(cards: cards, page: page ?? 1, numPages: numPages ?? 1)
    }

    /// Search sends "75:3" (minutes may exceed 59, seconds unpadded).
    static func normaliseDuration(_ s: String) -> String {
        let parts = s.split(separator: ":").compactMap { Int($0) }
        guard !parts.isEmpty else { return s }
        return BiliFormat.duration(parts.reduce(0) { $0 * 60 + $1 })
    }
}

// MARK: - History

public struct HistoryCursor: Sendable, Equatable {
    public let max: Int
    public let viewAt: Int
    public init(max: Int, viewAt: Int) { self.max = max; self.viewAt = viewAt }
}

public struct HistoryPage: Sendable {
    public let cards: [VideoCard]
    /// `nil` when the end was reached.
    public let next: HistoryCursor?
    public init(cards: [VideoCard], next: HistoryCursor?) { self.cards = cards; self.next = next }
}

struct HistoryResult: Decodable {
    struct Cursor: Decodable { let max: Int?; let view_at: Int? }
    struct Item: Decodable {
        struct H: Decodable { let bvid: String?; let business: String?; let page: Int? }
        let title: String?
        let cover: String?
        let author_name: String?
        let author_mid: Int?
        let author_face: String?
        let view_at: Int?
        let progress: Int?
        let duration: Int?
        let history: H?
    }
    let cursor: Cursor?
    let list: [Item]?

    var page: HistoryPage {
        let cards: [VideoCard] = (list ?? []).compactMap { i in
            guard i.history?.business == "archive", let bv = i.history?.bvid, !bv.isEmpty, let t = i.title else { return nil }
            return VideoCard(bvid: bv, title: t, cover: BiliFormat.imageURL(i.cover),
                             ownerName: i.author_name ?? "", ownerMID: i.author_mid ?? 0,
                             ownerFace: BiliFormat.imageURL(i.author_face),
                             durationText: i.duration.map(BiliFormat.duration), durationSeconds: i.duration, viewsText: nil,
                             published: i.view_at.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                             progress: i.progress, page: i.history?.page)
        }
        let next = cursor.flatMap { c -> HistoryCursor? in
            guard let m = c.max, m > 0, let v = c.view_at, !(list ?? []).isEmpty else { return nil }
            return HistoryCursor(max: m, viewAt: v)
        }
        return HistoryPage(cards: cards, next: next)
    }
}

// MARK: - Requests

extension BiliClient {
    /// Home recommendations. `index` is the 1-based refresh count (page) – increase it to get more.
    public func recommended(index: Int = 1, pageSize: Int = 30) async throws -> [VideoCard] {
        try await getSigned(RcmdFeed.self, "https://api.bilibili.com/x/web-interface/wbi/index/top/feed/rcmd", query: [
            "fresh_type": "4", "ps": String(pageSize), "fresh_idx": String(index), "fresh_idx_1h": String(index),
            "brush": String(index), "feed_version": "V8", "homepage_ver": "1",
        ]).cards
    }

    /// Videos from followed uploaders (needs login).
    public func followedVideos(offset: String? = nil) async throws -> DynamicPage {
        var q = ["type": "video", "timezone_offset": "-480", "features": "itemOpusStyle"]
        if let offset { q["offset"] = offset }
        return try await get(DynamicFeed.self, "https://api.bilibili.com/x/polymer/web-dynamic/v1/feed/all", query: q).page
    }

    /// Video search.
    public func searchVideos(_ keyword: String, page: Int = 1) async throws -> SearchPage {
        try await ensureBuvid()
        return try await getSigned(SearchResult.self, "https://api.bilibili.com/x/web-interface/wbi/search/type", query: [
            "search_type": "video", "keyword": keyword, "page": String(page),
        ]).searchPage
    }

    /// Watch history, newest first (needs login). Pass the previous page's `next` to continue.
    public func history(after cursor: HistoryCursor? = nil, pageSize: Int = 30) async throws -> HistoryPage {
        var q = ["ps": String(pageSize), "type": "archive"]
        if let cursor { q["max"] = String(cursor.max); q["view_at"] = String(cursor.viewAt); q["business"] = "archive" }
        return try await get(HistoryResult.self, "https://api.bilibili.com/x/web-interface/history/cursor", query: q).page
    }

    /// Search answers -412 without a `buvid3` device cookie; fetch one once and keep it with the others.
    func ensureBuvid() async throws {
        guard await cookies.value(named: "buvid3") == nil else { return }
        struct SPI: Decodable { let b_3: String? }
        guard let b3 = try? await get(SPI.self, "https://api.bilibili.com/x/frontend/finger/spi").b_3, !b3.isEmpty else { return }
        await cookies.merge([StoredCookie(name: "buvid3", value: b3, domain: ".bilibili.com", path: "/",
                                              expires: Date().addingTimeInterval(365 * 86400), secure: false, httpOnly: false)])
    }
}

// MARK: - Popular & ranking

/// Plain archive lists (`x/web-interface/popular`, `ranking/v2`): numbers may come as strings.
struct ArchiveList: Decodable {
    struct Item: Decodable {
        struct Owner: Decodable { let mid: FlexInt?; let name: String?; let face: String? }
        struct Stat: Decodable { let view: FlexInt? }
        let bvid: String?
        let title: String?
        let pic: String?
        let duration: FlexInt?
        let pubdate: FlexInt?
        let owner: Owner?
        let stat: Stat?
    }
    let list: [Item]?
    let no_more: Bool?

    var cards: [VideoCard] { (list ?? []).compactMap(\.card) }
}

extension ArchiveList.Item {
    var card: VideoCard? {
        guard let bv = bvid, !bv.isEmpty, let t = title else { return nil }
        let d = duration?.value
        return VideoCard(bvid: bv, title: t, cover: BiliFormat.imageURL(pic), ownerName: owner?.name ?? "",
                         ownerMID: owner?.mid?.value ?? 0, ownerFace: BiliFormat.imageURL(owner?.face),
                         durationText: d.map(BiliFormat.duration), durationSeconds: d,
                         viewsText: stat?.view?.value.map(BiliFormat.count),
                         published: pubdate?.value.map { Date(timeIntervalSince1970: TimeInterval($0)) })
    }
}

/// `x/web-interface/archive/related`: `data` is a plain array of archives (~40).
struct RelatedList: Decodable {
    let items: [ArchiveList.Item]
    init(from decoder: Decoder) throws { items = try decoder.singleValueContainer().decode([ArchiveList.Item].self) }
    var cards: [VideoCard] { items.compactMap(\.card) }
}

/// A ranking zone (`rid` of `x/web-interface/ranking/v2`); 0 = 全站.
public struct RankingZone: Sendable, Hashable, Identifiable {
    public let rid: Int
    public let name: String
    public var id: Int { rid }

    public static let all: [RankingZone] = [
        .init(rid: 0, name: "全站"), .init(rid: 1, name: "动画"), .init(rid: 3, name: "音乐"),
        .init(rid: 129, name: "舞蹈"), .init(rid: 4, name: "游戏"), .init(rid: 36, name: "知识"),
        .init(rid: 188, name: "科技"), .init(rid: 234, name: "运动"), .init(rid: 223, name: "汽车"),
        .init(rid: 160, name: "生活"), .init(rid: 211, name: "美食"), .init(rid: 217, name: "动物圈"),
        .init(rid: 119, name: "鬼畜"), .init(rid: 155, name: "时尚"), .init(rid: 5, name: "娱乐"),
        .init(rid: 181, name: "影视"),
    ]
}

// MARK: - Search extras

/// One uploader in search results.
public struct UserResult: Sendable, Hashable, Identifiable {
    public let mid: Int
    public let name: String
    public let face: URL?
    public let sign: String
    public let fans: Int
    public let videos: Int
    public var id: Int { mid }
}

public struct UserSearchPage: Sendable {
    public let users: [UserResult]
    public let page: Int
    public let numPages: Int
    public init(users: [UserResult], page: Int, numPages: Int) { self.users = users; self.page = page; self.numPages = numPages }
}

struct UserSearchResult: Decodable {
    struct Item: Decodable {
        let mid: Int?
        let uname: String?
        let usign: String?
        let upic: String?
        let fans: Int?
        let videos: Int?
    }
    let page: Int?
    let numPages: Int?
    let result: [Item]?

    var userPage: UserSearchPage {
        let users: [UserResult] = (result ?? []).compactMap { i in
            guard let mid = i.mid, let n = i.uname else { return nil }
            return UserResult(mid: mid, name: BiliFormat.stripHTML(n), face: BiliFormat.imageURL(i.upic),
                              sign: i.usign ?? "", fans: i.fans ?? 0, videos: i.videos ?? 0)
        }
        return UserSearchPage(users: users, page: page ?? 1, numPages: numPages ?? 1)
    }
}

extension BiliClient {
    /// 综合热门, paged (20 per page).
    public func popular(page: Int = 1, pageSize: Int = 20) async throws -> (cards: [VideoCard], hasMore: Bool) {
        let r = try await get(ArchiveList.self, "https://api.bilibili.com/x/web-interface/popular",
                              query: ["pn": String(page), "ps": String(pageSize)])
        return (r.cards, !(r.no_more ?? r.cards.isEmpty))
    }

    /// Videos Bilibili recommends next to this one (the web page's 相关推荐), no login needed.
    public func related(bvid: String) async throws -> [VideoCard] {
        try? await ensureBuvid()
        return try await get(RelatedList.self, "https://api.bilibili.com/x/web-interface/archive/related", query: ["bvid": bvid]).cards
    }

    /// Top 100 of a zone over the last days.
    public func ranking(rid: Int = 0) async throws -> [VideoCard] {
        try await get(ArchiveList.self, "https://api.bilibili.com/x/web-interface/ranking/v2",
                      query: ["rid": String(rid), "type": "all"]).cards
    }

    /// Trending search words.
    public func hotWords(limit: Int = 10) async throws -> [String] {
        struct R: Decodable { struct W: Decodable { let keyword: String?; let show_name: String? }; let code: Int; let list: [W]? }
        let r = try decoder.decode(R.self, from: try await getData("https://s.search.bilibili.com/main/hotword",
                                                                    query: ["limit": String(limit)]))
        guard r.code == 0 else { throw BiliError.api(code: r.code, message: "hotword") }
        return (r.list ?? []).compactMap { $0.keyword ?? $0.show_name }.filter { !$0.isEmpty }
    }

    /// Uploader search.
    public func searchUsers(_ keyword: String, page: Int = 1) async throws -> UserSearchPage {
        try await ensureBuvid()
        return try await getSigned(UserSearchResult.self, "https://api.bilibili.com/x/web-interface/wbi/search/type", query: [
            "search_type": "bili_user", "keyword": keyword, "page": String(page),
        ]).userPage
    }
}
