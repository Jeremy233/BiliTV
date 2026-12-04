import Foundation
import BiliKit

// Fictional library data for `-useMocks`: a history spread over today, yesterday and earlier days on
// several devices, a watch-later list with some videos half or fully watched, and favourite folders.
// Titles and names are invented; artwork comes from `mock://` URLs. Nothing here is real Bilibili data.
extension MockCatalog {
    /// Catalog video `index` with its own watch progress (seconds, -1 finished), or none. Videos
    /// past the end of the catalog repeat it under new ids.
    static func libraryCard(_ index: Int, progress: Int? = nil) -> VideoCard {
        let source = videos[index % videos.count]
        let bvid = index < videos.count ? source.bvid : "\(source.bvid)lib\(index)"
        return VideoCard(bvid: bvid, title: source.title, cover: source.cover, ownerName: source.ownerName,
                         ownerMID: source.ownerMID, ownerFace: source.ownerFace, durationText: source.durationText,
                         durationSeconds: source.durationSeconds, viewsText: source.viewsText, published: source.published,
                         progress: progress, page: progress == nil ? nil : 1)
    }

    /// The same aid scheme as `MockCatalog.detail(bvid:)`.
    static func libraryVideo(_ index: Int, progress: Int? = nil) -> LibraryVideo {
        LibraryVideo(aid: 900_000 + index, card: libraryCard(index, progress: progress))
    }

    /// Play count of a mock card, read back from its "435万" text, for the 最多播放 order.
    static func libraryPlays(_ card: VideoCard) -> Double {
        guard var text = card.viewsText else { return 0 }
        var scale = 1.0
        if text.hasSuffix("亿") { scale = 100_000_000; text.removeLast() } else if text.hasSuffix("万") { scale = 10_000; text.removeLast() }
        return (Double(text) ?? 0) * scale
    }

    // MARK: - History

    /// About two dozen entries: today (between midnight and `now`), yesterday and the days before.
    static func libraryHistory(now: Date = Date(), calendar: Calendar = .current) -> [HistoryEntry] {
        let midnight = calendar.startOfDay(for: now)
        let sinceMidnight = now.timeIntervalSince(midnight)
        func today(_ fraction: Double) -> Date { now.addingTimeInterval(-sinceMidnight * fraction) }
        func before(days: Int, _ hour: Int, _ minute: Int) -> Date {
            midnight.addingTimeInterval(TimeInterval(-days * 86_400 + hour * 3600 + minute * 60))
        }
        func video(_ index: Int, _ progress: Int, _ device: HistoryDevice, _ viewedAt: Date) -> HistoryEntry {
            let card = libraryCard(index, progress: progress)
            return HistoryEntry(id: "archive_\(900_000 + index)", target: .video(bvid: card.bvid), title: card.title, subtitle: nil,
                                cover: card.cover, ownerName: card.ownerName, ownerMID: card.ownerMID, ownerFace: card.ownerFace,
                                badge: nil, device: device, viewedAt: viewedAt, progress: progress,
                                durationSeconds: card.durationSeconds, card: card)
        }
        func episode(_ epid: Int, _ title: String, _ episode: String, badge: String, cover: Int, progress: Int, duration: Int,
                     _ device: HistoryDevice, _ viewedAt: Date) -> HistoryEntry {
            HistoryEntry(id: "pgc_\(epid)", target: .episode(epid: epid), title: title, subtitle: episode,
                         cover: URL(string: "mock://cover/\(cover)"), ownerName: "", ownerMID: 0, ownerFace: nil, badge: badge,
                         device: device, viewedAt: viewedAt, progress: progress, durationSeconds: duration, card: nil)
        }
        func live(_ room: Int, _ title: String, area: String, isLive: Bool, cover: Int, _ device: HistoryDevice,
                  _ viewedAt: Date) -> HistoryEntry {
            let streamer = liveRooms[room - 7000]
            return HistoryEntry(id: "live_\(room)", target: .liveRoom(room), title: title, subtitle: area,
                                cover: URL(string: "mock://cover/\(cover)"), ownerName: streamer.name, ownerMID: room,
                                ownerFace: streamer.avatarURL, badge: isLive ? "直播中" : nil, device: device,
                                viewedAt: viewedAt, progress: nil, durationSeconds: nil, card: nil)
        }
        return [
            video(0, 768, .tv, today(0.04)),
            episode(980_008, "星海旅人 第二季", "第 8 话 潮汐之间", badge: "番剧", cover: 6, progress: 612, duration: 1420, .phone, today(0.16)),
            video(2, 1862, .pad, today(0.3)),
            live(7000, "通宵打通《星海旅人》全收集", area: "单机游戏", isLive: true, cover: 9, .phone, today(0.45)),
            video(3, 520, .pc, today(0.62)),
            video(13, -1, .tv, today(0.8)),
            video(1, 310, .phone, before(days: 1, 22, 40)),
            video(4, 135, .tv, before(days: 1, 21, 5)),
            episode(980_112, "雨巷侦探社", "第 12 话 最后一班电车", badge: "番剧", cover: 4, progress: -1, duration: 1440, .tv,
                    before(days: 1, 19, 30)),
            video(15, 702, .pc, before(days: 1, 12, 15)),
            video(8, 3600, .pad, before(days: 1, 8, 50)),
            video(5, 431, .phone, before(days: 2, 23, 10)),
            episode(990_003, "深海来信", "电影", badge: "电影", cover: 7, progress: 3120, duration: 6480, .tv, before(days: 2, 20, 0)),
            video(6, -1, .pc, before(days: 3, 14, 30)),
            video(7, 1200, .phone, before(days: 3, 9, 45)),
            live(7003, "雨后的山顶，等一场云海", area: "户外", isLive: false, cover: 1, .pad, before(days: 4, 18, 20)),
            video(9, 88, .phone, before(days: 5, 22, 0)),
            video(10, 2400, .pc, before(days: 6, 21, 30)),
            video(11, -1, .tv, before(days: 7, 20, 10)),
            video(12, 300, .pad, before(days: 9, 16, 40)),
            video(14, 1010, .tv, before(days: 11, 19, 55)),
            video(16, 45, .phone, before(days: 14, 13, 5)),
            video(17, -1, .pc, before(days: 20, 10, 30)),
            video(18, 260, .tv, before(days: 26, 21, 0)),
        ]
    }

