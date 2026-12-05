import Foundation
import BiliKit

/// Data for 热门: 综合热门, 每周必看, 入站必刷, 排行榜 and 全站音乐榜. All of it works signed out.
protocol PopularService: Sendable {
    /// 综合热门, 20 per page, each video with its recommendation tag.
    func hot(page: Int) async throws -> PopularPage
    /// Every issue of 每周必看, newest first.
    func weeklyIssues() async throws -> [WeeklyIssue]
    /// One issue's videos with the editors' notes.
    func weekly(issue: Int) async throws -> [PopularVideo]
    /// 入站必刷: the page's summary line and every video with what it achieved.
    func mustWatch() async throws -> (summary: String, videos: [PopularVideo])
    /// One tab of the ranking page, in rank order.
    func ranking(_ tab: RankingTab) async throws -> Ranking
    /// Every issue of 全站音乐榜, newest first.
    func musicChartIssues() async throws -> [MusicChartIssue]
    /// One issue's songs, in rank order.
    func musicChart(issueID: Int) async throws -> [MusicChartEntry]
}

struct RealPopularService: PopularService {
    let client: BiliClient

    func hot(page: Int) async throws -> PopularPage { try await client.popularVideos(page: page) }
    func weeklyIssues() async throws -> [WeeklyIssue] { try await client.weeklyIssues() }
    func weekly(issue: Int) async throws -> [PopularVideo] { try await client.weeklyVideos(issue: issue) }
    func mustWatch() async throws -> (summary: String, videos: [PopularVideo]) { try await client.mustWatchVideos() }
    func ranking(_ tab: RankingTab) async throws -> Ranking { try await client.ranking(tab) }
    func musicChartIssues() async throws -> [MusicChartIssue] { try await client.musicChartIssues() }
    func musicChart(issueID: Int) async throws -> [MusicChartEntry] { try await client.musicChart(issueID: issueID) }
}

struct MockPopularService: PopularService {
    func hot(page: Int) async throws -> PopularPage {
        try await MockState.gate()
        guard !MockState.isEmpty else { return PopularPage(videos: [], nextPage: nil) }
        return PopularPage(videos: MockCatalog.popularVideos(20, offset: (page - 1) * 20, tag: "hot", reasons: MockCatalog.popularHotReasons),
                           nextPage: page < 5 ? page + 1 : nil)
    }

    func weeklyIssues() async throws -> [WeeklyIssue] {
        try await MockState.gate()
        return MockState.isEmpty ? [] : MockCatalog.popularWeeklyIssues
    }

    func weekly(issue: Int) async throws -> [PopularVideo] {
        try await MockState.gate()
        return MockState.isEmpty ? [] : MockCatalog.popularVideos(30, offset: issue % 24, tag: "w\(issue)-", reasons: MockCatalog.popularEditorNotes)
    }

    func mustWatch() async throws -> (summary: String, videos: [PopularVideo]) {
        try await MockState.gate()
        guard !MockState.isEmpty else { return ("", []) }
        return (MockCatalog.popularMustWatchSummary, MockCatalog.popularVideos(48, offset: 7, tag: "must", reasons: MockCatalog.popularAchievements))
    }

    func ranking(_ tab: RankingTab) async throws -> Ranking {
        try await MockState.gate()
        switch tab.kind {
        case .videos: return .videos(MockState.isEmpty ? [] : MockCatalog.videos(100, offset: tab.route.count, tag: "rank-\(tab.route)-"))
        case .seasons: return .seasons(MockState.isEmpty ? [] : MockCatalog.popularRankedSeasons(tab))
        }
    }

    func musicChartIssues() async throws -> [MusicChartIssue] {
        try await MockState.gate()
        return MockState.isEmpty ? [] : MockCatalog.popularMusicChartIssues
    }

    func musicChart(issueID: Int) async throws -> [MusicChartEntry] {
        try await MockState.gate()
        return MockState.isEmpty ? [] : MockCatalog.popularMusicChart
    }
}
