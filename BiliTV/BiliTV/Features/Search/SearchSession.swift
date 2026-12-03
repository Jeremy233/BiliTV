import Foundation
import Observation
import BiliKit

/// The kinds of result, in the order of the segmented control. Raw values are what
/// `-searchSegment` takes.
enum SearchSegment: String, CaseIterable, Hashable {
    case all, video, bangumi, film, live, user

    var title: String {
        switch self {
        case .all: "综合"
        case .video: "视频"
        case .bangumi: "番剧"
        case .film: "影视"
        case .live: "直播"
        case .user: "UP 主"
        }
    }
}

/// Everything found for one keyword. Each kind loads the first time it is shown and keeps its pages
/// and the item that last had focus, so switching segments back and forth loses nothing.
@MainActor @Observable
final class SearchSession {
    let keyword: String
    /// 综合: the uploaders and seasons that came with its first page of videos.
    let overviewExtras = OverviewExtras()
    let overview: PagedList<VideoCard, Int>
    private(set) var videos: PagedList<VideoCard, Int>
    private(set) var order: VideoSearchOrder = .relevance
    private(set) var duration: VideoSearchDuration = .all
    let bangumi: PagedList<SeasonResult, Int>
    let films: PagedList<SeasonResult, Int>
    let live: PagedList<LiveRoomCard, Int>
    let users: PagedList<SearchUser, Int>
    /// The result that last had focus, per segment.
    var lastFocused: [SearchSegment: ResultFocus] = [:]

    @ObservationIgnored private let service: any SearchService

    init(keyword: String, service: any SearchService) {
        self.keyword = keyword
        self.service = service
        let extras = overviewExtras
        overview = PagedList { page in
            guard let page else {
                let first = try await service.overview(keyword)
                await MainActor.run { extras.users = first.users; extras.seasons = first.seasons }
                return (first.videos.items, first.videos.hasMore ? 2 : nil)
            }
            let more = try await service.videos(keyword, order: .relevance, duration: .all, page: page)
            return (more.items, more.hasMore ? page + 1 : nil)
        }
        videos = Self.videoList(keyword, order: .relevance, duration: .all, service: service)
        bangumi = PagedList { page in
            let result = try await service.bangumi(keyword, page: page ?? 1)
            return (result.items, result.hasMore ? (page ?? 1) + 1 : nil)
        }
        films = PagedList { page in
            let result = try await service.films(keyword, page: page ?? 1)
            return (result.items, result.hasMore ? (page ?? 1) + 1 : nil)
        }
        live = PagedList { page in
            let result = try await service.liveRooms(keyword, page: page ?? 1)
            return (result.items, result.hasMore ? (page ?? 1) + 1 : nil)
        }
        users = PagedList { page in
            let result = try await service.users(keyword, page: page ?? 1)
            return (result.items, result.hasMore ? (page ?? 1) + 1 : nil)
        }
    }

    /// Changes the sort order or the duration filter of 视频 and starts over.
    func filterVideos(order: VideoSearchOrder, duration: VideoSearchDuration) {
        guard order != self.order || duration != self.duration else { return }
        self.order = order
        self.duration = duration
        videos = Self.videoList(keyword, order: order, duration: duration, service: service)
        lastFocused[.video] = nil
    }

    /// Loads the first page of a segment unless it already has one.
    func loadIfNeeded(_ segment: SearchSegment) async {
        switch segment {
        case .all: await overview.loadIfNeeded()
        case .video: await videos.loadIfNeeded()
        case .bangumi: await bangumi.loadIfNeeded()
        case .film: await films.loadIfNeeded()
        case .live: await live.loadIfNeeded()
        case .user: await users.loadIfNeeded()
        }
    }

    /// True once the segment's first load has finished, whatever its outcome.
    func hasSettled(_ segment: SearchSegment) -> Bool {
        switch segment {
        case .all: overview.isSettled
        case .video: videos.isSettled
        case .bangumi: bangumi.isSettled
        case .film: films.isSettled
        case .live: live.isSettled
        case .user: users.isSettled
        }
    }

    private static func videoList(_ keyword: String, order: VideoSearchOrder, duration: VideoSearchDuration,
                                  service: any SearchService) -> PagedList<VideoCard, Int> {
        PagedList { page in
            let result = try await service.videos(keyword, order: order, duration: duration, page: page ?? 1)
            return (result.items, result.hasMore ? (page ?? 1) + 1 : nil)
        }
    }
}

/// What a search result is focused as: its accessibility identifier ("video.<bvid>") and the id its
/// grid knows it by, so a remembered result can be scrolled back into view.
struct ResultFocus: Hashable {
    let key: String
    let id: AnyHashable

    init(_ key: String, id: some Hashable) {
        self.key = key
        self.id = AnyHashable(id)
    }
}

/// The uploaders and seasons that arrive with the first page of 综合.
@MainActor @Observable
final class OverviewExtras {
    var users: [SearchUser] = []
    var seasons: [SeasonResult] = []
}
