import Foundation
import BiliKit

/// Fictional 热门 data for `-useMocks`.
extension MockCatalog {
    /// `count` catalog videos with ids made unique by `tag`, each with the next line of `reasons`.
    static func popularVideos(_ count: Int, offset: Int, tag: String, reasons: [String?]) -> [PopularVideo] {
        videos(count, offset: offset, tag: tag).enumerated().map { index, card in
            PopularVideo(card: card, reason: reasons[(offset + index) % reasons.count])
        }
    }

    /// 综合热门's tags; most videos have none.
    static let popularHotReasons: [String?] = ["百万播放", nil, "12万点赞", nil, nil, "千万播放", nil, "5万点赞", nil, nil]

    static let popularEditorNotes: [String?] = [
        "看完就想出发的一次旅行", "一碗面里的物理课", "零下三十度的耐心", "把桌面当作品来做", "手感是改出来的",
        "无人区里的修车课", "适合睡前听的雨声", "一本书改变的时间观", "十年华语独立音乐", "雪山小屋的一夜",
    ]

    static let popularAchievements: [String?] = [
        "全站排行榜最高第 1 名", "播放量突破千万", "2019 年度百大视频", "全站排行榜最高第 3 名", "被三百万人收藏",
        "一年里被反复翻出的经典", "全站排行榜最高第 2 名", "弹幕数突破百万",
    ]

    static let popularMustWatchSummary = "这些视频在站内被一遍遍翻出来，每一个都值得一看。"

    /// Issues 401 to 340 of 每周必看, newest first, a week apart.
    static let popularWeeklyIssues: [WeeklyIssue] = {
        let subjects = ["向着光走", "冬天的第一碗热汤", "在路上", "慢下来的一周", "山那边的海", "灯火可亲", "旧物新生",
                        "风吹过的地方", "夜航", "一起去看雪"]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let latest = calendar.date(from: DateComponents(year: 2026, month: 11, day: 20))!
        return (340...401).reversed().map { number in
            let start = calendar.date(byAdding: .day, value: -7 * (401 - number), to: latest)!
            let end = calendar.date(byAdding: .day, value: 6, to: start)!
            func md(_ d: Date) -> String {
                let c = calendar.dateComponents([.month, .day], from: d)
                return String(format: "%d.%02d", c.month!, c.day!)
            }
            let year = calendar.component(.year, from: start)
            return WeeklyIssue(number: number, title: subjects[number % subjects.count],
                               period: "\(year)第\(number)期 \(md(start)) - \(md(end))")
        }
    }()

    /// A ranking of seasons; the first eight are the catalog's seasons, so the season screen finds them.
    static func popularRankedSeasons(_ tab: RankingTab) -> [RankedSeason] {
        let more = ["灯塔守夜人", "松鼠镇的冬天", "第七号月台", "风之谷地", "纸飞机", "白夜行舟", "银河便利店", "云上书店", "旧城往事",
                    "极地来客", "小镇医生", "海底两万里", "星火", "远山的呼唤", "雾港", "花火与少年"]
        let titles = seasons.map(\.title) + more
        let isFilm = tab.kind == .seasons(seasonType: 2)
        return titles.enumerated().map { index, title in
            RankedSeason(rank: index + 1, seasonID: (index < seasons.count ? 9000 : 9100) + index, title: title,
                         cover: URL(string: "mock://poster/\(index + 3)"),
                         episodesText: isFilm ? "电影" : index % 3 == 0 ? "全 \(12 + index) 话" : "更新至第 \(4 + index % 9) 话",
                         rating: index % 4 == 3 ? nil : String(format: "%.1f分", 9.8 - Double(index) * 0.07),
                         viewsText: BiliFormat.count(98_000_000 / (index + 1)), followersText: BiliFormat.count(5_200_000 / (index + 1)),
                         badge: index % 5 == 0 ? "独家" : index % 5 == 2 ? "大会员" : nil)
        }
    }

    static let popularMusicChartIssues = [
        MusicChartIssue(id: 2330, number: 233, published: Date(timeIntervalSince1970: 1_795_996_800)),
        MusicChartIssue(id: 2320, number: 232, published: Date(timeIntervalSince1970: 1_795_392_000)),
    ]

    static let popularMusicChart: [MusicChartEntry] = {
        let songs = [("海边的信", "林间"), ("夜航船", "北岛乐队"), ("雪落下的声音", "周小满"), ("小行星", "南风"), ("等一场雨", "白鹿"),
                     ("旧唱片", "陈默"), ("山歌", "阿依"), ("末班车", "地下室乐团"), ("晚风", "苏苏"), ("灯塔", "程远"),
                     ("春日来信", "柠檬"), ("远方", "许言"), ("盐湖", "空白合唱团"), ("一万公里", "阿哲"), ("萤火", "小满"),
                     ("回声", "回声乐队"), ("北纬六十九度", "冰岛来信"), ("慢车", "老周"), ("十四公里", "山海"), ("晴天以后", "七月")]
        return songs.enumerated().map { index, song in
            MusicChartEntry(musicID: "MA\(100_000 + index)", rank: index + 1, title: song.0, singer: song.1, album: nil,
                            video: videos(1, offset: index, tag: "music")[0])
        }
    }()
}
