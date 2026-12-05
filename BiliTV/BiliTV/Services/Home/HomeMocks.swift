import Foundation
import BiliKit

/// Fictional home data for `-useMocks`. Times are relative to now, so the screen reads the same on
/// any day.
extension MockCatalog {
    /// The five catalog videos with progress, then one episode.
    static var homeResume: [HomeStageItem] {
        let calendar = Calendar.current
        let lastNight = calendar.date(byAdding: .hour, value: -2, to: calendar.startOfDay(for: .now)) ?? .now
        let watched: [(device: String, at: Date)] = [
            ("手机", lastNight), ("电视", .now.addingTimeInterval(-3 * 86_400)), ("平板", .now.addingTimeInterval(-8 * 86_400)),
            ("手机", .now.addingTimeInterval(-10 * 86_400)), ("电视", .now.addingTimeInterval(-16 * 86_400)),
        ]
        let videos = zip(history, watched).map { card, watched in
            HomeStageItem(id: card.bvid, target: .video(card), title: card.title, cover: card.cover, ownerName: card.ownerName,
                      ownerFace: card.ownerFace, device: watched.device, viewedAt: watched.at, progress: card.progress,
                      duration: card.durationSeconds)
        }
        let episode = HomeStageItem(id: "ep9701", target: .episode(epID: 9701), title: "星海旅人 第二季", cover: URL(string: "mock://cover/6"),
                                subtitle: "第 7 话 回声之海", badge: "番剧", device: "电视", viewedAt: .now.addingTimeInterval(-20 * 86_400),
                                progress: 610, duration: 1420)
        return videos + [episode]
    }

    /// What the detail pages of the catalog videos would say.
    static func homeDetails(bvid: String) -> HomeStageDetails {
        guard let index = videos.firstIndex(where: { bvid.hasPrefix($0.bvid) }) else { return HomeStageDetails() }
        let collections: [(title: String, episode: Int)?] = [("探索世界 4K HDR", 22), ("徒步日记", 6), nil, ("厨房里的物理课", 14), ("极地一年", 3)]
        let collection = index < collections.count ? collections[index] : nil
        return HomeStageDetails(collection: collection?.title, episode: collection?.episode,
                                views: videos[index].viewsText.map { "\($0) 播放" })
    }

    /// Twelve new videos from followed uploaders, the newest two hours old.
    static var homeFollowing: [VideoCard] {
        let hoursAgo = [2, 5, 26, 29, 50, 54, 76, 100, 125, 150, 190, 220]
        return zip(videos(12, offset: 5, tag: "follow"), hoursAgo).map { card, hours in
            VideoCard(bvid: card.bvid, title: card.title, cover: card.cover, ownerName: card.ownerName, ownerMID: card.ownerMID,
                      ownerFace: card.ownerFace, durationText: card.durationText, durationSeconds: card.durationSeconds,
                      viewsText: card.viewsText, published: .now.addingTimeInterval(-Double(hours) * 3600))
        }
    }

    /// The first twelve of 23 videos in 稍后再看; two are started.
    static var homeWatchLater: [VideoCard] {
        let started = [1: 240, 4: 1100]
        return videos(12, offset: 13, tag: "later").enumerated().map { index, card in
            guard let seconds = started[index] else { return card }
            return VideoCard(bvid: card.bvid, title: card.title, cover: card.cover, ownerName: card.ownerName, ownerMID: card.ownerMID,
                             ownerFace: card.ownerFace, durationText: card.durationText, durationSeconds: card.durationSeconds,
                             viewsText: card.viewsText, published: card.published, progress: seconds, page: 1)
        }
    }

    /// Followed streamers who are live. `-homeManyLive`: thirty, as many as the app asks for, so the
    /// shelf is a lazy one.
    static var homeLive: [LiveRoomCard] {
        let count = LaunchOptions.flag("-homeManyLive") ? 30 : liveRooms.count
        return (0..<count).map { index in
            let room = liveRooms[index % liveRooms.count]
            return LiveRoomCard(roomID: 7000 + index, title: "\(room.name)的直播间", cover: URL(string: "mock://cover/\(index % liveRooms.count + 2)"),
                                streamerName: room.name, streamerMID: 7100 + index, streamerFace: room.avatarURL,
                                viewersText: "\(BiliFormat.count(12_000 + index * 4_700))人看过", area: room.subtitle, isLive: true)
        }
    }
}
