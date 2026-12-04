import Foundation
import BiliKit

/// Data for the search screen: trending words, suggestions while typing, and results by kind.
protocol SearchService: Sendable {
    /// 热搜: pinned entries first, then the ranking.
    func trending() async throws -> [SearchTrendingWord]
    /// Completions for what has been typed so far.
    func suggestions(for term: String) async throws -> [String]
    /// 综合: matching uploaders, seasons and the first page of videos, in one request.
    func overview(_ keyword: String) async throws -> SearchOverviewResults
    func videos(_ keyword: String, order: VideoSearchOrder, duration: VideoSearchDuration, page: Int) async throws -> SearchResultPage<VideoCard>
    /// 番剧 and 国创.
    func bangumi(_ keyword: String, page: Int) async throws -> SearchResultPage<SeasonResult>
    /// 影视: films, series, documentaries, variety shows.
    func films(_ keyword: String, page: Int) async throws -> SearchResultPage<SeasonResult>
    func liveRooms(_ keyword: String, page: Int) async throws -> SearchResultPage<LiveRoomCard>
    func users(_ keyword: String, page: Int) async throws -> SearchResultPage<SearchUser>
}

// MARK: - Models

/// One 热搜 entry.
struct SearchTrendingWord: Identifiable, Hashable, Sendable {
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
struct SearchResultPage<Item: Sendable>: Sendable {
    let items: [Item]
    let hasMore: Bool
}

/// The first page of 综合.
struct SearchOverviewResults: Sendable {
    let users: [SearchUser]
    /// 番剧 first, then 影视.
    let seasons: [SeasonResult]
    let videos: SearchResultPage<VideoCard>
}

// MARK: - Real

struct RealSearchService: SearchService {
    let client: BiliClient

    func trending() async throws -> [SearchTrendingWord] {
        try await client.trendingSearches().map(SearchTrendingWord.init)
    }

    func suggestions(for term: String) async throws -> [String] {
        try await client.searchSuggestions(term)
    }

    func overview(_ keyword: String) async throws -> SearchOverviewResults {
        let all = try await client.searchAll(keyword)
        return SearchOverviewResults(users: all.users.map(SearchUser.init), seasons: all.bangumi + all.films,
                              videos: SearchResultPage(items: all.videos.cards, hasMore: all.videos.numPages > 1))
    }

    func videos(_ keyword: String, order: VideoSearchOrder, duration: VideoSearchDuration, page: Int) async throws -> SearchResultPage<VideoCard> {
        let result = try await client.searchVideos(keyword, order: order, duration: duration, page: page)
        return SearchResultPage(items: result.cards, hasMore: result.page < result.numPages)
    }

    func bangumi(_ keyword: String, page: Int) async throws -> SearchResultPage<SeasonResult> {
        let result = try await client.searchBangumi(keyword, page: page)
        return SearchResultPage(items: result.seasons, hasMore: result.page < result.numPages)
    }

    func films(_ keyword: String, page: Int) async throws -> SearchResultPage<SeasonResult> {
        let result = try await client.searchFilms(keyword, page: page)
        return SearchResultPage(items: result.seasons, hasMore: result.page < result.numPages)
    }

    func liveRooms(_ keyword: String, page: Int) async throws -> SearchResultPage<LiveRoomCard> {
        let result = try await client.searchLiveRooms(keyword, page: page)
        return SearchResultPage(items: result.rooms, hasMore: result.page < result.numPages)
    }

    func users(_ keyword: String, page: Int) async throws -> SearchResultPage<SearchUser> {
        let result = try await client.searchUsers(keyword, page: page)
        return SearchResultPage(items: result.users.map(SearchUser.init), hasMore: result.page < result.numPages)
    }
}

private extension SearchTrendingWord {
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
    func trending() async throws -> [SearchTrendingWord] {
        try await MockState.gate()
        return MockState.isEmpty ? [] : MockCatalog.searchTrendingWords
    }

    func suggestions(for term: String) async throws -> [String] {
        try await MockState.gate()
        return MockState.isEmpty ? [] : MockCatalog.searchSuggestions(for: term)
    }

    func overview(_ keyword: String) async throws -> SearchOverviewResults {
        try await MockState.gate()
        guard !MockState.isEmpty else { return SearchOverviewResults(users: [], seasons: [], videos: SearchResultPage(items: [], hasMore: false)) }
        return SearchOverviewResults(users: Array(MockCatalog.searchUsers.prefix(3)),
                              seasons: Array(MockCatalog.searchBangumi.prefix(4) + MockCatalog.searchFilms.prefix(4)),
                              videos: MockCatalog.searchVideos(order: .relevance, duration: .all, page: 1))
    }

    func videos(_ keyword: String, order: VideoSearchOrder, duration: VideoSearchDuration, page: Int) async throws -> SearchResultPage<VideoCard> {
        try await MockState.gate()
        return MockState.isEmpty ? SearchResultPage(items: [], hasMore: false) : MockCatalog.searchVideos(order: order, duration: duration, page: page)
    }

    func bangumi(_ keyword: String, page: Int) async throws -> SearchResultPage<SeasonResult> {
        try await MockState.gate()
        return SearchResultPage(items: MockState.isEmpty ? [] : MockCatalog.searchBangumi, hasMore: false)
    }

    func films(_ keyword: String, page: Int) async throws -> SearchResultPage<SeasonResult> {
        try await MockState.gate()
        return SearchResultPage(items: MockState.isEmpty ? [] : MockCatalog.searchFilms, hasMore: false)
    }

    func liveRooms(_ keyword: String, page: Int) async throws -> SearchResultPage<LiveRoomCard> {
        try await MockState.gate()
        return MockState.isEmpty ? SearchResultPage(items: [], hasMore: false) : MockCatalog.searchLiveRooms(page: page)
    }

    func users(_ keyword: String, page: Int) async throws -> SearchResultPage<SearchUser> {
        try await MockState.gate()
        return SearchResultPage(items: MockState.isEmpty ? [] : MockCatalog.searchUsers, hasMore: false)
    }
}
