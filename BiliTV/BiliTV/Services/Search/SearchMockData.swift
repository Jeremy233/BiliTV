import Foundation
import BiliKit

/// Fictional search content for `-useMocks`. Seasons reuse the ids, titles and posters of
/// `MockCatalog.seasons`; live rooms reuse the streamers of `MockCatalog.liveRooms`.
extension MockCatalog {
    static let searchTrendingWords: [SearchTrendingWord] = [
        ("火山岛七日", .hot), ("极光延时摄影", .new), ("星海旅人 第二季", .hot), ("家庭影院搭建", nil),
        ("黑胶入门", .new), ("雨巷侦探社", .premiere), ("雪山小屋", nil), ("深夜单机馆", .live),
        ("戈壁摩托", nil), ("长安十二食", nil),
    ].enumerated().map { index, row in
        SearchTrendingWord(keyword: row.0, title: row.0, rank: index + 1, mark: row.1)
    }

    /// What `SearchHistory` starts with under `-useMocks`.
    static let searchHistorySeed = ["火山岛", "极光", "家庭影院", "黑胶入门", "雪山小屋", "独立游戏开发日志"]

    static func searchSuggestions(for term: String) -> [String] {
        let word = term.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { return [] }
        return [word, "\(word) 4K", "\(word) 纪录片", "\(word) 合集", "\(word) 解说", "\(word) 旅行"]
    }

    static let searchUsers: [SearchUser] = {
        let signs = ["一个人，一台相机，走到世界尽头。", "慢慢走，也能看到风景。", "记录城市醒着的时刻。",
                     "用物理讲清楚每一道菜。", "在北极圈等光的人。", "只留下真正有用的东西。",
                     "独立游戏开发中，每周更新日志。", "骑车、露营、一直在路上。", "收集世界各地的自然声音。",
                     "每周一期，聊音乐和书。"]
        return uploaders.enumerated().map { index, up in
            SearchUser(mid: up.mid, name: up.name, face: up.face, sign: signs[index % signs.count], fans: up.fans, videos: 40 + index * 17)
        }
    }()

    static let searchBangumi: [SeasonResult] = [0, 1, 4, 7].map { searchSeason($0, areas: "日本", styles: "冒险/奇幻", typeName: "番剧") }

    static let searchFilms: [SeasonResult] = [(2, "纪录片"), (3, "电影"), (5, "纪录片"), (6, "电影")].map {
        searchSeason($0.0, areas: "中国大陆", styles: "自然/人文", typeName: $0.1)
    }

    private static func searchSeason(_ index: Int, areas: String, styles: String, typeName: String) -> SeasonResult {
        let poster = seasons[index]
        let episodes = (poster.subtitle ?? "").replacingOccurrences(of: " ", with: "")
        return SeasonResult(seasonID: Int(poster.id) ?? 9000, mediaID: 19_000 + index, title: poster.title, cover: poster.posterURL,
                            areas: areas, styles: styles, score: poster.badge.flatMap(Double.init),
                            episodesText: typeName == "电影" ? "" : episodes, typeName: typeName, badge: index == 1 ? "独家" : nil)
    }

    /// 20 videos a page, four pages; the duration filter is applied to the catalog, so short and long lists differ.
    static func searchVideos(order: VideoSearchOrder, duration: VideoSearchDuration, page: Int) -> SearchResultPage<VideoCard> {
        let pool = videos.filter { searchDuration(duration, admits: $0.durationSeconds ?? 0) }
        guard pool.count >= 8 else { return SearchResultPage(items: page == 1 ? pool : [], hasMore: false) }
        let start = (VideoSearchOrder.allCases.firstIndex(of: order) ?? 0) * 5 + (page - 1) * 20
        let items = (0..<20).map { i in searchCard(pool[(start + i) % pool.count], id: "s\(order.rawValue)\(page)-\(i)") }
        return SearchResultPage(items: items, hasMore: page < 4)
    }

    /// 12 rooms a page, two pages. The last room of each page is offline.
    static func searchLiveRooms(page: Int) -> SearchResultPage<LiveRoomCard> {
        let titles = ["通宵打完这部老游戏", "海边夜谈：今天聊聊旅行", "做一张胡桃木小桌", "山顶等日出", "肖邦夜曲练习", "安静自习三小时"]
        let viewers = ["1.2万人看过", "3486人看过", "8.9万人看过", "612人看过", "2.4万人看过", "1.7万人看过"]
        let rooms = (0..<12).map { i -> LiveRoomCard in
            let streamer = liveRooms[i % liveRooms.count], n = (page - 1) * 12 + i
            return LiveRoomCard(roomID: 7000 + n, title: titles[n % titles.count], cover: URL(string: "mock://cover/\(n + 4)"),
                                streamerName: streamer.name, streamerMID: 500 + n, streamerFace: streamer.avatarURL,
                                viewersText: viewers[n % viewers.count], area: streamer.subtitle, isLive: i != 11)
        }
        return SearchResultPage(items: rooms, hasMore: page < 2)
    }

    private static func searchDuration(_ duration: VideoSearchDuration, admits seconds: Int) -> Bool {
        switch duration {
        case .all: true
        case .under10: seconds < 600
        case .from10To30: (600..<1800).contains(seconds)
        case .from30To60: (1800..<3600).contains(seconds)
        case .over60: seconds >= 3600
        }
    }

    private static func searchCard(_ card: VideoCard, id: String) -> VideoCard {
        VideoCard(bvid: card.bvid + id, title: card.title, cover: card.cover, ownerName: card.ownerName, ownerMID: card.ownerMID,
                  ownerFace: card.ownerFace, durationText: card.durationText, durationSeconds: card.durationSeconds,
                  viewsText: card.viewsText, published: card.published)
    }
}
