import Foundation
import BiliKit

// Fictional anime, films and series for `-useMocks`. Titles, pgcPeople and studios are invented;
// artwork is drawn by `MockArt`. Ids 9000…9007 are the seasons of `MockCatalog.seasons`.
//
// One season per case of the season page (`-route season:<id>`):
//   9000 continue watching (第 5 话)   9004 play from the start   9001 region-locked
//   9002 大会员 only                   9003 paid                  9006 DRM
//   9008 not released yet
// Every other id (the fillers of the rankings, feeds and index) is generated from the id itself.

extension MockCatalog {
    struct PGCMock: Sendable {
        enum Lock: Sendable, Equatable { case none, region, drm, upcoming(String) }

        let id: Int
        let title: String
        let channel: PGCChannel
        /// `mock://poster/<n>`.
        let poster: Int
        /// `mock://cover/<n>`, the 16:9 key art.
        let art: Int
        let tagline: String
        var rating: Double?
        var year = 2026
        var area = "日本"
        var styles: [String] = []
        var episodes = 12
        var finished = true
        var access: PGCAccess = .free
        /// Episodes from this number on are 大会员 content.
        var membersFrom: Int?
        var lock: Lock = .none
        var followers = 0
        var views = 0
        var schedule: String?
        var synopsis: String?
        /// Seasons with the same series number are siblings.
        var series: Int?
        /// Name in the row of sibling seasons: "第一季".
        var seasonTitle: String?
        var month = 4
        var exclusive = false
        var dubbed = false
    }

    // MARK: - Curated seasons