    // MARK: - Watch later

    /// Fourteen videos, most recently added first: three watched to the end, three half watched.
    static let libraryWatchLater: [LibraryVideo] = [
        (12, nil), (21, 640), (7, nil), (19, -1), (14, 300), (16, nil), (11, nil),
        (23, -1), (18, 120), (9, nil), (20, nil), (22, -1), (17, nil), (10, nil),
    ].map { libraryVideo($0.0, progress: $0.1) }

    // MARK: - Favourites

    private static func folder(_ id: Int, _ title: String, cover: Int?, isPrivate: Bool = false) -> FavFolderCard {
        FavFolderCard(folder: FavFolder(id: id, title: title, mediaCount: libraryFolderVideos[id]?.count ?? 0),
                      cover: cover.flatMap { URL(string: "mock://cover/\($0)") }, ownerName: "阿澄", ownerMID: 1, isPrivate: isPrivate)
    }

    /// The mock account's own folders; the last one is empty.
    static let libraryCreatedFolders: [FavFolderCard] = [
        folder(1001, "默认收藏夹", cover: 2),
        folder(1002, "想去的地方", cover: 10),
        folder(1003, "厨房实验室", cover: 3),
        folder(1004, "4K HDR 片单", cover: 13),
        folder(1005, "睡前慢慢看", cover: 8, isPrivate: true),
        folder(1006, "以后再整理", cover: nil),
    ]

    /// Two 合集 and one folder of other uploaders.
    static let librarySubscribedFolders: [FavFolderCard] = {
        func subscribed(_ id: Int, _ title: String, uploader: Int, cover: Int, isCollection: Bool) -> FavFolderCard {
            let up = uploaders.first { $0.mid == uploader } ?? uploaders[0]
            let count = libraryFolderVideos[id]?.count ?? 0
            let collection = isCollection
                ? UploaderCollection(kind: .season, collectionID: id, ownerMID: up.mid, title: title,
                                     cover: URL(string: "mock://cover/\(cover)"), count: count, intro: "")
                : nil
            return FavFolderCard(folder: FavFolder(id: id, title: title, mediaCount: count), cover: URL(string: "mock://cover/\(cover)"),
                                 ownerName: up.name, ownerMID: up.mid, collection: collection)
        }
        return [
            subscribed(2001, "北极圈的冬天", uploader: 105, cover: 5, isCollection: true),
            subscribed(2002, "夜行者的纪录片片单", uploader: 103, cover: 6, isCollection: false),
            subscribed(2003, "独立游戏开发日志", uploader: 107, cover: 11, isCollection: true),
        ]
    }()

    /// The videos of every mock folder, most recently added first.
    static let libraryFolderVideos: [Int: [LibraryVideo]] = [
        // The whole catalog in a shuffled order, then six repeats: two pages, and every order starts differently.
        1001: (0..<30).map { libraryVideo($0 < 24 ? ($0 * 7 + 5) % 24 : $0 + 6) },
        1002: [0, 11, 1, 21, 23, 4, 19, 16].map { libraryVideo($0) },
        1003: [3, 14, 17, 15, 5].map { libraryVideo($0) },
        1004: [13, 15, 4, 5, 0, 8].map { libraryVideo($0) },
        1005: [8, 9, 18, 10].map { libraryVideo($0) },
        1006: [],
        2001: [4, 21, 13, 11, 5, 20, 1, 10, 23].map { libraryVideo($0) },
        2002: [2, 12, 22, 7, 19, 1, 16].map { libraryVideo($0) },
        2003: [6, 5, 15, 9, 18, 3].map { libraryVideo($0) },
    ]
}
