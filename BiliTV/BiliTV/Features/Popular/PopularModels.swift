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

    lazy var weekly = PopularWeeklyModel(services)
    lazy var mustWatch = PopularMustWatchModel(services)
    lazy var ranking = PopularRankingModel(services)
    lazy var music = PopularMusicChartModel(services)
}

/// 每周必看: the list of issues, and the videos of the issues looked at.
@MainActor @Observable
final class PopularWeeklyModel {
    let issues: DiscoverPagedList<WeeklyIssue, Int>
    /// The issue on screen; `load()` fetches its videos.
    var selected: WeeklyIssue?
    @ObservationIgnored private var lists: [Int: DiscoverPagedList<PopularVideo, Int>] = [:]
    @ObservationIgnored private let services: AppServices

    init(_ services: AppServices) {
        self.services = services
        issues = DiscoverPagedList { _ in (try await services.popular.weeklyIssues(), nil) }
    }

    /// The selected issue's videos.
    var videos: DiscoverPagedList<PopularVideo, Int>? { selected.map(list) }

    /// Loads the issues and opens the newest, or the one `-weeklyIssue <number>` asks for.
    func load() async {
        await issues.loadIfNeeded()
        if selected == nil, let first = issues.items.first {
            let asked = LaunchOptions.value("-weeklyIssue").flatMap(Int.init)
            selected = issues.items.first { $0.number == asked } ?? first
        }
        await videos?.loadIfNeeded()
    }

    private func list(_ issue: WeeklyIssue) -> DiscoverPagedList<PopularVideo, Int> {
        if let list = lists[issue.number] { return list }
        let services = services
        let list = DiscoverPagedList<PopularVideo, Int> { _ in (try await services.popular.weekly(issue: issue.number), nil) }
        lists[issue.number] = list
        return list
    }
}

/// 入站必刷: one list and the page's summary line.
@MainActor @Observable
final class PopularMustWatchModel {
    private(set) var summary = ""
    @ObservationIgnored private let services: AppServices

    init(_ services: AppServices) { self.services = services }

    @ObservationIgnored lazy var videos = DiscoverPagedList<PopularVideo, Int> { [weak self, services] _ in
        let result = try await services.popular.mustWatch()
        self?.summary = result.summary
        return (result.videos, nil)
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

/// 全站音乐榜: the newest issue's songs that link to a video.
@MainActor @Observable
final class PopularMusicChartModel {
    private(set) var issue: MusicChartIssue?
    @ObservationIgnored private let services: AppServices

    init(_ services: AppServices) { self.services = services }

    @ObservationIgnored lazy var songs = DiscoverPagedList<PopularRankedVideo, Int> { [weak self, services] _ in
        guard let latest = try await services.popular.musicChartIssues().first else { return ([], nil) }
        self?.issue = latest
        let entries = try await services.popular.musicChart(issueID: latest.id)
        // A song without a video cannot be played here.
        return (entries.compactMap { entry in
            entry.video.map { PopularRankedVideo(rank: entry.rank, card: $0, title: entry.title, meta: entry.singer) }
        }, nil)
    }
}