    static let pgcCurated: [PGCMock] = [
        PGCMock(id: 9000, title: "星海旅人 第二季", channel: .anime, poster: 3, art: 6, tagline: "穿过群星，去见约定的人",
                rating: 9.8, styles: ["原创", "科幻", "冒险"], episodes: 12, finished: false, membersFrom: 11,
                followers: 2_630_000, views: 186_000_000, schedule: "每周六 22:00 更新",
                synopsis: "第一季结尾，林夕终于读懂了那张写错地址的星图：它指向的不是某颗星，而是一个人。第二季里，「远航号」载着五名船员驶出银河旋臂，在一座漂流的灯塔、一颗只有雨季的行星和一支失落的舰队之间，寻找那个在星图背后留下名字的人。每一站都有人加入，也有人告别；而林夕慢慢发现，自己正在一步步走进那张星图本身。",
                series: 1, seasonTitle: "第二季", month: 10, exclusive: true),
        PGCMock(id: 9010, title: "星海旅人", channel: .anime, poster: 11, art: 7, tagline: "一切从一张写错地址的星图开始",
                rating: 9.7, year: 2024, styles: ["原创", "科幻", "冒险"], episodes: 12,
                followers: 3_120_000, views: 420_000_000, series: 1, seasonTitle: "第一季", exclusive: true),
        PGCMock(id: 9011, title: "星海旅人 剧场版：回声", channel: .anime, poster: 32, art: 5, tagline: "远航号出发前的最后一个夏天",
                rating: 9.6, year: 2025, styles: ["原创", "科幻"], episodes: 1, access: .membership,
                followers: 1_050_000, views: 64_000_000, series: 1, seasonTitle: "剧场版", month: 7),
        PGCMock(id: 9001, title: "雨巷侦探社", channel: .anime, poster: 4, art: 8, tagline: "雨停之前，真相不会离开这条巷子",
                rating: 9.5, year: 2025, styles: ["推理", "悬疑", "日常"], episodes: 24, access: .membership, lock: .region,
                followers: 1_480_000, views: 96_000_000,
                synopsis: "雨巷尽头有一间只在下雨天营业的侦探社。社长是个总在打瞌睡的年轻人，助手是刚从警校退学的女孩。她们接手的每一件委托，都和这座城里一场下了十年的雨有关。",
                month: 1),
        PGCMock(id: 9004, title: "夏日练习曲", channel: .anime, poster: 7, art: 9, tagline: "这个夏天，我们只练一首曲子",
                rating: 9.1, styles: ["校园", "音乐", "日常"], episodes: 8, finished: false,
                followers: 920_000, views: 31_000_000, schedule: "每周三 23:30 更新",
                synopsis: "吹奏部只剩下三个人，离夏季比赛还有六十天。她们决定只练一首曲子，一首谁也没有完整吹完过的曲子。",
                month: 7),
        PGCMock(id: 9012, title: "星屑邮局", channel: .anime, poster: 13, art: 11, tagline: "把星星的碎片寄给远方",
                rating: 9.2, styles: ["奇幻", "治愈"], episodes: 10, finished: false, membersFrom: 9,
                followers: 780_000, views: 22_000_000, schedule: "每周五 23:00 更新", month: 10),
        PGCMock(id: 9013, title: "灯塔守望者", channel: .anime, poster: 14, art: 3, tagline: "最后一座灯塔的最后一位守望者",
                rating: 9.0, year: 2025, styles: ["治愈", "日常"], episodes: 13, followers: 540_000, views: 17_000_000),
        PGCMock(id: 9014, title: "百妖町夜话", channel: .anime, poster: 15, art: 6, tagline: "天黑以后，町里才真正热闹起来",
                rating: 8.8, styles: ["奇幻", "日常"], episodes: 8, finished: false,
                followers: 610_000, views: 19_000_000, schedule: "每周四 00:30 更新", month: 10),
        PGCMock(id: 9015, title: "放学后的天文部", channel: .anime, poster: 16, art: 5, tagline: "四个人，一架旧望远镜",
                rating: 9.3, styles: ["校园", "日常"], episodes: 6, finished: false,
                followers: 450_000, views: 12_000_000, schedule: "每周一 21:00 更新", month: 10),
        PGCMock(id: 9016, title: "剑与蒲公英", channel: .anime, poster: 17, art: 2, tagline: "风一吹，故事就散到了很远的地方",
                rating: 9.4, year: 2025, styles: ["热血", "奇幻"], episodes: 24, membersFrom: 3,
                followers: 1_890_000, views: 133_000_000, month: 4, exclusive: true),

        PGCMock(id: 9007, title: "我们的小行星", channel: .guochuang, poster: 10, art: 0, tagline: "在小行星上种一棵树",
                rating: 9.0, area: "中国大陆", styles: ["科幻", "治愈"], episodes: 5, finished: false,
                followers: 640_000, views: 18_000_000, schedule: "每周日 10:00 更新",
                synopsis: "一颗直径只有三公里的小行星上，住着一个少年和一台不会说谎的机器人。他们的目标是种活一棵树。",
                month: 10),
        PGCMock(id: 9017, title: "狐山听雪", channel: .guochuang, poster: 18, art: 1, tagline: "山中的狐狸，每年只下山一次",
                rating: 9.6, area: "中国大陆", styles: ["奇幻", "古风"], episodes: 16, finished: false, membersFrom: 7,
                followers: 2_210_000, views: 151_000_000, schedule: "每周二 10:00 更新", month: 7, exclusive: true),
        PGCMock(id: 9018, title: "墨池山海", channel: .guochuang, poster: 19, art: 9, tagline: "一池墨，画出一整个江湖",
                rating: 9.2, year: 2025, area: "中国大陆", styles: ["武侠", "古风"], episodes: 26,
                followers: 1_330_000, views: 88_000_000),
        PGCMock(id: 9019, title: "纸鸢少年", channel: .guochuang, poster: 20, art: 4, tagline: "风筝线的另一头，是整个春天",
                rating: 9.1, area: "中国大陆", styles: ["青春", "运动"], episodes: 12, finished: false,
                followers: 520_000, views: 14_000_000, schedule: "每周四 12:00 更新", month: 4),

        PGCMock(id: 9003, title: "深海来信", channel: .movie, poster: 6, art: 4, tagline: "一封寄往海底的信",
                rating: 8.9, year: 2025, area: "中国大陆", styles: ["剧情", "奇幻"], episodes: 1, access: .paid,
                followers: 410_000, views: 8_800_000,
                synopsis: "海洋研究员林晚在一次深潜中，捡到了一封密封在玻璃瓶里的信。信上的日期，是二十年后。"),
        PGCMock(id: 9006, title: "零下列车", channel: .movie, poster: 9, art: 5, tagline: "开往零下四十度的最后一班车",
                rating: 8.7, year: 2024, area: "美国", styles: ["科幻", "悬疑"], episodes: 1, lock: .drm,
                followers: 380_000, views: 12_000_000,
                synopsis: "在一列开往极地的列车上，乘客们发现这趟车没有终点站。车厢外的温度，每过一小时就下降一度。"),
        PGCMock(id: 9008, title: "白昼彗星", channel: .movie, poster: 12, art: 10, tagline: "彗星经过的那一天，白昼没有结束",
                area: "中国大陆", styles: ["剧情", "科幻"], episodes: 0, lock: .upcoming("12月20日上映"),
                followers: 120_000,
                synopsis: "彗星经过的那一天，城市的白昼没有结束。一位气象员和一个每天在天台上等日落的女孩，开始寻找让太阳落下的方法。",
                month: 12),
        PGCMock(id: 9020, title: "雾港来客", channel: .movie, poster: 21, art: 7, tagline: "雾散之前，没有人知道他是谁",
                rating: 9.0, year: 2023, area: "中国香港", styles: ["悬疑", "剧情"], episodes: 1,
                followers: 690_000, views: 26_000_000),
        PGCMock(id: 9021, title: "第七个夏至", channel: .movie, poster: 22, art: 0, tagline: "每年夏至，她都会回到这座小镇",
                rating: 8.6, year: 2024, styles: ["爱情", "剧情"], episodes: 1, access: .membership,
                followers: 300_000, views: 9_400_000),

        PGCMock(id: 9022, title: "长街灯火", channel: .tv, poster: 23, art: 2, tagline: "一条老街，三代人的四十年",
                rating: 9.1, year: 2025, area: "中国大陆", styles: ["剧情", "年代"], episodes: 40, membersFrom: 31,
                followers: 1_620_000, views: 240_000_000, exclusive: true),
        PGCMock(id: 9023, title: "南方小镇", channel: .tv, poster: 24, art: 9, tagline: "离开的人，总会在冬天回来",
                rating: 8.8, area: "中国大陆", styles: ["剧情", "家庭"], episodes: 24, finished: false,
                followers: 830_000, views: 61_000_000, schedule: "每周一至周四 20:00 更新", month: 10),
        PGCMock(id: 9024, title: "白鸟与钟楼", channel: .tv, poster: 25, art: 11, tagline: "钟楼的指针，停在了她离开的那一刻",
                rating: 9.0, year: 2025, styles: ["爱情", "悬疑"], episodes: 10, lock: .region,
                followers: 470_000, views: 15_000_000),

        PGCMock(id: 9002, title: "群山回响", channel: .documentary, poster: 5, art: 1, tagline: "听见山的声音",
                rating: 9.3, year: 2025, area: "中国大陆", styles: ["自然", "人文"], episodes: 6, access: .membership,
                followers: 860_000, views: 23_000_000,
                synopsis: "从横断山脉到天山脚下，摄制组用三年时间记录了六座大山里的人和声音：采蜂人、守林人、山歌手和最后一批赶马人。",
                exclusive: true),
        PGCMock(id: 9005, title: "长安十二食", channel: .documentary, poster: 8, art: 2, tagline: "一座城，十二种滋味",
                rating: 9.4, year: 2024, area: "中国大陆", styles: ["美食", "人文"], episodes: 12,
                followers: 1_760_000, views: 54_000_000,
                synopsis: "从清晨的胡辣汤到深夜的烤肉摊，镜头跟着十二位手艺人，走过一年四季的长安。"),
        PGCMock(id: 9025, title: "极地之光", channel: .documentary, poster: 26, art: 5, tagline: "在世界的尽头，等一道光",
                rating: 9.7, area: "英国", styles: ["自然", "探险"], episodes: 5,
                followers: 990_000, views: 37_000_000),
        PGCMock(id: 9026, title: "深蓝之下", channel: .documentary, poster: 27, art: 7, tagline: "海面以下两百米，光开始消失",
                rating: 9.6, year: 2025, area: "英国", styles: ["自然", "探险"], episodes: 6, access: .membership,
                followers: 720_000, views: 28_000_000),

        PGCMock(id: 9027, title: "夏夜乐队现场", channel: .variety, poster: 28, art: 4, tagline: "把乐队搬到海边",
                rating: 8.9, area: "中国大陆", styles: ["音乐", "真人秀"], episodes: 12, finished: false, membersFrom: 9,
                followers: 1_150_000, views: 98_000_000, schedule: "每周五 20:00 更新", month: 7, exclusive: true),
        PGCMock(id: 9028, title: "一起去露营", channel: .variety, poster: 29, art: 3, tagline: "四个人，一顶帐篷，七个周末",
                rating: 9.0, area: "中国大陆", styles: ["旅行", "真人秀"], episodes: 7,
                followers: 560_000, views: 33_000_000),
        PGCMock(id: 9029, title: "厨房里的陌生人", channel: .variety, poster: 30, art: 9, tagline: "陌生人做的饭，比想象中好吃",
                rating: 8.7, year: 2025, area: "中国大陆", styles: ["美食", "真人秀"], episodes: 10,
                followers: 380_000, views: 21_000_000),
    ]

