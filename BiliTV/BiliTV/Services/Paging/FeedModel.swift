import Foundation
import Observation
import BiliKit

/// Where the next page of a feed starts; each endpoint pages differently.
enum PageToken: Sendable {
    case index(Int)
    case offset(String)
    case history(HistoryCursor)
    case page(Int)

    var index: Int? { if case let .index(i) = self { i } else { nil } }
    var offset: String? { if case let .offset(o) = self { o } else { nil } }
    var historyCursor: HistoryCursor? { if case let .history(c) = self { c } else { nil } }
    var page: Int? { if case let .page(p) = self { p } else { nil } }
}

/// A paged list of videos: first load, infinite scroll, error / not-logged-in states.
@MainActor @Observable
final class FeedModel {
    typealias Loader = @Sendable (PageToken?) async throws -> (cards: [VideoCard], next: PageToken?)

    enum Phase: Equatable {
        case idle, loading, loaded, needsLogin
        case failed(String)
    }

    private(set) var cards: [VideoCard] = []
    private(set) var phase: Phase = .idle
    private(set) var isLoadingMore = false
    private var next: PageToken?
    private var seen = Set<String>()
    private let loader: Loader

    init(loader: @escaping Loader) { self.loader = loader }

    var hasMore: Bool { next != nil }

    func loadIfNeeded() async {
        switch phase {
        case .idle, .needsLogin: await reload()
        default: break
        }
    }

    func reload() async {
        phase = .loading
        do {
            let r = try await loader(nil)
            seen = []
            cards = unique(r.cards)
            next = r.next
            phase = .loaded
        } catch is CancellationError {
            if phase == .loading { phase = .idle }
        } catch {
            phase = Self.phase(for: error)
        }
    }

    /// Call when `card` appears; loads the next page once the user is near the end.
    func loadMore(after card: VideoCard) async {
        guard let next, !isLoadingMore, phase == .loaded,
              let i = cards.firstIndex(of: card), i >= cards.count - 8 else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let r = try await loader(next)
            cards += unique(r.cards)
            self.next = r.next
        } catch {
            // Keep what we have; the next scroll retries.
        }
    }

    private func unique(_ new: [VideoCard]) -> [VideoCard] {
        new.filter { seen.insert($0.bvid).inserted }
    }

    static func phase(for error: Error) -> Phase {
        if let b = error as? BiliError, b.isNotLoggedIn { return .needsLogin }
        return .failed((error as? BiliError)?.description ?? error.localizedDescription)
    }
}
