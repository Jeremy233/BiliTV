import Foundation
import BiliKit

/// Fictional 动态 data for `-useMocks`: the uploader and live rows, three feeds and a following list.
extension MockCatalog {
    static let followingPortal = DynamicPortal(
        uploaders: uploaders.enumerated().map { index, up in
            FollowedUploader(mid: up.mid, name: up.name, face: up.face, hasUpdate: index < 4)
        },
        moreUploaders: nil,
        liveNow: zip(liveRooms.prefix(3), ["通关一款二十年前的老游戏", "陪你到天亮的深夜电台", "从一块木头开始做一把椅子"])
            .enumerated().map { index, pair in
                LiveRoomCard(roomID: Int(pair.0.id) ?? 7000 + index, title: pair.1, cover: nil, streamerName: pair.0.name,
                             streamerMID: 300 + index, streamerFace: pair.0.avatarURL, viewersText: nil, area: nil, isLive: true)
            }
    )

    /// One page of a feed: 12 items; 全部 mixes in an episode update every few videos.
    static func followingDynamics(_ type: DynamicFeedType, page: Int) -> [DynamicItem] {
        let base = (page - 1) * 12
        return (0..<12).map { i in
            let index = base + i
            let isEpisode = switch type {
            case .all: i % 5 == 2
            case .video: false
            case .pgc: true
            }
            let (text, date) = dynamicTime(index)
            if isEpisode {
                let ep = episodeUpdates[index % episodeUpdates.count]
                let episode = DynamicEpisode(seasonID: ep.seasonID, episodeID: 800_000 + index, title: ep.title,
                                             cover: URL(string: "mock://cover/\(ep.cover)"), badge: ep.badge)
                return DynamicItem(id: "dyn-\(type.rawValue)-\(index)", authorName: ep.season, authorMID: 0,
                                   authorFace: URL(string: "mock://poster/\(ep.cover)"), publishedText: text, published: date,
                                   content: .episode(episode))
            }
            let card = videos(1, offset: 5 + index, tag: "dyn\(type.rawValue)")[0]
            return DynamicItem(id: "dyn-\(type.rawValue)-\(index)", authorName: card.ownerName, authorMID: card.ownerMID,
                               authorFace: card.ownerFace, publishedText: text, published: date, content: .video(card))
        }
    }

    /// The feed's own time texts, newest first.
    private static func dynamicTime(_ index: Int) -> (String, Date) {
        let minutes = [8, 26, 64, 130, 190, 320, 25 * 60, 28 * 60, 34 * 60, 50 * 60, 75 * 60, 98 * 60]
        let ago = index < minutes.count ? minutes[index] : 98 * 60 + (index - minutes.count + 1) * 600
        let texts = ["8分钟前", "26分钟前", "1小时前", "2小时前", "3小时前", "5小时前", "昨天 22:14", "昨天 19:02",
                     "昨天 13:30", "2天前", "3天前", "4天前"]
        let text = index < texts.count ? texts[index] : "\(4 + (index - texts.count + 1) / 3)天前"
        return (text, Date(timeIntervalSince1970: 1_796_000_000 - Double(ago * 60)))
    }

    private struct EpisodeUpdate {
        let season: String
        let seasonID: Int
        let title: String
        let badge: String
        let cover: Int
    }

    /// Season ids match `MockCatalog.seasons`, so the season screen finds them.
    private static let episodeUpdates = [
        EpisodeUpdate(season: "星海旅人 第二季", seasonID: 9000, title: "第12话 归途", badge: "番剧", cover: 3),
        EpisodeUpdate(season: "长安十二食", seasonID: 9005, title: "第5集 一张胡饼", badge: "纪录片", cover: 8),
        EpisodeUpdate(season: "我们的小行星", seasonID: 9007, title: "第5话 你好，地球", badge: "国创", cover: 10),
        EpisodeUpdate(season: "雨巷侦探社", seasonID: 9001, title: "第8话 失踪的雨伞", badge: "番剧", cover: 6),
        EpisodeUpdate(season: "夏日练习曲", seasonID: 9004, title: "第8话 烟火大会", badge: "番剧", cover: 1),
        EpisodeUpdate(season: "群山回响", seasonID: 9002, title: "第14集", badge: "电视剧", cover: 11),
    ]

    /// 128 accounts, the uploaders of the catalog first.
    static let followingUsers: [FollowedUser] = {
        let signs = ["记录路上的风景。", "每周五更新，做好吃的。", "一个人的深夜电台。", "把复杂的事讲简单。", "慢慢走，慢慢拍。",
                     "喜欢老电影和旧唱片。", "做游戏，也玩游戏。", "听见自然的声音。", "认真生活，偶尔更新。", ""]
        let known = uploaders.map(\.name)
        let made = ["山野", "城市", "深夜", "海边", "北方", "南方", "像素", "胶片", "清晨", "雨天", "星空", "旧街", "森林", "雪地",
                    "沙漠", "群岛"].flatMap { a in ["旅人", "厨房", "电台", "工坊", "日记", "手记", "研究所", "放映室"].map { a + $0 } }
        let names = known + made.filter { !known.contains($0) }.prefix(128 - known.count)
        return names.enumerated().map { index, name in
            let mid = index < uploaders.count ? uploaders[index].mid : 1000 + index
            return FollowedUser(mid: mid, name: name, face: URL(string: "mock://avatar/\(index < uploaders.count ? mid : 30 + index)"),
                                sign: signs[index % signs.count], followedAt: Date(timeIntervalSince1970: 1_796_000_000 - Double(index) * 86_400))
        }
    }()
}