    /// The curated season with this id, or a filler made from the id.
    static func pgcMock(_ id: Int) -> PGCMock {
        pgcCurated.first { $0.id == id } ?? pgcFiller(id)
    }

    // MARK: - Fillers

    /// Fillers live at 9<season_type>000…9<season_type>059, so their channel follows from the id.
    private static func pgcFillerIDs(_ channel: PGCChannel) -> [Int] {
        (0..<60).map { 90_000 + channel.rawValue * 1000 + $0 }
    }

    private static let pgcFillerWords: [PGCChannel: ([String], [String])] = [
        .anime: (["月光", "青空", "海风", "雪原", "星河", "晨雾", "花火", "夜樱", "铃音", "风车", "萤火", "白昼"],
                 ["物语", "日记", "研究所", "旅行团", "便利店", "来信", "协奏曲", "事务所", "奇谈", "小队"]),
        .guochuang: (["青锋", "云岫", "墨竹", "灵犀", "苍岚", "听雨", "千灯", "霜叶", "松间", "星槎", "沧浪", "雁回"],
                     ["录", "志", "引", "谣", "记", "辞", "曲", "赋", "册", "游"]),
        .movie: (["午夜", "无声", "北方", "远山", "玻璃", "橙色", "第九", "迷途", "雨季", "灰烬", "纸上", "长夜"],
                 ["来客", "信号", "列车", "剧院", "花园", "旅馆", "海岸", "邮差", "证人", "航线"]),
        .tv: (["春风", "晚灯", "归途", "长夜", "旧巷", "天光", "雾里", "北岸", "青石", "半山", "江边", "檐下"],
              ["故事", "往事", "岁月", "日常", "之家", "四季", "来信", "纪事", "笔记", "时光"]),
        .documentary: (["大河", "雨林", "高原", "海岸", "候鸟", "星空", "冰川", "沙漠", "古道", "城市", "湿地", "峡谷"],
                       ["之歌", "纪行", "四季", "秘境", "笔记", "来信", "日记", "的声音", "之心", "一年"]),
        .variety: (["周末", "深夜", "一起", "今晚", "出发", "夏日", "慢慢", "热血", "好好", "开心", "放学", "山野"],
                   ["食堂", "旅行团", "演唱会", "实验室", "大作战", "俱乐部", "小剧场", "运动会", "露营地", "下午茶"]),
    ]

    private static let pgcFillerStyles: [PGCChannel: [String]] = [
        .anime: ["原创", "漫画改", "小说改", "游戏改", "热血", "奇幻", "校园", "日常", "治愈", "推理", "科幻"],
        .guochuang: ["原创", "漫画改", "小说改", "武侠", "古风", "奇幻", "科幻", "热血"],
        .movie: ["剧情", "喜剧", "爱情", "科幻", "悬疑", "动画", "纪实"],
        .tv: ["剧情", "年代", "家庭", "爱情", "悬疑", "喜剧"],
        .documentary: ["自然", "人文", "历史", "美食", "探险", "科技"],
        .variety: ["音乐", "旅行", "美食", "真人秀", "访谈", "竞技"],
    ]

