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

    lazy var hot = PagedList<PopularVideo, Int> { [services] page in
        let result = try await services.popular.hot(page: page ?? 1)
        return (result.videos, result.nextPage)
    }

    lazy var weekly = WeeklyModel(services)
    lazy var mustWatch = MustWatchModel(services)
    lazy var ranking = RankingModel(services)
    lazy var music = MusicChartModel(services)
}

/// 每周必看: the list of issues, and the videos of the issues looked at.
@MainActor @Observable
final class WeeklyModel {
    let issues: PagedList<WeeklyIssue, Int>
    private(set) var selected: WeeklyIssue?
    @ObservationIgnored private var lists: [Int: PagedList<PopularVideo, Int>] = [:]
    @ObservationIgnored private let services: AppServices

    init(_ services: AppServices) {
        self.services = services
        issues = PagedList { _ in (try await services.popular.weeklyIssues(), nil) }
    }

    /// The selected issue's videos.
    var videos: PagedList<PopularVideo, Int>? { selected.map(list) }

    /// Loads the issues and opens the newest, or the one `-weeklyIssue <number>` asks for.
    func load() async {
        await issues.loadIfNeeded()
        if selected == nil, let first = issues.items.first {
            let asked = LaunchOptions.value("-weeklyIssue").flatMap(Int.init)
            selected = issues.items.first { $0.number == asked } ?? first
        }
        await videos?.loadIfNeeded()
    }

    func select(_ issue: WeeklyIssue) async {
        selected = issue
        await list(issue).loadIfNeeded()
    }

    private func list(_ issue: WeeklyIssue) -> PagedList<PopularVideo, Int> {
        if let list = lists[issue.number] { return list }
        let services = services
        let list = PagedList<PopularVideo, Int> { _ in (try await services.popular.weekly(issue: issue.number), nil) }
        lists[issue.number] = list
        return list
    }
}

/// 入站必刷: one list and the page's summary line.
@MainActor @Observable
final class MustWatchModel {
    private(set) var summary = ""
    @ObservationIgnored private let services: AppServices

    init(_ services: AppServices) { self.services = services }

    @ObservationIgnored lazy var videos = PagedList<PopularVideo, Int> { [weak self, services] _ in
        let result = try await services.popular.mustWatch()
        self?.summary = result.summary
        return (result.videos, nil)
    }
}

/// One entry of a ranking: a video, or a season for the anime and film tabs.
enum RankEntry: Identifiable {
    case video(RankedVideo)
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
final class RankingModel {
    private(set) var tab: RankingTab
    @ObservationIgnored private var lists: [String: PagedList<RankEntry, Int>] = [:]
    @ObservationIgnored private let services: AppServices

    init(_ services: AppServices) {
        self.services = services
        let asked = LaunchOptions.value("-rankingTab")
        tab = RankingTab.all.first { $0.route == asked } ?? RankingTab.all[0]
    }

    var entries: PagedList<RankEntry, Int> { list(tab) }

    func select(_ tab: RankingTab) async {
        self.tab = tab
        await list(tab).loadIfNeeded()
    }

    private func list(_ tab: RankingTab) -> PagedList<RankEntry, Int> {
        if let list = lists[tab.route] { return list }
        let services = services
        let list = PagedList<RankEntry, Int> { _ in
            switch try await services.popular.ranking(tab) {
            case let .videos(cards):
                return (cards.enumerated().map { .video(RankedVideo(rank: $0.offset + 1, card: $0.element)) }, nil)
            case let .seasons(seasons):
                return (seasons.map(RankEntry.season), nil)
            }
        }
        lists[tab.route] = list
        return list
    }
}

/// 全站音乐榜: the newest issue's songs that link to a video.
@MainActor @Observable
final class MusicChartModel {
    private(set) var issue: MusicChartIssue?
    @ObservationIgnored private let services: AppServices

    init(_ services: AppServices) { self.services = services }

    @ObservationIgnored lazy var songs = PagedList<RankedVideo, Int> { [weak self, services] _ in
        guard let latest = try await services.popular.musicChartIssues().first else { return ([], nil) }
        self?.issue = latest
        let entries = try await services.popular.musicChart(issueID: latest.id)
        // A song without a video cannot be played here.
        return (entries.compactMap { entry in
            entry.video.map { RankedVideo(rank: entry.rank, card: $0, title: entry.title, meta: entry.singer) }
        }, nil)
    }
}
