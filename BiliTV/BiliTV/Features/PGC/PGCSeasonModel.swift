import SwiftUI
import BiliKit

/// What the season page shows: the season, what its primary button plays and whether it may,
/// and the related seasons.
@MainActor @Observable
final class PGCSeasonModel {
    enum Phase: Equatable { case loading, loaded, failed(String) }

    private(set) var phase: Phase = .loading
    private(set) var season: PGCSeason?
    private(set) var related: [PGCSeasonCard] = []
    /// What the play URL said about the primary episode; nil when it plays or was not asked.
    private(set) var probed: PGCPlaybackError?
    private(set) var isLoggedIn = false
    private(set) var preferred: Int?
    var follow = PGCFollowState()

    var plan: PGCSeasonPlan? {
        season.map { PGCSeasonPlan(season: $0, isLoggedIn: isLoggedIn, probed: probed, preferred: preferred) }
    }

    /// Loads the season, then (when the data alone cannot tell) asks the play URL whether the
    /// primary episode plays, so the page appears with a button that is already right.
    func load(_ ref: SeasonRef, _ services: AppServices, isLoggedIn: Bool) async {
        if season == nil { phase = .loading }
        let pgc = services.pgc
        do {
            let season = try await pgc.season(ref)
            let preferred: Int? = if case let .episode(id) = ref { id } else { nil }
            let plan = PGCSeasonPlan(season: season, isLoggedIn: isLoggedIn, preferred: preferred)
            var probed: PGCPlaybackError?
            if plan.needsProbe, let id = plan.episode?.id {
                probed = await Self.ask(pgc, episodeID: id)
            }
            guard !Task.isCancelled else { return }
            // Everything at once, fading in over the skeleton or the season it replaces (SPEC 3.5).
            withAnimation(Theme.Motion.fade) {
                self.isLoggedIn = isLoggedIn
                self.preferred = preferred
                self.probed = probed
                self.season = season
                follow = PGCFollowState(season.user)
                phase = .loaded
            }
            // The last row, below the first screen: it may come in a moment later.
            let related = (try? await pgc.related(seasonID: season.seasonID)) ?? []
            guard !Task.isCancelled else { return }
            withAnimation(Theme.Motion.fade) { self.related = related }
        } catch {
            guard !Task.isCancelled, season == nil else { return }
            withAnimation(Theme.Motion.fade) { phase = .failed(actionErrorText(error)) }
        }
    }

    /// The play URL's verdict, or nil when it plays, fails, or takes longer than 2.5 seconds; the
    /// player then reports whatever happens.
    private static func ask(_ pgc: any PGCService, episodeID: Int) async -> PGCPlaybackError? {
        await withTaskGroup(of: PGCPlaybackError?.self) { group in
            group.addTask { (try? await pgc.refusal(episodeID: episodeID)) ?? nil }
            group.addTask { try? await Task.sleep(for: .seconds(2.5)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// Why this episode will not play here, as far as the page knows: the season data, the play
    /// URL's answer for the primary episode, and what that answer says about similar episodes.
    func refusal(for episode: PGCEpisode) -> PGCPlaybackError? {
        guard let season else { return nil }
        if let known = PGCSeasonPlan.knownRefusal(season, episode: episode, isLoggedIn: isLoggedIn) { return known }
        guard let probed, season.episodes.contains(episode) else { return nil }
        switch probed {
        case .membershipRequired: return episode.access == .membership ? probed : nil
        case .paymentRequired: return episode.access == .paid ? probed : nil
        case .regionLocked, .drmProtected: return probed
        case .notYetPublished: return episode.id == plan?.episode?.id ? probed : nil
        }
    }
}