    private static func pgcFiller(_ id: Int) -> PGCMock {
        let channel = PGCChannel(rawValue: id / 1000 % 10) ?? .anime
        let n = abs(id) % 1000
        let (first, second) = pgcFillerWords[channel] ?? pgcFillerWords[.anime]!
        let styles = pgcFillerStyles[channel] ?? []
        let areas: [String] = switch channel {
        case .anime: ["日本", "日本", "日本", "日本", "日本", "日本", "日本", "美国", "美国", "法国"]
        case .guochuang, .variety: ["中国大陆"]
        case .movie: ["美国", "中国大陆", "日本", "英国", "法国", "韩国"]
        case .tv: ["中国大陆", "中国大陆", "日本", "韩国", "美国"]
        case .documentary: ["中国大陆", "英国", "美国", "日本"]
        }
        let episodes = switch channel {
        case .anime, .guochuang: [12, 24, 13][n % 3]
        case .movie: 1
        case .tv: [24, 32, 40][n % 3]
        case .documentary: [5, 6, 8][n % 3]
        case .variety: [10, 12][n % 2]
        }
        let followers = (n * 7919) % 2_400_000 + 60_000
        return PGCMock(
            id: id, title: first[n % first.count] + second[n / 6 % second.count], channel: channel,
            poster: 40 + n, art: 60 + n, tagline: "一部用来演示的虚构作品",
            rating: 7.6 + Double((n * 37) % 24) / 10, year: 2026 - n % 9, area: areas[n % areas.count],
            styles: [styles[n % styles.count]], episodes: episodes, finished: n % 3 != 0,
            access: channel == .movie && n % 7 == 3 ? .paid : (n % 4 == 1 ? .membership : .free),
            followers: followers, views: followers * 37, month: [1, 4, 7, 10][n % 4],
            exclusive: n % 4 == 0, dubbed: n % 6 == 0)
    }

    /// Everything of a channel, curated first.
    private static func pgcPool(_ channel: PGCChannel) -> [PGCMock] {
        pgcCurated.filter { $0.channel == channel } + pgcFillerIDs(channel).map(pgcFiller)
    }

    // MARK: - Cards

    private static func pgcUnit(_ channel: PGCChannel) -> String {
        switch channel {
        case .anime, .guochuang, .movie: "话"
        case .tv, .documentary: "集"
        case .variety: "期"
        }
    }

    /// "更新至第12话", "全24话", "12月20日上映"; nil for a film. Unspaced, as the service sends it.
    private static func pgcProgressText(_ m: PGCMock) -> String? {
        if case let .upcoming(text) = m.lock { return text }
        if m.channel == .movie { return nil }
        return m.finished ? "全\(m.episodes)\(pgcUnit(m.channel))" : "更新至第\(m.episodes)\(pgcUnit(m.channel))"
    }

    private static func pgcBadge(_ m: PGCMock) -> PGCBadge? {
        switch m.access {
        case .membership: return PGCBadge(text: "会员", color: "#FB7299")
        case .paid: return PGCBadge(text: "付费", color: "#FB7299")
        case .free: return m.exclusive ? PGCBadge(text: "独家", color: "#00C0FF") : nil
        }
    }

    private static func pgcPoster(_ m: PGCMock) -> URL? { URL(string: "mock://poster/\(m.poster)") }
    private static func pgcArt(_ m: PGCMock) -> URL? { URL(string: "mock://cover/\(m.art)") }

    static func pgcCard(_ m: PGCMock, rank: Int? = nil, statText: String? = nil) -> PGCSeasonCard {
        PGCSeasonCard(seasonID: m.id, title: m.title, cover: pgcPoster(m), horizontalCover: pgcArt(m), badge: pgcBadge(m),
                      subtitle: m.tagline, progressText: pgcProgressText(m), rating: m.rating,
                      statText: statText ?? (m.views > 0 ? BiliFormat.count(m.views) : nil), rank: rank,
                      episodeID: m.episodes > 0 ? m.id * 100 + 1 : nil, seasonType: m.channel.rawValue)
    }

    // MARK: - Channel page

    private static let pgcFeatured: [PGCChannel: [Int]] = [
        .anime: [9000, 9001, 9004, 9012, 9016],
        .guochuang: [9017, 9007, 9018, 9019],
        .movie: [9008, 9003, 9020, 9006, 9021],
        .tv: [9022, 9024, 9023],
        .documentary: [9025, 9002, 9005, 9026],
        .variety: [9027, 9028, 9029],
    ]

    static func pgcBanners(_ channel: PGCChannel) -> [PGCBanner] {
        (pgcFeatured[channel] ?? []).map(pgcMock).map {
            PGCBanner(title: $0.title, tagline: $0.tagline, image: pgcArt($0), seasonID: $0.id)
        }
    }

    static func pgcRanking(_ channel: PGCChannel) -> [PGCSeasonCard] {
        pgcPool(channel).filter { $0.views > 0 }.sorted { $0.views > $1.views }.prefix(20).enumerated()
            .map { pgcCard($1, rank: $0 + 1) }
    }

    static func pgcRecommended(_ channel: PGCChannel, cursor: Int) -> PGCFeedPage {
        let all = pgcPool(channel)
        // A stable shuffle, so the feed is not the ranking again.
        let order = all.indices.sorted { ($0 * 7 + 3) % all.count < ($1 * 7 + 3) % all.count }
        let page = order.dropFirst(cursor * 14).prefix(14).map { pgcCard(all[$0]) }
        return PGCFeedPage(cards: page, nextCursor: cursor < 2 ? cursor + 1 : nil)
    }

    // MARK: - Timetable

