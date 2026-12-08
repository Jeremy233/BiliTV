import Foundation
import BiliKit

/// Something in the first row of the home screen, which the hero shows: an unfinished video or episode
/// from the watch history, or, when there is nothing to resume, a recommendation.
struct HomeStageItem: Identifiable, Hashable, Sendable {
    enum Target: Hashable, Sendable {
        case video(VideoCard)
        case episode(epID: Int)
    }

    /// The bvid of a video, `ep<id>` for an episode.
    let id: String
    var target: Target
    let title: String
    /// 16:9 cover without a size suffix.
    let cover: URL?
    /// Where in the work the history left off: "P2 …" for a multi-part video, "第3话 …" for an episode.
    var subtitle: String? = nil
    var ownerName: String? = nil
    var ownerFace: URL? = nil
    /// The kind of an episode: "番剧", "电影" …
    var badge: String? = nil
    /// The device the history was recorded on: "手机", "电视" …
    var device: String? = nil
    var viewedAt: Date? = nil
    /// Seconds watched.
    var progress: Int? = nil
    var duration: Int? = nil

    /// A recommendation in the first row.
    init(_ card: VideoCard) {
        self.init(id: card.bvid, target: .video(card), title: card.title, cover: card.cover,
                  ownerName: card.ownerName.isEmpty ? nil : card.ownerName, ownerFace: card.ownerFace, duration: card.durationSeconds)
    }

    init(id: String, target: Target, title: String, cover: URL?, subtitle: String? = nil, ownerName: String? = nil,
         ownerFace: URL? = nil, badge: String? = nil, device: String? = nil, viewedAt: Date? = nil, progress: Int? = nil,
         duration: Int? = nil) {
        self.id = id; self.target = target; self.title = title; self.cover = cover; self.subtitle = subtitle
        self.ownerName = ownerName; self.ownerFace = ownerFace; self.badge = badge; self.device = device
        self.viewedAt = viewedAt; self.progress = progress; self.duration = duration
    }

    var card: VideoCard? { if case let .video(card) = target { card } else { nil } }

    /// Watched fraction, 0…1, when there is progress to resume.
    var fraction: Double? {
        guard let progress, let duration, duration > 0, progress > 0 else { return nil }
        return min(1, Double(progress) / Double(duration))
    }

    /// The same item with the progress of a newer history entry.
    func updated(from newer: HomeStageItem) -> HomeStageItem {
        var item = self
        item.progress = newer.progress
        item.device = newer.device
        item.viewedAt = newer.viewedAt
        if case let .video(card) = target, let progress = newer.progress { item.target = .video(card.withProgress(progress)) }
        return item
    }
}

/// What the hero's information line adds for a video, from its detail page.
struct HomeStageDetails: Hashable, Sendable {
    /// The 合集 the video belongs to, and its place there (1-based).
    var collection: String? = nil
    var episode: Int? = nil
    /// "435万 播放".
    var views: String? = nil
}

/// Data for the home screen. Everything except `recommended` and `details` needs an account.
protocol HomeService: Sendable {
    /// Unfinished videos and episodes from the watch history (watched more than 5 seconds and less than
    /// 95 %), most recent first, at most 12.
    func continueWatching() async throws -> [HomeStageItem]
    /// The 合集 and play count of a video in the first row.
    func details(bvid: String) async throws -> HomeStageDetails
    /// The latest videos of followed uploaders, newest first, at most 12.
    func followedVideos() async throws -> [VideoCard]
    /// The first 12 videos of 稍后再看 and how many there are in all.
    func watchLater() async throws -> (cards: [VideoCard], total: Int)
    /// Followed streamers who are live now.
    func liveNow() async throws -> [LiveRoomCard]
    /// One batch of recommendations. `refresh` counts up with every page and every 换一批, as the site does.
    func recommended(refresh: Int) async throws -> [VideoCard]
    /// 不感兴趣 on a recommendation.
    func markNotInterested(_ card: VideoCard) async throws
}

struct RealHomeService: HomeService {
    let client: BiliClient

    func continueWatching() async throws -> [HomeStageItem] {
        var items: [HomeStageItem] = []
        var cursor: HistoryEntryCursor?
        // Two pages of history (60 entries) are enough to find twelve unfinished items for nearly everyone.
        for _ in 0..<2 {
            let page = try await client.historyEntries(.all, after: cursor)
            items += page.entries.compactMap(HomeStageItem.init(history:))
            guard items.count < 12, let next = page.next else { break }
            cursor = next
        }
        return Array(items.prefix(12))
    }

