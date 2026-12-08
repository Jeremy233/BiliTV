import Foundation
import BiliKit

/// Wording shared by the PGC screens.
enum PGCText {
    /// 话 for anime, 集 for series and documentaries, 期 for variety shows, nil for films.
    static func unit(_ channel: PGCChannel?) -> String? {
        switch channel {
        case .anime, .guochuang, nil: "话"
        case .tv, .documentary: "集"
        case .variety: "期"
        case .movie: nil
        }
    }

    /// 追番 for anime, 追剧 for everything else.
    static func follow(_ channel: PGCChannel?) -> String {
        channel == .anime || channel == .guochuang || channel == nil ? "追番" : "追剧"
    }

    /// "第 5 话" for a numbered episode, otherwise its own short title ("PV1", "正片").
    static func number(_ episode: PGCEpisode, channel: PGCChannel?) -> String {
        guard let unit = unit(channel), let n = Double(episode.title), n > 0, n < 10_000 else { return episode.title }
        return "第 \(episode.title) \(unit)"
    }

    /// The service writes "更新至第1281话"; the interface puts spaces around the number: "更新至第 1281 话".
    static func spaced(_ text: String) -> String {
        text.replacingOccurrences(of: "(第|全)\\s*([0-9]+(?:\\.[0-9]+)?)\\s*(话|集|期|部)", with: "$1 $2 $3",
                                  options: .regularExpression)
    }

    /// A long title breaks after the punctuation near its middle rather than wherever the line ends,
    /// as the home stage does: "最后可以再拜托您\n一件事吗？". A pause after one or two characters does
    /// not count: "我，" stood alone on the first line.
    static func stageTitle(_ title: String, lineLength: Int = 12) -> String {
        guard title.count > lineLength,
              let mark = title.indices.first(where: { "，：:；！？、 ".contains(title[$0]) && title[...$0].count > 3 })
        else { return title }
        let head = title[...mark], tail = title[title.index(after: mark)...]
        guard head.count <= lineLength, (1...lineLength).contains(tail.count) else { return title }
        return head.trimmingCharacters(in: .whitespaces) + "\n" + tail.trimmingCharacters(in: .whitespaces)
    }

    /// Banners write film titles in book-title marks, 《欢迎来龙餐馆》; a title on its own needs none.
    static func plainTitle(_ title: String) -> String {
        guard title.hasPrefix("《"), title.hasSuffix("》"), title.count > 2 else { return title }
        return String(title.dropFirst().dropLast())
    }

    /// "2019" from "2019年10月13日23:30".
    static func year(_ text: String?) -> String? {
        guard let text, let range = text.range(of: "(19|20)[0-9]{2}", options: .regularExpression) else { return nil }
        return String(text[range])
    }

    /// The first number in a text: 3 in "看到第3话", 12 in "更新至第12话".
    static func firstNumber(_ text: String?) -> Double? {
        guard let text, let range = text.range(of: "[0-9]+(\\.[0-9]+)?", options: .regularExpression) else { return nil }
        return Double(text[range])
    }

    static func rating(_ value: Double) -> String { String(format: "%.1f", value) }

    /// Bilibili images are resized by the CDN when a size suffix follows the URL; artwork is
    /// requested close to the size it is shown at. Other URLs (mock art) are left alone.
    /// The poster of a season at the size a `PosterLockup` shows it, for the lockup and for loading ahead.
    static func posterURL(_ card: PGCSeasonCard) -> URL? { image(card.cover, width: 390, height: 585) }

    static func image(_ url: URL?, width: Int, height: Int) -> URL? {
        guard let url, url.host?.hasSuffix("hdslb.com") == true else { return url }
        return URL(string: "\(url.absoluteString)@\(width)w_\(height)h_1c.webp")
    }
}

// MARK: - Why something does not play

extension PGCPlaybackError {
    /// The label of the disabled primary button: says exactly why.
    var pgcButtonTitle: String {
        switch self {
        case .regionLocked: "所在地区不可观看"
        case .membershipRequired: "需要大会员才能观看"
        case .paymentRequired: "需要购买才能观看"
        case .drmProtected: "受版权保护，无法在此播放"
        case let .notYetPublished(text): text.map { "尚未上线 · \(PGCText.spaced($0))" } ?? "尚未上线"
        }
    }

    var pgcSymbol: String {
        switch self {
        case .regionLocked: "globe.asia.australia"
        case .membershipRequired: "crown"
        case .paymentRequired: "yensign.circle"
        case .drmProtected: "lock.shield"
        case .notYetPublished: "calendar"
        }
    }

