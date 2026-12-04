import SwiftUI
import BiliKit

/// Everything one channel of 番剧影视 shows. Loaded when the channel is first shown and kept while
/// the app runs.
@MainActor @Observable
final class PGCChannelModel {
    enum Phase: Equatable { case idle, loading, loaded, failed(String) }

    let channel: PGCChannel
    private(set) var phase: Phase = .idle
    private(set) var banners: [PGCBanner] = []
    private(set) var ranking: [PGCSeasonCard] = []
    private(set) var recommended: [PGCSeasonCard] = []
    private(set) var today: PGCTimelineDay?
    private(set) var follows: [PGCFollowItem] = []
    /// Details of featured seasons, by banner id.
    private(set) var details: [String: PGCSeason] = [:]
    /// Follow state of featured seasons, by banner id.
    var follow: [String: PGCFollowState] = [:]
    /// The featured season on stage.
    var featured = 0
    /// The first answer about 我的追番 is in (or there is no account). The page waits for it as well
    /// as for the rest, so the shelf never comes in above the others and pushes them down.
    private(set) var followsSettled = false

    @ObservationIgnored private var followsMID: Int?
    @ObservationIgnored private var followsLoaded = false

    init(channel: PGCChannel) { self.channel = channel }

    var currentBanner: PGCBanner? { banners.indices.contains(featured) ? banners[featured] : nil }
    var hasContent: Bool { !banners.isEmpty || !ranking.isEmpty || !recommended.isEmpty || !follows.isEmpty }

    /// The key art of a featured season, at the size the hero shows it. 番剧 and 国创 send 16:9 art
    /// with their banners; the other channels send strips about 4:1, which a 16:9 hero would crop to
    /// their middle and blow up, so those use the season's own 16:9 art once its details are in.
    func art(for banner: PGCBanner) -> URL? {
        if channel.hasTimeline { return PGCText.image(banner.image, width: 1600, height: 900) }
        guard let season = details[banner.id] else { return nil }
        return PGCText.image(season.horizontalCover ?? banner.image, width: 1600, height: 900)
    }

    var currentArt: URL? { currentBanner.flatMap(art(for:)) }

    /// Loads the channel the first time it is shown (and again after a load was interrupted).
    func loadIfNeeded(_ services: AppServices) async {
        if phase == .idle { await load(services) }
    }

    /// Brings 我的追番 in line with the account: loads it for the signed-in user, hides it otherwise.
    func syncFollows(_ services: AppServices, mid: Int?) async {
        guard followsMID != mid || !followsLoaded else { return }
        if followsLoaded {
            // Another account (or none): the featured details carry the old one's follow state and progress.
            details = [:]
            follow = [:]
        }
        await loadFollows(services, mid: mid)
    }

    func reload(_ services: AppServices, mid: Int?) async {
        phase = .idle
        followsLoaded = false
        await loadIfNeeded(services)
        await syncFollows(services, mid: mid)
    }

    private func load(_ services: AppServices) async {
        phase = .loading
        let pgc = services.pgc, channel = channel
        async let banners = attempt { try await pgc.banners(channel) }
        async let ranking = attempt { try await pgc.ranking(channel) }
        async let feed = attempt { try await pgc.recommended(channel, cursor: 0) }
        async let timeline = attempt { () async throws -> [PGCTimelineDay] in
            guard channel.hasTimeline else { return [] }
            return try await pgc.timeline(channel)
        }
        let (b, r, f, t) = await (banners, ranking, feed, timeline)
        // The first featured season's details decide its art and its buttons: the page appears with
        // them rather than changing its play button a moment later.
        if let first = (try? b.get())?.first { await details(for: first, services) }
        guard !Task.isCancelled else { phase = .idle; return }
        self.banners = (try? b.get()) ?? []
        self.ranking = (try? r.get()) ?? []
        self.recommended = (try? f.get())?.cards ?? []
        self.today = (try? t.get())?.first(where: \.isToday)
        featured = 0
        let failures = [b.failure, r.failure, f.failure].compactMap { $0 }
        phase = failures.count == 3 ? .failed(actionErrorText(failures[0])) : .loaded
    }

    private func loadFollows(_ services: AppServices, mid: Int?) async {
        followsMID = mid
        followsLoaded = false
        defer { followsSettled = true }
        guard let mid else {
            follows = []
            followsLoaded = true
            return
        }
        let kind: PGCFollowKind = channel == .anime || channel == .guochuang ? .anime : .drama
        // On failure the shelf stays hidden and the next visit tries again.
        guard let page = try? await services.pgc.followList(mid: mid, kind: kind, status: nil, page: 1) else { return }
        followsLoaded = true
        // Seasons being watched or saved for later, of this channel; finished ones stay in 追番追剧.
        follows = page.items.filter { $0.status != .watched && ($0.card.seasonType ?? channel.rawValue) == channel.rawValue }
    }

    /// The featured season's details: its rating, year and genres, whether it plays, and the follow state.
    @discardableResult
    func details(for banner: PGCBanner, _ services: AppServices) async -> PGCSeason? {
        if let cached = details[banner.id] { return cached }
        let ref: SeasonRef = banner.seasonID.map(SeasonRef.season) ?? .episode(banner.episodeID ?? 0)
        guard let season = try? await services.pgc.season(ref) else { return nil }
        details[banner.id] = season
        if follow[banner.id] == nil { follow[banner.id] = PGCFollowState(season.user) }
        return season
    }

    /// Moves the stage by `delta` featured seasons, wrapping around.
    func advance(_ delta: Int) {
        guard !banners.isEmpty else { return }
        featured = (featured + delta + banners.count) % banners.count
    }
}

private func attempt<T>(_ work: () async throws -> T) async -> Result<T, Error> {
    do { return .success(try await work()) } catch { return .failure(error) }
}

private extension Result {
    var failure: Failure? { if case let .failure(error) = self { error } else { nil } }
}
