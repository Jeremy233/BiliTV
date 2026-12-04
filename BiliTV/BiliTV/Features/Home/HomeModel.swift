import Foundation
import Observation
import BiliKit

/// Everything the home screen shows, loaded in parallel. The first row holds what there is to resume;
/// when there is nothing (or nobody is signed in) it holds the first recommendations instead.
@MainActor @Observable
final class HomeModel {
    enum FirstRow {
        case loading
        case resume([HomeStageItem])
        case recommended([HomeStageItem])
        case empty
        case failed(String)

        enum Phase { case loading, resume, recommended, empty, failed }

        /// Which case this is, so the screen can fade from one to another.
        var phase: Phase {
            switch self {
            case .loading: .loading
            case .resume: .resume
            case .recommended: .recommended
            case .empty: .empty
            case .failed: .failed
            }
        }

        var items: [HomeStageItem] {
            switch self {
            case let .resume(items), let .recommended(items): items
            case .loading, .empty, .failed: []
            }
        }
    }

    /// How many recommendations the first row borrows when there is nothing to resume (SPEC 6.1).
    static let firstRowRecommendations = 8

    private(set) var resume: [HomeStageItem] = []
    private(set) var resumeLoaded = false
    private(set) var following: [VideoCard] = []
    private(set) var watchLater: [VideoCard] = []
    private(set) var watchLaterTotal = 0
    private(set) var live: [LiveRoomCard] = []
    private(set) var details: [String: HomeStageDetails] = [:]
    private(set) var dismissed: Set<String> = []
    /// Counts 换一批, so a new batch in the first row can fade in over the old one.
    private(set) var batch = 0
    let feed: FeedModel

    private let service: any HomeService
    private var loggedIn = false
    /// The account state the screen asked for last.
    private var requested: Bool?
    private var loading: Task<Void, Never>?

    init(service: any HomeService) {
        self.service = service
        // The site counts every page and every 换一批 up, and answers each count with a new batch.
        let counter = RefreshCounter()
        feed = FeedModel { _ in
            let refresh = await counter.next()
            do {
                return (try await service.recommended(refresh: refresh), .index(refresh + 1))
            } catch let error as BiliError {
                throw HomeLoadError(error)
            }
        }
    }

    var firstRow: FirstRow {
        if !resume.isEmpty { return .resume(resume) }
        if loggedIn && !resumeLoaded { return .loading }
        let borrowed = recommendations.prefix(Self.firstRowRecommendations).map(HomeStageItem.init)
        if !borrowed.isEmpty { return .recommended(borrowed) }
        switch feed.phase {
        case .idle, .loading: return .loading
        case .failed(let message): return .failed(message)
        case .loaded, .needsLogin: return .empty
        }
    }

    /// The recommendation grid: what the first row has not borrowed. Empty until the first row knows
    /// whether it borrows, so the grid does not shift once the history arrives.
    var gridCards: [VideoCard] {
        guard !loggedIn || resumeLoaded else { return [] }
        return Array(recommendations.dropFirst(resume.isEmpty ? Self.firstRowRecommendations : 0))
    }

    /// Recommendations without the ones marked 不感兴趣.
    private var recommendations: [VideoCard] {
        dismissed.isEmpty ? feed.cards : feed.cards.filter { !dismissed.contains($0.bvid) }
    }

    /// Loads everything for the account state, once per state: coming back to the tab keeps what is
    /// on screen. Signed out, only the recommendations load. Only a change of account state cancels a
    /// load under way.
    func load(loggedIn: Bool) {
        guard requested != loggedIn else { return }
        let fresh = requested != nil
        requested = loggedIn
        self.loggedIn = loggedIn
        start(fresh: fresh)
    }

    /// 重试: everything again.
    func reload() {
        start(fresh: true)
    }

    /// 换一批: a new batch of recommendations.
    func shuffle() async {
        dismissed = []
        await feed.reload()
        batch += 1
    }

    /// After playback: the progress in the first row, from the history the player has just written.
    /// Items keep their place, so focus stays on the card the player closed into.
    func refreshProgress() async {
        guard loggedIn, !resume.isEmpty, let newer = try? await service.continueWatching() else { return }
        let byID = Dictionary(newer.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        resume = resume.map { item in byID[item.id].map(item.updated(from:)) ?? item }
    }

    /// The 合集 and play count of a video in the first row, fetched once.
    func loadDetails(for item: HomeStageItem) async {
        guard case .video = item.target, details[item.id] == nil,
              let loaded = try? await service.details(bvid: item.id) else { return }
        details[item.id] = loaded
    }

    /// 不感兴趣: the card leaves the first row or the grid at once, and the next one takes its place.
    func dismiss(_ card: VideoCard) {
        dismissed.insert(card.bvid)
    }

    /// Tells the server about a 不感兴趣. Signed out there is nobody to tell; the card is gone all the same.
    func reportNotInterested(_ card: VideoCard) async throws {
        guard loggedIn else { return }
        try await service.markNotInterested(card)
    }

    private func start(fresh: Bool) {
        loading?.cancel()
        loading = Task { await fetch(fresh: fresh) }
    }

    private func fetch(fresh: Bool) async {
        resume = []
        resumeLoaded = !loggedIn
        details = [:]
        following = []
        watchLater = []
        watchLaterTotal = 0
        live = []
        guard loggedIn else { return await loadRecommendations(fresh: fresh) }
        async let resumeLoad: Void = loadResume()
        async let shelves: Void = loadShelves()
        async let recommendations: Void = loadRecommendations(fresh: fresh)
        _ = await (resumeLoad, shelves, recommendations)
    }

    private func loadRecommendations(fresh: Bool) async {
        if fresh { await feed.reload() } else { await feed.loadIfNeeded() }
    }

    private func loadResume() async {
        let items = try? await service.continueWatching()
        guard !Task.isCancelled else { return }
        resume = items ?? []
        resumeLoaded = true
    }

    /// The shelves are extras: one that fails stays hidden instead of failing the screen.
    private func loadShelves() async {
        async let following = try? await service.followedVideos()
        async let later = try? await service.watchLater()
        async let live = try? await service.liveNow()
        let loaded = await (following, later, live)
        guard !Task.isCancelled else { return }
        self.following = loaded.0 ?? []
        watchLater = loaded.1?.cards ?? []
        watchLaterTotal = loaded.1?.total ?? 0
        self.live = loaded.2 ?? []
    }
}

/// A failed load as the screen says it: the reason and its code ("模拟的加载失败（-500）").
private struct HomeLoadError: LocalizedError {
    let errorDescription: String?

    init(_ error: BiliError) { errorDescription = actionErrorText(error) }
}

/// Counts recommendation requests up, across pages and refreshes.
private actor RefreshCounter {
    private var value = 0

    func next() -> Int {
        value += 1
        return value
    }
}
