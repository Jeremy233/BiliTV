import Foundation
import Observation
import BiliKit

/// Everything the home screen shows, each section loaded on its own, and the page the sections make
/// in the order 设置 › 首页 gives them (`plan`).
///
/// The page shows a section only once every section above it has loaded. A section that arrived
/// after the sections below it were already on screen pushed them down while focus was in them: at
/// launch the recommendations came in before the shelves, Down went straight into the grid, and the
/// shelves then appeared above it, throwing the page back up.
@MainActor @Observable
final class HomeModel {
    /// The page as it can be shown now.
    struct Plan: Equatable {
        enum Top: Equatable {
            /// The first row is not known yet: the hero's placeholder, and nothing under it.
            case loading
            /// This section is the first row, under the hero.
            case lead(HomeSection)
            /// Rows only, without a hero: the only section with anything in it is 正在直播.
            case none
            case empty
            case failed(String)
        }

        enum Grid: Equatable {
            /// 为你推荐: every recommendation.
            case all
            /// 更多推荐: those the first row has not taken.
            case rest
        }

        var top: Top = .loading
        /// The sections under the first row, in order. 为你推荐 among them is a row.
        var rows: [HomeSection] = []
        /// A section still loading: its placeholder comes after `rows`, and nothing after it yet.
        var waiting: HomeSection?
        /// The section closing the page as a grid that goes on and on: 为你推荐 when it is last.
        var grid: Grid?

        /// There is a first row, with the hero over it.
        var leads: Bool {
            if case .lead = top { true } else { false }
        }
    }

    /// How many recommendations the first row takes when 为你推荐 leads (SPEC 6.1).
    static let firstRowRecommendations = 8
    /// How many a row of recommendations shows, when 为你推荐 is not last.
    static let rowRecommendations = 12
    /// How long the page waits for a section before it shows the ones after it without it.
    /// `-homePatience <seconds>` changes it, for tests.
    static let patience: Duration = .seconds(LaunchOptions.value("-homePatience").flatMap(Double.init) ?? 5)

    private(set) var resume: [HomeStageItem] = []
    private(set) var following: [VideoCard] = []
    private(set) var watchLater: [VideoCard] = []
    private(set) var watchLaterTotal = 0
    private(set) var live: [LiveRoomCard] = []
    private(set) var details: [String: HomeStageDetails] = [:]
    private(set) var dismissed: Set<String> = []
    /// Counts 换一批, so a new batch in the first row can fade in over the old one.
    private(set) var batch = 0
    let feed: FeedModel

    /// The sections on the page, in order: the layout's, or only 为你推荐 while nobody is signed in.
    private(set) var sections: [HomeSection] = HomeLayout.standard.sections
    /// Sections whose load has finished, well or not. 为你推荐 is settled by its feed.
    private var finished: Set<HomeSection> = []
    /// Sections the page stopped waiting for (`patience`). They are left out until `revealLate()`.
    private var late: Set<HomeSection> = []
    @ObservationIgnored private var tasks: [HomeSection: Task<Void, Never>] = [:]
    @ObservationIgnored private var limits: [HomeSection: Task<Void, Never>] = [:]

    private let service: any HomeService
    @ObservationIgnored private var layout: [HomeSection] = HomeLayout.standard.sections
    private var loggedIn = false
    /// The account state the screen asked for last.
    @ObservationIgnored private var requested: Bool?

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

    // MARK: - The page

    var plan: Plan {
        var plan = Plan()
        var lead: HomeSection?
        for section in sections where !late.contains(section) {
            guard isSettled(section) else {
                // Until the first row is known, nothing under the hero's placeholder.
                guard lead != nil else { return Plan(top: .loading) }
                plan.waiting = section
                break
            }
            if section == .recommended, section == sections.last {
                // The grid closes the page; leading, it also gives the first row its first cards.
                if lead == nil, feed.hasCards {
                    lead = section
                    plan.grid = .rest
                } else {
                    plan.grid = .all
                }
                continue
            }
            guard hasItems(section) else { continue }
            if lead == nil, section.canLead { lead = section } else { plan.rows.append(section) }
        }
        if let lead {
            plan.top = .lead(lead)
        } else if plan.waiting == nil {
            if case let .failed(message) = feed.phase, sections.contains(.recommended), !feed.hasCards {
                plan.top = .failed(message)
                plan.grid = nil
            } else if plan.rows.isEmpty {
                plan.top = .empty
                plan.grid = nil
            } else {
                plan.top = .none
            }
        }
        return plan
    }

    /// The items of the first row, when `section` leads.
    func leadItems(_ section: HomeSection) -> [HomeStageItem] {
        switch section {
        case .resume: resume
        case .following: following.map(HomeStageItem.init)
        case .watchLater: watchLater.map(HomeStageItem.init)
        case .recommended: recommendations.prefix(Self.firstRowRecommendations).map(HomeStageItem.init)
        case .live: []
        }
    }