    static func pgcTimeline(_ channel: PGCChannel, empty: Bool) -> [PGCTimelineDay] {
        let shows = pgcPool(channel).filter { !$0.finished && $0.episodes > 0 }
        let times = ["10:00", "12:30", "17:00", "19:30", "22:00", "23:30"]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let today = calendar.startOfDay(for: Date())
        return (-6...6).map { offset in
            let date = calendar.date(byAdding: .day, value: offset, to: today) ?? today
            let parts = calendar.dateComponents([.month, .day, .weekday], from: date)
            let count = empty || shows.isEmpty ? 0 : (offset == 0 ? 6 : 3 + abs(offset) % 3)
            let episodes: [PGCTimelineEpisode] = (0..<count).map { k in
                let m = shows[(abs(offset) * 5 + k + (offset < 0 ? 2 : 0)) % shows.count]
                let published = offset < 0 || (offset == 0 && k < 3)
                let number = published ? m.episodes : m.episodes + 1
                let time = times[k % times.count]
                let delayed = offset == 1 && k == 2
                let hour = Int(time.prefix(2)) ?? 0
                return PGCTimelineEpisode(
                    seasonID: m.id, episodeID: delayed ? nil : m.id * 100 + number, title: m.title,
                    episodeTitle: "第\(number)\(pgcUnit(channel))", time: time,
                    publishDate: calendar.date(byAdding: .hour, value: hour, to: date), isPublished: published,
                    cover: pgcPoster(m), episodeCover: URL(string: "mock://cover/\(m.art * 7 + number)"),
                    isDelayed: delayed, delayReason: delayed ? "制作原因，本周停更" : nil)
            }
            let weekday = ((parts.weekday ?? 1) + 5) % 7 + 1   // Calendar: 1 = Sunday; timetable: 1 = Monday
            return PGCTimelineDay(date: date, dateText: "\(parts.month ?? 1)-\(parts.day ?? 1)", weekday: weekday,
                                  isToday: offset == 0, episodes: episodes)
        }
    }

    // MARK: - Index

    private static let pgcAreaCodes = ["中国大陆": "1", "日本": "2", "美国": "3", "英国": "4", "中国香港": "6", "韩国": "8", "法国": "9"]

    private static func pgcStyleID(_ name: String) -> String {
        let all = pgcFillerStyles.values.flatMap { $0 }
        return String(10010 + (all.firstIndex(of: name) ?? 99))
    }

    private static func pgcOption(_ value: String, _ name: String) -> PGCIndexOption { PGCIndexOption(value: value, name: name) }

    static func pgcIndexFilters(_ channel: PGCChannel) -> PGCIndexFilters {
        let all = pgcOption("-1", "全部")
        let years = [all] + (2018...2026).reversed().map { pgcOption("[\($0),\($0 + 1))", "\($0)") }
            + [pgcOption("[1980,2018)", "更早")]
        let styles = [all] + (pgcFillerStyles[channel] ?? []).map { pgcOption(pgcStyleID($0), $0) }
        let paid = [all, pgcOption("1", "免费"), pgcOption("2,6", "付费"), pgcOption("4,6", "大会员")]
        let finished = [all, pgcOption("1", "完结"), pgcOption("0", "连载")]
        let other = "1,4,5,6,7,8,9,10"
        let filters: [PGCIndexFilter]
        let orders: [PGCIndexOrder]
        switch channel {
        case .anime, .guochuang:
            filters = [
                PGCIndexFilter(field: "season_version", name: "类型", options: [all, pgcOption("1", "正片"), pgcOption("2", "电影"), pgcOption("3", "其他")]),
                PGCIndexFilter(field: "spoken_language_type", name: "配音", options: [all, pgcOption("1", "原声"), pgcOption("2", "中文配音")]),
                PGCIndexFilter(field: "area", name: "地区", options: channel == .anime
                               ? [all, pgcOption("2", "日本"), pgcOption("3", "美国"), pgcOption(other, "其他")]
                               : [all, pgcOption("1", "中国大陆"), pgcOption("2,3,4,5,6,7,8,9,10", "其他")]),
                PGCIndexFilter(field: "is_finish", name: "状态", options: finished),
                PGCIndexFilter(field: "copyright", name: "版权", options: [all, pgcOption("3", "独家"), pgcOption("1,2,4", "其他")]),
                PGCIndexFilter(field: "season_status", name: "付费", options: paid),
                PGCIndexFilter(field: "season_month", name: "季度", options: [all, pgcOption("1", "1月"), pgcOption("4", "4月"), pgcOption("7", "7月"), pgcOption("10", "10月")]),
                PGCIndexFilter(field: "year", name: "年份", options: years),
                PGCIndexFilter(field: "style_id", name: "风格", options: styles),
            ]
            orders = [PGCIndexOrder(field: "3", name: "追番人数", allowsAscending: true),
                      PGCIndexOrder(field: "0", name: "更新时间", allowsAscending: true),
                      PGCIndexOrder(field: "4", name: "最高评分", allowsAscending: false),
                      PGCIndexOrder(field: "2", name: "播放数量", allowsAscending: true),
                      PGCIndexOrder(field: "5", name: "开播时间", allowsAscending: true)]
        case .movie, .tv, .documentary, .variety:
            filters = [
                PGCIndexFilter(field: "area", name: "地区", options: [all, pgcOption("1", "中国大陆"), pgcOption("3", "美国"), pgcOption("2", "日本"), pgcOption("4,5,6,7,8,9,10", "其他")]),
                PGCIndexFilter(field: "style_id", name: "风格", options: styles),
                PGCIndexFilter(field: "year", name: "年份", options: years),
                PGCIndexFilter(field: "season_status", name: "付费", options: paid),
            ]
            orders = [PGCIndexOrder(field: "2", name: "播放数量", allowsAscending: true),
                      PGCIndexOrder(field: "0", name: "更新时间", allowsAscending: true),
                      PGCIndexOrder(field: channel == .movie ? "6" : "5", name: channel == .movie ? "上映时间" : "开播时间", allowsAscending: true),
                      PGCIndexOrder(field: "4", name: "最高评分", allowsAscending: false)]
        }
        return PGCIndexFilters(filters: filters, orders: orders)
    }

