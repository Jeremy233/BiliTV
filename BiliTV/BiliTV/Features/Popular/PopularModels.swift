import Foundation
import Observation
import BiliKit

/// The segments of 热门, in the order of the picker. `-popularSegment <raw value>` opens one.
enum PopularSegment: String, CaseIterable, Identifiable {
    case hot, weekly, mustWatch, ranking, music

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hot: "综合热门"
        case .weekly: "每周必看"
        case .mustWatch: "入站必刷"
        case .ranking: "排行榜"
        case .music: "音乐榜"
        }
    }
}

/// What each segment of 热门 has loaded. It lives as long as the screen, so a segment keeps its
/// content while another one is shown.
@MainActor
final class PopularStore {
    private let services: AppServices

    init(_ services: AppServices) { self.services = services }

    lazy var hot = DiscoverPagedList<PopularVideo, Int> { [services] page in
        let result = try await services.popular.hot(page: page ?? 1)
        return (result.videos, result.nextPage)
    }

    lazy var weekly = PopularIssuesModel<WeeklyIssue, PopularVideo>(
        issues: { [services] in try await services.popular.weeklyIssues() },
        asked: { issues in LaunchOptions.value("-weeklyIssue").flatMap(Int.init).flatMap { n in issues.first { $0.number == n } } },
        items: { [services] issue in try await services.popular.weekly(issue: issue.number) })

    lazy var mustWatch = DiscoverPagedList<PopularVideo, Int> { [services] _ in (try await services.popular.mustWatch().videos, nil) }

    lazy var ranking = PopularRankingModel(services)

    /// 全站音乐榜: an issue's songs that link to a video (a song without one cannot be played here).
    lazy var music = PopularIssuesModel<MusicChartIssue, PopularRankedVideo>(
        issues: { [services] in try await services.popular.musicChartIssues() },
        asked: { _ in nil },
        items: { [services] issue in
            try await services.popular.musicChart(issueID: issue.id).compactMap { entry in
                entry.video.map { PopularRankedVideo(rank: entry.rank, card: $0, title: entry.title, meta: entry.singer) }
            }
        })
}

/// A list published in issues (每周必看, 全站音乐榜): every issue, newest first, and the items of the
/// issues looked at, each loaded once.
@MainActor @Observable
final class PopularIssuesModel<Issue: Identifiable & Hashable, Item: Identifiable> {
    let issues: DiscoverPagedList<Issue, Int>
    /// The issue on screen; `load()` fetches its items.
    var selected: Issue?
    @ObservationIgnored private var lists: [Issue.ID: DiscoverPagedList<Item, Int>] = [:]
    @ObservationIgnored private let asked: ([Issue]) -> Issue?
    @ObservationIgnored private let fetch: (Issue) async throws -> [Item]

    /// `asked` picks the issue to open first (a launch argument); without one, the newest opens.
    init(issues: @escaping () async throws -> [Issue], asked: @escaping ([Issue]) -> Issue?,
         items: @escaping (Issue) async throws -> [Item]) {
        self.issues = DiscoverPagedList { _ in (try await issues(), nil) }
        self.asked = asked
        fetch = items
    }

    /// The selected issue's items.
    var items: DiscoverPagedList<Item, Int>? { selected.map(list) }

    /// Loads the issues, opens the first one, then its items.
    func load() async {
        await issues.loadIfNeeded()
        if selected == nil, let first = issues.items.first { selected = asked(issues.items) ?? first }
        await items?.loadIfNeeded()
    }

    private func list(_ issue: Issue) -> DiscoverPagedList<Item, Int> {
        if let list = lists[issue.id] { return list }
        let fetch = fetch
        let list = DiscoverPagedList<Item, Int> { _ in (try await fetch(issue), nil) }
        lists[issue.id] = list
        return list
    }
}

/// One entry of a ranking: a video, or a season for the anime and film tabs.
enum PopularRankEntry: Identifiable {
    case video(PopularRankedVideo)
    case season(RankedSeason)

    var id: String {
        switch self {
        case let .video(item): item.id
        case let .season(season): "season.\(season.seasonID)"
        }
    }
}

/// 排行榜: the chosen tab and every tab's list once loaded.
@MainActor @Observable
final class PopularRankingModel {
    /// The tab on screen; its list loads when first shown.
    var tab: RankingTab
    @ObservationIgnored private var lists: [String: DiscoverPagedList<PopularRankEntry, Int>] = [:]
    @ObservationIgnored private let services: AppServices

    init(_ services: AppServices) {
        self.services = services
        let asked = LaunchOptions.value("-rankingTab")
        tab = RankingTab.all.first { $0.route == asked } ?? RankingTab.all[0]
    }

    var entries: DiscoverPagedList<PopularRankEntry, Int> { list(tab) }

    /// The anime and film tabs rank seasons, shown as posters.
    var ranksSeasons: Bool {
        if case .seasons = tab.kind { return true }
        return false
    }

    /// The tabs as the menu lists them: the site calls the first one 全站.
    static let choices = RankingTab.all.map { Choice($0, $0.route == "all" ? "全站" : $0.name) }

    private func list(_ tab: RankingTab) -> DiscoverPagedList<PopularRankEntry, Int> {
        if let list = lists[tab.route] { return list }
        let services = services
        let list = DiscoverPagedList<PopularRankEntry, Int> { _ in
            switch try await services.popular.ranking(tab) {
            case let .videos(cards):
                return (cards.enumerated().map { .video(PopularRankedVideo(rank: $0.offset + 1, card: $0.element)) }, nil)
            case let .seasons(seasons):
                return (seasons.map(PopularRankEntry.season), nil)
            }
        }
        lists[tab.route] = list
        return list
    }
}

extension WeeklyIssue {
    /// "11.20 – 11.26", from a period such as "2026第401期 11.20 - 11.26".
    var popularDates: String? {
        guard let range = period.range(of: "期") else { return nil }
        let text = period[range.upperBound...].trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text.replacingOccurrences(of: " - ", with: " – ")
    }

    /// The year the issue's period starts in.
    var popularYear: Int? { Int(period.prefix(4)) }
}

extension MusicChartIssue {
    /// "12月3日", the day the issue came out.
    var popularDate: String { published.formatted(.dateTime.month().day().locale(Locale(identifier: "zh_CN"))) }

    var popularYear: Int { Calendar(identifier: .gregorian).component(.year, from: published) }
}