    /// The first row's items now, or none while there is no first row.
    var leadItems: [HomeStageItem] {
        guard case let .lead(section) = plan.top else { return [] }
        return leadItems(section)
    }

    /// 为你推荐 as a row, when it is not last.
    var rowRecommendations: [VideoCard] { Array(recommendations.prefix(Self.rowRecommendations)) }

    /// The recommendation grid: every recommendation, or those the first row has not taken.
    var gridCards: [VideoCard] {
        switch plan.grid {
        case .all: recommendations
        case .rest: Array(recommendations.dropFirst(Self.firstRowRecommendations))
        case nil: []
        }
    }

    /// Recommendations without the ones marked 不感兴趣.
    private var recommendations: [VideoCard] {
        dismissed.isEmpty ? feed.cards : feed.cards.filter { !dismissed.contains($0.bvid) }
    }

    private func isSettled(_ section: HomeSection) -> Bool {
        guard section == .recommended else { return finished.contains(section) }
        if feed.hasCards { return true }
        switch feed.phase {
        case .idle, .loading: return false
        case .loaded, .needsLogin, .failed: return true
        }
    }

    private func hasItems(_ section: HomeSection) -> Bool {
        switch section {
        case .resume: !resume.isEmpty
        case .following: !following.isEmpty
        case .watchLater: !watchLater.isEmpty
        case .live: !live.isEmpty
        case .recommended: feed.hasCards
        }
    }

    /// A section the page stopped waiting for has arrived since (`revealLate()`).
    var hasLateArrivals: Bool { late.contains(where: isSettled) }

    /// Sections that arrived after the page stopped waiting for them take their places. Call it
    /// while focus is in the first row: the rows that come in then are all below it.
    func revealLate() {
        guard hasLateArrivals else { return }
        late = late.filter { !isSettled($0) }
    }

    // MARK: - Loading

    /// Loads the page for the account state, once per state: coming back to the tab keeps what is on
    /// screen. Only a change of account state cancels a load under way.
    func load(loggedIn: Bool, layout: [HomeSection]) {
        self.layout = layout
        guard requested != loggedIn else { return use(layout) }
        let fresh = requested != nil
        requested = loggedIn
        self.loggedIn = loggedIn
        start(fresh: fresh)
    }

    /// The layout changed in 设置: the page follows it, and loads the sections it had not loaded.
    func use(_ layout: [HomeSection]) {
        self.layout = layout
        let next = visible(layout)
        if next != sections { sections = next }
        for section in sections where tasks[section] == nil && !isSettled(section) {
            begin(section, fresh: false)
        }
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

    /// After playback: the progress in 继续观看, from the history the player has just written. Items
    /// keep their place, so focus stays on the card the player closed into.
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

    /// 不感兴趣: the card leaves the page at once, and the next one takes its place.
    func dismiss(_ card: VideoCard) {
        dismissed.insert(card.bvid)
    }

    /// Tells the server about a 不感兴趣. Signed out there is nobody to tell; the card is gone all the same.
    func reportNotInterested(_ card: VideoCard) async throws {
        guard loggedIn else { return }
        try await service.markNotInterested(card)
    }

    private func visible(_ layout: [HomeSection]) -> [HomeSection] {
        loggedIn ? layout : [.recommended]
    }

    private func start(fresh: Bool) {
        for task in tasks.values { task.cancel() }
        for task in limits.values { task.cancel() }
        tasks = [:]
        limits = [:]
        resume = []
        following = []
        watchLater = []
        watchLaterTotal = 0
        live = []
        details = [:]
        finished = []
        late = []
        sections = visible(layout)
        for section in sections { begin(section, fresh: fresh) }
    }

    private func begin(_ section: HomeSection, fresh: Bool) {
        tasks[section] = Task { [weak self] in await self?.fetch(section, fresh: fresh) }
        limits[section] = Task { [weak self] in
            try? await Task.sleep(for: Self.patience)
            guard let self, !Task.isCancelled, !isSettled(section) else { return }
            late.insert(section)
        }
    }

    /// The sections other than 为你推荐 are extras: one that fails stays hidden instead of failing the page.
    private func fetch(_ section: HomeSection, fresh: Bool) async {
        switch section {
        case .resume:
            let items = try? await service.continueWatching()
            guard !Task.isCancelled else { return }
            resume = items ?? []
        case .following:
            let cards = try? await service.followedVideos()
            guard !Task.isCancelled else { return }
            following = cards ?? []
        case .watchLater:
            let page = try? await service.watchLater()
            guard !Task.isCancelled else { return }
            watchLater = page?.cards ?? []
            watchLaterTotal = page?.total ?? 0
        case .live:
            let rooms = try? await service.liveNow()
            guard !Task.isCancelled else { return }
            live = rooms ?? []
        case .recommended:
            if fresh { await feed.reload() } else { await feed.loadIfNeeded() }
            guard !Task.isCancelled else { return }
        }
        finished.insert(section)
        tasks[section] = nil
        limits[section]?.cancel()
        limits[section] = nil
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