    /// The value of an index filter field for a mock season.
    private static func pgcAttribute(_ field: String, of m: PGCMock) -> String? {
        switch field {
        case "season_version": m.episodes == 1 ? "2" : "1"
        case "spoken_language_type": m.dubbed ? "2" : "1"
        case "area": pgcAreaCodes[m.area] ?? "10"
        case "is_finish": m.finished ? "1" : "0"
        case "copyright": m.exclusive ? "3" : "1"
        case "season_status": switch m.access { case .free: "1"; case .paid: "2"; case .membership: "4" }
        case "season_month": String(m.month)
        case "style_id": m.styles.first.map(pgcStyleID)
        default: nil
        }
    }

    private static func pgcMatches(_ m: PGCMock, _ filters: [String: String]) -> Bool {
        filters.allSatisfy { field, value in
            if field == "year" {
                // "[2026,2027)"
                let bounds = value.trimmingCharacters(in: CharacterSet(charactersIn: "[)")).split(separator: ",").compactMap { Int($0) }
                guard bounds.count == 2 else { return true }
                return (bounds[0]..<bounds[1]).contains(m.year)
            }
            guard let own = pgcAttribute(field, of: m) else { return true }
            return value.split(separator: ",").contains { $0 == own }
        }
    }

    static func pgcIndex(_ channel: PGCChannel, order: String, filters: [String: String], page: Int) -> PGCIndexPage {
        let follow = channel == .anime || channel == .guochuang ? "追番" : "追剧"
        let found = pgcPool(channel).filter { pgcMatches($0, filters) }.sorted { a, b in
            switch order {
            case "3": a.followers > b.followers
            case "4": (a.rating ?? 0) > (b.rating ?? 0)
            case "2": a.views > b.views
            default: (a.year, a.month, a.id) > (b.year, b.month, b.id)
            }
        }
        let size = 20
        let slice = found.dropFirst((page - 1) * size).prefix(size)
        let cards = slice.map { m in
            let stat: String? = switch order {
            case "3": "\(BiliFormat.count(m.followers))\(follow)"
            case "4": m.rating.map { String(format: "%.1f分", $0) }
            case "2": m.views > 0 ? "\(BiliFormat.count(m.views))次播放" : nil
            case "0": pgcProgressText(m)
            default: "\(m.year)年\(m.month)月"
            }
            return pgcCard(m, statText: stat)
        }
        return PGCIndexPage(cards: cards, total: found.count, nextPage: page * size < found.count ? page + 1 : nil)
    }

    // MARK: - Season

    private static let pgcEpisodeNames = [
        "启程", "写错地址的星图", "雨夜来客", "无人知晓的约定", "灯火", "回声", "夏至", "群星之间", "迷路的信", "第一场雪",
        "潮汐", "微光", "远方的钟声", "告别与重逢", "风的形状", "不眠之夜", "旧照片", "归途", "星落之时", "晨光",
        "约定的地方", "没有寄出的明信片", "白昼的月亮", "最后一班车", "海边的图书馆", "第二次初见", "雪停之后",
        "灯塔的另一边", "长夜将尽", "你好，再见", "致远方", "回到起点",
    ]

    private static let pgcPeople = ["星川 遥", "雾岛 葵", "白濑 凛", "早见 真琴", "椎名 澪", "高森 千寻", "藤宫 透", "水濑 晴"]
    private static let pgcChinesePeople = ["林知远", "周以宁", "沈清和", "陆星辰", "许南枝", "顾明川", "江一川", "叶初晴"]
    private static let pgcCharacters = ["林夕", "阿岚", "七海", "小满", "千秋", "朝颜"]
    private static let pgcOriginalTitles = [9000: "Stellar Voyager Season 2", 9010: "Stellar Voyager", 9001: "Rainy Alley Detectives",
                                         9004: "Summer Étude", 9012: "Stardust Post Office"]

    static func pgcSeasonID(episodeID: Int) -> Int { episodeID / 100 }

    private static func pgcEpisode(_ m: PGCMock, number: Int) -> PGCEpisode {
        let unit = Self.pgcUnit(m.channel)
        let isMovie = m.episodes == 1
        let membership = m.access == .membership || (m.membersFrom.map { number >= $0 } ?? false)
        let paid = m.access == .paid
        let badge: PGCBadge? = m.lock == .region ? PGCBadge(text: "受限", color: "#999999")
            : membership ? PGCBadge(text: "会员", color: "#FB7299") : paid ? PGCBadge(text: "付费", color: "#FB7299") : nil
        let name = pgcEpisodeNames[(m.id + number * 5) % pgcEpisodeNames.count]
        let minutes = switch m.channel {
        case .anime, .guochuang: 24
        case .tv: 45
        case .documentary: 50
        case .variety: 92
        case .movie: 108
        }
        return PGCEpisode(
            id: m.id * 100 + number, aid: m.id * 1000 + number, bvid: "BV1pgc\(m.id)\(number)", cid: m.id * 1000 + number,
            title: isMovie ? "正片" : "\(number)", longTitle: isMovie ? "" : name,
            displayTitle: isMovie ? "正片" : "第\(number)\(unit) \(name)", cover: URL(string: "mock://cover/\(m.art * 7 + number)"),
            duration: TimeInterval(minutes * 60 + (number * 37) % 90), badge: badge,
            status: membership ? 13 : (paid ? 8 : 2), isRegionLimited: m.lock == .region,
            published: Date(timeIntervalSince1970: 1_796_000_000 - Double((m.episodes - number) * 7 * 86_400)))
    }

