import Foundation

// Shared models of the PGC (番剧影视: anime, film, TV) endpoints, and the lenient decoding
// helpers they need. The endpoints themselves live in PGCBrowse, PGCSeason, PGCFollow and
// PGCPlayback.

/// The six PGC channels, in the order the site lists them. The raw value is Bilibili's `season_type`.
public enum PGCChannel: Int, Sendable, CaseIterable, Identifiable {
    case anime = 1, guochuang = 4, movie = 2, tv = 5, documentary = 3, variety = 7

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .anime: "番剧"
        case .guochuang: "国创"
        case .movie: "电影"
        case .tv: "电视剧"
        case .documentary: "纪录片"
        case .variety: "综艺"
        }
    }

    /// Only 番剧 and 国创 have a weekly new-episode timetable (``BiliClient/pgcTimeline(_:)``).
    public var hasTimeline: Bool { self == .anime || self == .guochuang }

    /// `name` of the channel page APIs (`pgc/page/web/…?name=`).
    var pageName: String {
        switch self {
        case .anime: "anime"
        case .guochuang: "guochuang"
        case .movie: "movie"
        case .tv: "tv"
        case .documentary: "documentary"
        case .variety: "variety"
        }
    }
}

/// A label on a cover or an episode, as the site shows it: 大会员, 独家, 限时免费, 预告, 付费,
/// or 受限 when the item is region-locked for this user.
public struct PGCBadge: Sendable, Hashable {
    public let text: String
    /// Background colour as sent, e.g. "#FB7299".
    public let color: String?

    public init(text: String, color: String? = nil) { self.text = text; self.color = color }
}

/// Who may watch an episode, from its `status`: 2 is free; 6, 7 and 13 are what the web player
/// treats as 大会员 content; anything else is sold (8 was seen on a ¥6 film). 0 means not sent.
public enum PGCAccess: Sendable, Hashable {
    case free, membership, paid

    init(status: Int) {
        switch status {
        case 6, 7, 13: self = .membership
        case ...0, 2: self = .free
        default: self = .paid
        }
    }
}

/// One season as a cover in a row or grid: rankings, recommendations, the index, related and
/// sibling seasons, the follow list. Open it with ``BiliClient/pgcSeason(seasonID:)``.
public struct PGCSeasonCard: Sendable, Hashable, Identifiable {
    public var id: Int { seasonID }
    public let seasonID: Int
    public let title: String
    /// Vertical poster (about 3:4).
    public let cover: URL?
    /// 16:9 artwork, when the endpoint sends one.
    public let horizontalCover: URL?
    public let badge: PGCBadge?
    /// Tagline, e.g. "真相永远只有一个".
    public let subtitle: String?
    /// Episode state: "更新至第1281话", "全12话", "2026-08-11上映".
    public let progressText: String?
    /// Score out of 10.
    public let rating: Double?
    /// One formatted number: the play count ("15.3亿"), or in the index the sort metric ("553.9万追番").
    public let statText: String?
    /// 1-based position in a ranking.
    public let rank: Int?
    /// The episode the card opens, when the endpoint names one.
    public let episodeID: Int?
    /// Bilibili `season_type`; see ``PGCChannel``.
    public let seasonType: Int?

    public init(seasonID: Int, title: String, cover: URL?, horizontalCover: URL? = nil, badge: PGCBadge? = nil,
                subtitle: String? = nil, progressText: String? = nil, rating: Double? = nil, statText: String? = nil,
                rank: Int? = nil, episodeID: Int? = nil, seasonType: Int? = nil) {
        self.seasonID = seasonID; self.title = title; self.cover = cover; self.horizontalCover = horizontalCover
        self.badge = badge; self.subtitle = subtitle; self.progressText = progressText; self.rating = rating
        self.statText = statText; self.rank = rank; self.episodeID = episodeID; self.seasonType = seasonType
    }
}

// MARK: - Lenient decoding

/// A JSON array that drops the elements it cannot decode, so one odd item never fails a page.
struct LossyArray<Element: Decodable>: Decodable {
    let elements: [Element]

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var out: [Element] = []
        while !c.isAtEnd {
            if let e = try? c.decode(Element.self) {
                out.append(e)
            } else {
                _ = try? c.decode(Skip.self)  // a failed decode does not advance the container
            }
        }
        elements = out
    }

    private struct Skip: Decodable { init(from decoder: Decoder) throws {} }
}

/// A flag sent as `true`/`false`, `0`/`1` or `"0"`/`"1"`.
struct FlexBool: Decodable {
    let value: Bool
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { value = b }
        else if let i = try? c.decode(Int.self) { value = i != 0 }
        else if let s = try? c.decode(String.self) { value = s == "1" || s == "true" }
        else { value = false }
    }
}

/// Text that is sometimes sent as a number: ratings arrive as "9.4分", "9.4" or 9.4.
struct FlexText: Decodable {
    let value: String?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) { value = s }
        else if let i = try? c.decode(Int.self) { value = String(i) }
        else if let d = try? c.decode(Double.self) { value = String(d) }
        else { value = nil }
    }
}

/// `badge_info` of the PGC endpoints.
struct PGCBadgeInfo: Decodable {
    let text: String?
    let bg_color: String?
}

enum PGCDecode {
    /// `badge_info` is what the site displays (it says 受限 where `badge` still says 会员); `badge` is the fallback.
    static func badge(_ info: PGCBadgeInfo?, fallback: String? = nil) -> PGCBadge? {
        if let t = info?.text, !t.isEmpty { return PGCBadge(text: t, color: nonEmpty(info?.bg_color)) }
        return nonEmpty(fallback).map { PGCBadge(text: $0) }
    }

    /// "9.4分" / "9.4" → 9.4; nil when missing or 0 (not rated).
    static func rating(_ text: String?) -> Double? {
        guard let t = text?.replacingOccurrences(of: "分", with: "").trimmingCharacters(in: .whitespaces),
              let v = Double(t), v > 0 else { return nil }
        return v
    }

    static func nonEmpty(_ s: String?) -> String? {
        guard let s, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return s
    }

    /// Unix seconds → Date; nil for missing or 0.
    static func date(_ seconds: Int?) -> Date? {
        guard let seconds, seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    /// Season / episode id in a play link: "…/bangumi/play/ss28621?…" or "…/play/ep8012073".
    static func playTarget(_ link: String?) -> (seasonID: Int?, episodeID: Int?) {
        guard let link, let r = link.range(of: "/play/") else { return (nil, nil) }
        let rest = link[r.upperBound...]
        guard let id = Int(rest.dropFirst(2).prefix { $0.isASCII && $0.isNumber }), id > 0 else { return (nil, nil) }
        if rest.hasPrefix("ss") { return (id, nil) }
        if rest.hasPrefix("ep") { return (nil, id) }
        return (nil, nil)
    }
}