    /// The chip on an episode that will not play.
    var pgcBadgeText: String {
        switch self {
        case .regionLocked: "受限"
        case .membershipRequired: "会员"
        case .paymentRequired: "付费"
        case .drmProtected: "版权保护"
        case .notYetPublished: "未上线"
        }
    }
}

// MARK: - What the primary button plays

/// What a season's primary button does: which episode, from where, and whether the service will
/// play it for this user. Never works around a refusal; it only says what it is.
struct PGCSeasonPlan: Equatable {
    /// The episode the button plays: the one the user is watching, else the first.
    let episode: PGCEpisode?
    /// True when ``episode`` is where the user left off.
    let isContinuing: Bool
    /// Seconds to resume from.
    let resume: TimeInterval?
    let refusal: PGCPlaybackError?
    private let channel: PGCChannel?

    /// `probed` is the answer of ``PGCService/refusal(episodeID:)`` for ``episode``, once asked.
    /// `preferred` is an episode the user picked before arriving (a link to one episode).
    init(season: PGCSeason, isLoggedIn: Bool, probed: PGCPlaybackError? = nil, preferred: Int? = nil) {
        channel = season.channel
        let last = season.user.lastEpisodeID.flatMap { id in season.episodes.first { $0.id == id } }
        let picked = preferred.flatMap { id in season.episodes.first { $0.id == id } }
        episode = picked ?? last ?? season.episodes.first
        isContinuing = last != nil && episode == last
        if isContinuing, let last, let position = season.user.lastPosition, position > 5, position < last.duration - 10 {
            resume = position
        } else {
            resume = nil
        }
        refusal = Self.knownRefusal(season, episode: episode, isLoggedIn: isLoggedIn) ?? probed
    }

    /// The refusals that the season data already proves, without asking the play URL: not out
    /// yet, region-locked, or 大会员 / paid content for someone who is not signed in.
    static func knownRefusal(_ season: PGCSeason, episode: PGCEpisode?, isLoggedIn: Bool) -> PGCPlaybackError? {
        let release = season.isStarted ? nil : season.updateText ?? season.publishText
        guard let episode else { return .notYetPublished(releaseText: release) }
        // Trailers of a season that is not out yet do play.
        if !season.isStarted, season.episodes.contains(episode) { return .notYetPublished(releaseText: release) }
        if episode.isRegionLimited { return .regionLocked }
        guard !isLoggedIn else { return nil }
        switch episode.access {
        case .membership: return .membershipRequired
        case .paid: return .paymentRequired
        case .free: return nil
        }
    }

    /// True when only the play URL can tell whether ``episode`` plays (DRM, or content that
    /// depends on the account's membership or purchases).
    var needsProbe: Bool { refusal == nil && episode != nil }

    /// "继续看 第 5 话", "播放第 1 话", or "播放" for a film.
    var title: String {
        guard let episode else { return "播放" }
        let number = PGCText.number(episode, channel: channel)
        let numbered = number.hasPrefix("第")
        if isContinuing { return numbered ? "继续看 \(number)" : "继续观看" }
        return numbered ? "播放\(number)" : "播放"
    }

    /// Plays ``episode`` with the episodes after it as the queue, from where the user left off
    /// unless `fromStart`.
    func request(in season: PGCSeason, fromStart: Bool = false) -> PlayRequest? {
        guard let episode else { return nil }
        return PlayRequest.pgcEpisode(season, episode: episode, in: season.episodes, startAt: fromStart ? nil : resume)
    }
}

extension PlayRequest {
    /// An episode of `season`, followed by the episodes after it in `list` (the main episodes, or
    /// a section's extras).
    static func pgcEpisode(_ season: PGCSeason, episode: PGCEpisode, in list: [PGCEpisode], startAt: TimeInterval? = nil,
                       sourceID: String? = nil) -> PlayRequest {
        func make(_ ep: PGCEpisode) -> PlayRequest {
            .episode(epID: ep.id, seasonID: season.seasonID, title: "\(season.title) \(ep.displayTitle)",
                     cover: PGCText.image(ep.cover ?? season.horizontalCover, width: 1280, height: 720))
        }
        var request = make(episode)
        request.startPosition = startAt
        request.sourceID = sourceID
        if let index = list.firstIndex(of: episode) { request.queue = list[(index + 1)...].map(make) }
        return request
    }
}