    private static func pgcExtras(_ m: PGCMock) -> [PGCSection] {
        func clip(_ j: Int, _ title: String, _ long: String) -> PGCEpisode {
            PGCEpisode(id: m.id * 100 + 90 + j, aid: m.id * 1000 + 90 + j, bvid: "BV1pgc\(m.id)x\(j)", cid: m.id * 1000 + 90 + j,
                       title: title, longTitle: long, displayTitle: "\(title) \(long)",
                       cover: URL(string: "mock://cover/\(m.art * 11 + j)"), duration: TimeInterval(70 + j * 23),
                       badge: PGCBadge(text: "预告", color: "#00C0FF"), status: 2, isRegionLimited: m.lock == .region, published: nil)
        }
        switch m.id {
        case 9000:
            return [PGCSection(id: 900_091, title: "预告花絮", episodes: [clip(1, "PV1", "先导预告"), clip(2, "PV2", "正式预告"),
                                                                     clip(3, "OP", "无字幕片头「远航」"), clip(4, "ED", "无字幕片尾「回声」")]),
                    PGCSection(id: 900_092, title: "特别篇", episodes: [clip(6, "SP", "远航号的休息日")])]
        case 9008:
            return [PGCSection(id: 900_891, title: "预告", episodes: [clip(1, "预告", "先导预告"), clip(2, "预告", "定档预告")])]
        case 9002:
            return [PGCSection(id: 900_291, title: "幕后花絮", episodes: [clip(1, "花絮", "拍摄手记（上）"), clip(2, "花絮", "拍摄手记（下）")])]
        default:
            return m.id < 9100 && m.episodes > 1 ? [PGCSection(id: m.id * 100 + 91, title: "预告花絮", episodes: [clip(1, "PV", "正式预告")])] : []
        }
    }

    private static func pgcCredits(_ m: PGCMock) -> (staff: String, cast: String) {
        let k = m.id % 4
        switch m.channel {
        case .anime:
            return ("原作：\(pgcPeople[k])\n导演：\(pgcPeople[k + 1])\n系列构成：\(pgcPeople[k + 2])\n角色设计：\(pgcPeople[k + 3])\n音乐：\(pgcPeople[k + 4])\n动画制作：青檐工作室",
                    pgcCharacters.enumerated().map { "\($1)：\(pgcPeople[($0 + k) % pgcPeople.count])" }.joined(separator: "\n"))
        case .guochuang:
            return ("原作：\(pgcChinesePeople[k])\n导演：\(pgcChinesePeople[k + 1])\n编剧：\(pgcChinesePeople[k + 2])\n动画制作：白鹭动画",
                    pgcCharacters.prefix(4).enumerated().map { "\($1)：\(pgcChinesePeople[($0 + k + 3) % pgcChinesePeople.count])" }.joined(separator: "\n"))
        case .documentary:
            return ("总导演：\(pgcChinesePeople[k])\n摄影：\(pgcChinesePeople[k + 1])\n解说：\(pgcChinesePeople[k + 2])\n出品：远山纪录片社", "")
        case .movie, .tv, .variety:
            return ("导演：\(pgcChinesePeople[k])\n编剧：\(pgcChinesePeople[k + 1])\n制片：南山影业",
                    pgcCharacters.prefix(4).enumerated().map { "\($1)：\(pgcChinesePeople[($0 + k + 2) % pgcChinesePeople.count])" }.joined(separator: "\n"))
        }
    }

    static func pgcSeason(id: Int, user: PGCUserStatus, bare: Bool) -> PGCSeason {
        let m = pgcMock(id)
        let started: Bool
        let releaseText: String?
        if case let .upcoming(text) = m.lock { started = false; releaseText = text } else { started = true; releaseText = nil }
        let unit = Self.pgcUnit(m.channel)
        let siblings = m.series.map { series in
            pgcCurated.filter { $0.series == series }.sorted { $0.year < $1.year }.map {
                PGCSeasonCard(seasonID: $0.id, title: $0.seasonTitle ?? $0.title, cover: pgcPoster($0), horizontalCover: pgcArt($0),
                              progressText: pgcProgressText($0), seasonType: $0.channel.rawValue)
            }
        } ?? []
        let follow = m.channel == .anime || m.channel == .guochuang ? "追番" : "追剧"
        let (staff, cast) = pgcCredits(m)
        return PGCSeason(
            seasonID: m.id, mediaID: m.id + 20_000_000, seasonType: m.channel.rawValue, title: m.title,
            originalTitle: pgcOriginalTitles[m.id],
            cover: pgcPoster(m), horizontalCover: m.id % 5 == 3 ? nil : pgcArt(m),
            synopsis: m.synopsis ?? "\(m.tagline)。这是一部用来演示的虚构作品，片名、人物和制作团队都是编的。",
            rating: m.rating, ratingCount: m.rating == nil ? nil : m.followers / 40,
            stats: PGCSeasonStats(views: m.views, danmakus: m.views / 40, followers: m.followers, coins: m.views / 300,
                                  likes: m.views / 30, replies: m.views / 900, shares: m.views / 2000,
                                  followText: "\(BiliFormat.count(m.followers))\(follow)"),
            publishText: started ? "\(m.year)年\(m.month)月\(m.id % 27 + 1)日" : nil,
            updateText: releaseText ?? m.schedule ?? (m.channel == .movie ? "\(m.year)年\(String(format: "%02d", m.month))月\(m.id % 27 + 1)日上映"
                : m.finished ? "已完结, 全\(m.episodes)\(unit)" : "更新至第\(m.episodes)\(unit)"),
            isFinished: m.finished, isStarted: started, areas: [m.area], styles: m.styles, staff: staff, cast: cast,
            episodes: bare || !started ? [] : (1...max(1, m.episodes)).map { pgcEpisode(m, number: $0) },
            sections: bare ? [] : pgcExtras(m), siblings: bare ? [] : siblings, user: user,
            rights: PGCRights(regionLimited: m.lock == .region, allowsPreview: m.access != .free,
                              requiresMembership: m.access == .membership, isPaid: m.access == .paid,
                              price: m.access == .paid ? "6.0" : nil,
                              paymentTip: m.access == .membership ? "大会员专享观看特权哦~" : nil))
    }