    func details(bvid: String) async throws -> HomeStageDetails {
        let detail = try await client.videoDetail(bvid: bvid)
        var details = HomeStageDetails(views: "\(BiliFormat.count(detail.stats.views)) 播放")
        if let collection = detail.collection, let index = collection.episodes.firstIndex(where: { $0.bvid == bvid }) {
            details.collection = collection.title
            details.episode = index + 1
        }
        return details
    }

    func followedVideos() async throws -> [VideoCard] {
        Array(try await client.followedVideos().cards.prefix(12))
    }

    func watchLater() async throws -> (cards: [VideoCard], total: Int) {
        let all = try await client.watchLater()
        return (Array(all.prefix(12)), all.count)
    }

    func liveNow() async throws -> [LiveRoomCard] {
        var rooms: [LiveRoomCard] = []
        var page = 1
        // Ten rooms a page; three pages cover anyone who does not follow a whole platform.
        while page <= 3 {
            let result = try await client.liveFollowed(page: page)
            rooms += result.rooms
            guard let next = result.nextPage else { break }
            page = next
        }
        return rooms
    }

    func recommended(refresh: Int) async throws -> [VideoCard] {
        try await client.recommended(index: refresh)
    }

    /// The feed does not carry the numeric id the feedback needs, so it is looked up first.
    func markNotInterested(_ card: VideoCard) async throws {
        let aid = try await client.view(bvid: card.bvid).aid
        try await client.markNotInterested(aid: aid, ownerMID: card.ownerMID)
    }
}

struct MockHomeService: HomeService {
    func continueWatching() async throws -> [HomeStageItem] {
        try await MockState.gate()
        return MockState.isEmpty || LaunchOptions.flag("-homeNoResume") ? [] : MockCatalog.homeResume
    }

    func details(bvid: String) async throws -> HomeStageDetails {
        try await MockState.gate()
        return MockCatalog.homeDetails(bvid: bvid)
    }

    func followedVideos() async throws -> [VideoCard] {
        try await MockState.gate()
        try await Self.slowShelf()
        return MockState.isEmpty ? [] : MockCatalog.homeFollowing
    }

    func watchLater() async throws -> (cards: [VideoCard], total: Int) {
        try await MockState.gate()
        try await Self.slowShelf()
        return MockState.isEmpty ? ([], 0) : (MockCatalog.homeWatchLater, 23)
    }

    func liveNow() async throws -> [LiveRoomCard] {
        try await MockState.gate()
        try await Self.slowShelf()
        return MockState.isEmpty ? [] : MockCatalog.homeLive
    }

    /// Thirty a page, as the site answers.
    func recommended(refresh: Int) async throws -> [VideoCard] {
        try await MockState.gate()
        return MockState.isEmpty ? [] : MockCatalog.videos(30, offset: 5 + (refresh - 1) * 30, tag: "rec\(refresh)-")
    }

    func markNotInterested(_ card: VideoCard) async throws {}

    /// `-homeSlowShelves <seconds>`: the shelves come in well after the first row and the
    /// recommendations, as the followed uploaders' feed often does on the real service.
    private static func slowShelf() async throws {
        if let seconds = LaunchOptions.value("-homeSlowShelves").flatMap(Double.init) { try await Task.sleep(for: .seconds(seconds)) }
    }
}

private extension HomeStageItem {
    /// An unfinished video or episode of the history; nil for anything else.
    init?(history entry: HistoryEntry) {
        guard let progress = entry.progress, let duration = entry.durationSeconds, duration > 0,
              progress > 5, Double(progress) < Double(duration) * 0.95 else { return nil }
        switch entry.target {
        case .video:
            guard let card = entry.card else { return nil }
            self.init(id: card.bvid, target: .video(card), title: entry.title, cover: entry.cover, subtitle: entry.subtitle,
                      ownerName: entry.ownerName.isEmpty ? nil : entry.ownerName, ownerFace: entry.ownerFace,
                      device: entry.device.title, viewedAt: entry.viewedAt, progress: progress, duration: duration)
        case let .episode(epid):
            self.init(id: "ep\(epid)", target: .episode(epID: epid), title: entry.title, cover: entry.cover,
                      subtitle: entry.subtitle, badge: entry.badge, device: entry.device.title, viewedAt: entry.viewedAt,
                      progress: progress, duration: duration)
        case .liveRoom, .other:
            return nil
        }
    }
}

fileprivate extension VideoCard {
    /// The same card with newer watch progress.
    func withProgress(_ seconds: Int) -> VideoCard {
        VideoCard(bvid: bvid, title: title, cover: cover, ownerName: ownerName, ownerMID: ownerMID, ownerFace: ownerFace,
                  durationText: durationText, durationSeconds: durationSeconds, viewsText: viewsText, published: published,
                  progress: seconds, page: page)
    }
}
