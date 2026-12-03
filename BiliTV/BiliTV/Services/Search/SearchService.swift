import Foundation
import BiliKit

/// Data for the search screen: trending words, suggestions while typing, and results by kind.
protocol SearchService: Sendable {
    /// 热搜: pinned entries first, then the ranking.
    func trending() async throws -> [TrendingWord]
    /// Completions for what has been typed so far.
    func suggestions(for term: String) async throws -> [String]
    /// 综合: matching uploaders, seasons and the first page of videos, in one request.
    func overview(_ keyword: String) async throws -> OverviewResults
    func videos(_ keyword: String, order: VideoSearchOrder, duration: VideoSearchDuration, page: Int) async throws -> ResultPage<VideoCard>
    /// 番剧 and 国创.
    func bangumi(_ keyword: String, page: Int) async throws -> ResultPage<SeasonResult>
    /// 影视: films, series, documentaries, variety shows.
    func films(_ keyword: String, page: Int) async throws -> ResultPage<SeasonResult>
    func liveRooms(_ keyword: String, page: Int) async throws -> ResultPage<LiveRoomCard>
    func users(_ keyword: String, page: Int) async throws -> ResultPage<SearchUser>
}

// MARK: - Models

/// One 热搜 entry.
struct TrendingWord: Identifiable, Hashable, Sendable {
    /// The badge the site shows after the word.
    enum Mark: Sendable {
        case hot, new, premiere, live

        var title: String {
            switch self {
            case .hot: "热"
            case .new: "新"
            case .premiere: "首发"
            case .live: "直播"
            }
        }
    }

    let keyword: String
    /// What to show; sometimes longer than `keyword`.
    let title: String
    /// 1-based; nil for an entry pinned above the ranking.
    let rank: Int?
    let mark: Mark?
    var id: String { keyword }
}

/// An uploader found by search. BiliKit's `UserResult` has no public initialiser, so the mocks build this.
struct SearchUser: Identifiable, Hashable, Sendable {
    let mid: Int
    let name: String
    let face: URL?
    let sign: String
    let fans: Int
    let videos: Int
    var id: Int { mid }
}

/// One page of one kind of result.
struct ResultPage<Item: Sendable>: Sendable {
    let items: [Item]
    let hasMore: Bool
}

/// The first page of 综合.
struct OverviewResults: Sendable {
    let users: [SearchUser]
    /// 番剧 first, then 影视.
    let seasons: [SeasonResult]
    let videos: ResultPage<VideoCard>
}

// MARK: - Real

struct RealSearchService: SearchService {
    let client: BiliClient

    func trending() async throws -> [TrendingWord] {
        try await client.trendingSearches().map(TrendingWord.init)
    }

    func suggestions(for term: String) async throws -> [String] {
        try await client.searchSuggestions(term)
    }

    func overview(_ keyword: String) async throws -> OverviewResults {
        let all = try await client.searchAll(keyword)
        return OverviewResults(users: all.users.map(SearchUser.init), seasons: all.bangumi + all.films,
                              videos: ResultPage(items: all.videos.cards, hasMore: all.videos.numPages > 1))
    }

    func videos(_ keyword: String, order: VideoSearchOrder, duration: VideoSearchDuration, page: Int) async throws -> ResultPage<VideoCard> {
        let result = try await client.searchVideos(keyword, order: order, duration: duration, page: page)
        return ResultPage(items: result.cards, hasMore: result.page < result.numPages)
    }

    func bangumi(_ keyword: String, page: Int) async throws -> ResultPage<SeasonResult> {
        let result = try await client.searchBangumi(keyword, page: page)
        return ResultPage(items: result.seasons, hasMore: result.page < result.numPages)
    }

    func films(_ keyword: String, page: Int) async throws -> ResultPage<SeasonResult> {
        let result = try await client.searchFilms(keyword, page: page)
        return ResultPage(items: result.seasons, hasMore: result.page < result.numPages)
    }

    func liveRooms(_ keyword: String, page: Int) async throws -> ResultPage<LiveRoomCard> {
        let result = try await client.searchLiveRooms(keyword, page: page)
        return ResultPage(items: result.rooms, hasMore: result.page < result.numPages)
    }

    func users(_ keyword: String, page: Int) async throws -> ResultPage<SearchUser> {
        let result = try await client.searchUsers(keyword, page: page)
        return ResultPage(items: result.users.map(SearchUser.init), hasMore: result.page < result.numPages)
    }
}

private extension TrendingWord {
    init(_ word: TrendingSearch) {
        // The site marks words with badge images; these file names are the ones it uses (docs/api/discovery.md).
        let file = word.markIcon?.lastPathComponent ?? ""
        let mark: Mark? = if file.hasPrefix("lrx9rnKo24") { .hot }
            else if file.hasPrefix("UF7B1wVKT2") { .new }
            else if file.hasPrefix("0ZVm0aB2HV") { .premiere }
            else if file.hasPrefix("VaxAnHMq6w") { .live }
            else { nil }
        self.init(keyword: word.keyword, title: word.title, rank: word.rank, mark: mark)
    }
}

private extension SearchUser {
    init(_ user: UserResult) {
        self.init(mid: user.mid, name: user.name, face: user.face, sign: user.sign, fans: user.fans, videos: user.videos)
    }
}

// MARK: - Mock

struct MockSearchService: SearchService {
    func trending() async throws -> [TrendingWord] {
        try await MockState.gate()
        return MockState.isEmpty ? [] : MockCatalog.trendingWords
    }

    func suggestions(for term: String) async throws -> [String] {
        try await MockState.gate()
        return MockState.isEmpty ? [] : MockCatalog.searchSuggestions(for: term)
    }

    func overview(_ keyword: String) async throws -> OverviewResults {
        try await MockState.gate()
        guard !MockState.isEmpty else { return OverviewResults(users: [], seasons: [], videos: ResultPage(items: [], hasMore: false)) }
        return OverviewResults(users: Array(MockCatalog.searchUsers.prefix(3)),
                              seasons: Array(MockCatalog.searchBangumi.prefix(4) + MockCatalog.searchFilms.prefix(4)),
                              videos: MockCatalog.searchVideos(order: .relevance, duration: .all, page: 1))
    }

    func videos(_ keyword: String, order: VideoSearchOrder, duration: VideoSearchDuration, page: Int) async throws -> ResultPage<VideoCard> {
        try await MockState.gate()
        return MockState.isEmpty ? ResultPage(items: [], hasMore: false) : MockCatalog.searchVideos(order: order, duration: duration, page: page)
    }

    func bangumi(_ keyword: String, page: Int) async throws -> ResultPage<SeasonResult> {
        try await MockState.gate()
        return ResultPage(items: MockState.isEmpty ? [] : MockCatalog.searchBangumi, hasMore: false)
    }

    func films(_ keyword: String, page: Int) async throws -> ResultPage<SeasonResult> {
        try await MockState.gate()
        return ResultPage(items: MockState.isEmpty ? [] : MockCatalog.searchFilms, hasMore: false)
    }

    func liveRooms(_ keyword: String, page: Int) async throws -> ResultPage<LiveRoomCard> {
        try await MockState.gate()
        return MockState.isEmpty ? ResultPage(items: [], hasMore: false) : MockCatalog.searchLiveRooms(page: page)
    }

    func users(_ keyword: String, page: Int) async throws -> ResultPage<SearchUser> {
        try await MockState.gate()
        return ResultPage(items: MockState.isEmpty ? [] : MockCatalog.searchUsers, hasMore: false)
    }
}
