import SwiftUI
import Observation
import BiliKit

/// One uploader's page: the profile, 投稿 in the chosen order, and 合集和系列.
///
/// Made with the page, and handed the service by its first load: a state value assigned at the
/// start of a pushed page's `.task` can be lost, and the page then shows nothing.
@MainActor @Observable
final class UploaderModel {
    enum Phase {
        case loading
        case loaded(UploaderProfile)
        case failed(String)
    }

    let mid: Int
    private(set) var phase: Phase = .loading
    /// Added to the follower count after following or unfollowing here.
    var followerChange = 0
    private(set) var order: SpaceVideoOrder = .newest
    /// Nil until the first load.
    private(set) var videos: SearchPagedList<VideoCard, SpaceVideoCursor>?
    private(set) var collections: SearchPagedList<UploaderCollection, Int>?

    @ObservationIgnored private var service: (any UploaderService)?

    init(mid: Int) { self.mid = mid }

    var profile: UploaderProfile? {
        if case .loaded(let profile) = phase { profile } else { nil }
    }

    func loadIfNeeded(service: any UploaderService) async {
        if self.service == nil {
            self.service = service
            videos = Self.videoList(mid: mid, order: order, service: service)
            collections = SearchPagedList { [mid] page in
                let result = try await service.collections(mid: mid, page: page ?? 1)
                return (result.collections, result.nextPage)
            }
        }
        guard profile == nil else { return }
        if case .failed = phase { withAnimation(Theme.Motion.fade) { phase = .loading } }
        do {
            let profile = try await service.profile(mid: mid)
            // The profile fades in over its placeholders (SPEC 3.5).
            withAnimation(Theme.Motion.fade) { phase = .loaded(profile) }
        } catch {
            if !Task.isCancelled { withAnimation(Theme.Motion.fade) { phase = .failed(searchLoadErrorText(error)) } }
        }
    }

    /// Changes the order of 投稿 and starts the list over.
    func sort(by order: SpaceVideoOrder) {
        guard order != self.order, let service else { return }
        self.order = order
        videos = Self.videoList(mid: mid, order: order, service: service)
    }

    private static func videoList(mid: Int, order: SpaceVideoOrder, service: any UploaderService) -> SearchPagedList<VideoCard, SpaceVideoCursor> {
        SearchPagedList { cursor in
            let page = try await service.videos(mid: mid, order: order, after: cursor)
            return (page.cards, page.next)
        }
    }
}