    static func pgcRelated(seasonID: Int) -> [PGCSeasonCard] {
        let m = pgcMock(seasonID)
        return pgcPool(m.channel).filter { $0.id != seasonID && $0.series == nil }.prefix(12).map { pgcCard($0) }
    }

    /// What the play URL says about an episode: refused for region, DRM, not released, 大会员 and paid content.
    static func pgcRefusal(episodeID: Int) -> PGCPlaybackError? {
        let m = pgcMock(pgcSeasonID(episodeID: episodeID))
        let number = episodeID % 100
        switch m.lock {
        case .region: return .regionLocked
        case .drm: return .drmProtected
        case let .upcoming(text): return number >= 90 ? nil : .notYetPublished(releaseText: text)
        case .none: break
        }
        if number >= 90 { return nil }   // trailers and extras are free
        if m.access == .membership || (m.membersFrom.map { number >= $0 } ?? false) { return .membershipRequired }
        if m.access == .paid { return .paymentRequired }
        return nil
    }

    // MARK: - Follow list

    static func pgcFollowPage(_ follows: [MockPGCStore.Follow], page: Int) -> PGCFollowPage {
        let size = 24
        let items = follows.dropFirst((page - 1) * size).prefix(size).map { follow in
            let m = pgcMock(follow.seasonID)
            return PGCFollowItem(card: pgcCard(m), status: follow.status,
                                 watchProgress: follow.episode.map { "看到第\($0)\(pgcUnit(m.channel))" })
        }
        return PGCFollowPage(items: items, total: follows.count, nextPage: page * size < follows.count ? page + 1 : nil)
    }
}

/// The mock account's 追番 and 追剧 and how far it has watched, changed by the follow actions for
/// the rest of the session. `-loggedOut` starts without an account.
actor MockPGCStore {
    struct Follow: Sendable {
        let seasonID: Int
        var status: PGCFollowStatus
        /// Last watched episode number.
        var episode: Int?
    }

    static let shared = MockPGCStore()

    private let isLoggedIn = !LaunchOptions.flag("-loggedOut")
    private var entries: [Follow] = [
        Follow(seasonID: 9000, status: .watching, episode: 5), Follow(seasonID: 9015, status: .watching, episode: 2),
        Follow(seasonID: 9007, status: .watching, episode: 4), Follow(seasonID: 9014, status: .watching, episode: 8),
        Follow(seasonID: 9017, status: .watching, episode: 5), Follow(seasonID: 9012, status: .wantToWatch),
        Follow(seasonID: 91_006, status: .watching, episode: 3), Follow(seasonID: 94_003, status: .watching, episode: 7),
        Follow(seasonID: 91_012, status: .wantToWatch), Follow(seasonID: 9016, status: .watched, episode: 24),
        Follow(seasonID: 9013, status: .watched, episode: 13), Follow(seasonID: 9010, status: .watched, episode: 12),
        Follow(seasonID: 9022, status: .watching, episode: 12), Follow(seasonID: 9027, status: .watching, episode: 3),
        Follow(seasonID: 9023, status: .watching, episode: 10), Follow(seasonID: 95_006, status: .watching, episode: 5),
        Follow(seasonID: 9025, status: .wantToWatch), Follow(seasonID: 9020, status: .wantToWatch),
        Follow(seasonID: 9005, status: .watched, episode: 12), Follow(seasonID: 93_004, status: .watched, episode: 6),
    ]
    /// Seconds into the last watched episode.
    private let positions = [9000: 812, 9015: 300, 9007: 600, 9014: 1300, 9017: 900, 9022: 1500, 9027: 2000, 9023: 900]

    private static func kind(_ seasonID: Int) -> PGCFollowKind {
        let channel = MockCatalog.pgcMock(seasonID).channel
        return channel == .anime || channel == .guochuang ? .anime : .drama
    }

    func user(seasonID: Int) -> PGCUserStatus {
        guard isLoggedIn else {
            return PGCUserStatus(isLoggedIn: false, isFollowing: false, followStatus: nil, hasPaid: false,
                                 lastEpisodeID: nil, lastPosition: nil)
        }
        let follow = entries.first { $0.seasonID == seasonID }
        let position = follow?.episode != nil ? positions[seasonID] : nil
        return PGCUserStatus(isLoggedIn: true, isFollowing: follow != nil, followStatus: follow?.status, hasPaid: false,
                             lastEpisodeID: position == nil ? nil : follow?.episode.map { seasonID * 100 + $0 },
                             lastPosition: position.map(TimeInterval.init))
    }

    func follows(kind: PGCFollowKind, status: PGCFollowStatus?) -> [Follow] {
        entries.filter { Self.kind($0.seasonID) == kind && (status == nil || $0.status == status) }
    }

    func setFollow(seasonID: Int, _ on: Bool) {
        if on {
            guard !entries.contains(where: { $0.seasonID == seasonID }) else { return }
            entries.insert(Follow(seasonID: seasonID, status: .wantToWatch), at: 0)
        } else {
            entries.removeAll { $0.seasonID == seasonID }
        }
    }

    func setStatus(seasonID: Int, _ status: PGCFollowStatus) {
        guard let i = entries.firstIndex(where: { $0.seasonID == seasonID }) else { return }
        entries[i].status = status
    }
}
