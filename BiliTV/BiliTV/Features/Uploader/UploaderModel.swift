import Foundation
import Observation
import BiliKit

/// One uploader's page: the profile, 投稿 in the chosen order, and 合集和系列.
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
    private(set) var videos: SearchPagedList<VideoCard, SpaceVideoCursor>
    let collections: SearchPagedList<UploaderCollection, Int>

    @ObservationIgnored private let service: any UploaderService

    init(mid: Int, service: any UploaderService) {
        self.mid = mid
        self.service = service
        videos = Self.videoList(mid: mid, order: .newest, service: service)
        collections = SearchPagedList { page in
            let result = try await service.collections(mid: mid, page: page ?? 1)
            return (result.collections, result.nextPage)
        }
    }

    var profile: UploaderProfile? {
        if case .loaded(let profile) = phase { profile } else { nil }
    }

    func loadIfNeeded() async {
        guard profile == nil else { return }
        phase = .loading
        do {
            phase = .loaded(try await service.profile(mid: mid))
        } catch {
            if !Task.isCancelled { phase = .failed(searchLoadErrorText(error)) }
        }
    }

    /// Changes the order of 投稿 and starts the list over.
    func sort(by order: SpaceVideoOrder) {
        guard order != self.order else { return }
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
