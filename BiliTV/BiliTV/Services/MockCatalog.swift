import Foundation
import BiliKit

/// Fictional content for `-useMocks`, previews and screenshots. Titles and names are invented;
/// artwork is drawn by `MockArt` from `mock://` URLs. Nothing here is real Bilibili data.
enum MockCatalog {
    struct Uploader: Sendable, Hashable {
        let mid: Int
        let name: String
        let fans: Int
        var face: URL? { URL(string: "mock://avatar/\(mid)") }
    }

    static let uploaders: [Uploader] = [
        Uploader(mid: 101, name: "山海纪行", fans: 4_930_000),
        Uploader(mid: 102, name: "慢行者老周", fans: 820_000),
        Uploader(mid: 103, name: "夜行纪录", fans: 1_260_000),
        Uploader(mid: 104, name: "厨房里的物理课", fans: 2_140_000),
        Uploader(mid: 105, name: "北纬六十九度", fans: 610_000),
        Uploader(mid: 106, name: "数码拾荒", fans: 356_000),
        Uploader(mid: 107, name: "像素工坊", fans: 198_000),
        Uploader(mid: 108, name: "在路上的阿哲", fans: 1_870_000),
        Uploader(mid: 109, name: "听见自然", fans: 430_000),
        Uploader(mid: 110, name: "B 面电台", fans: 275_000),
    ]

    /// (title, uploader index, seconds, plays, seconds watched or 0)
    private static let videoRows: [(String, Int, Int, Int, Int)] = [
        ("在世界尽头的火山岛住七天", 0, 1820, 4_350_000, 768),
        ("阿尔卑斯的清晨，一个人走完十四公里", 1, 1445, 880_000, 310),
        ("凌晨三点的城市，还醒着的人", 2, 2892, 2_120_000, 1862),
        ("把一碗面拆开讲：汤头、碱水和火候", 3, 1113, 1_560_000, 520),
        ("极光猎人日记：零下三十度等一道绿光", 4, 1502, 640_000, 135),
        ("桌面改造第三年，我只留下了这五样东西", 5, 862, 123_000, 0),
        ("独立游戏开发日志 27：终于把手感做对了", 6, 1268, 86_000, 0),
        ("骑摩托穿过戈壁的第九天，车坏在了无人区", 7, 1971, 310_000, 0),
        ("雨后森林的声音，两小时自然白噪音", 8, 7390, 52_000, 0),
        ("海边读书会：一本改变我时间观的书", 9, 1120, 94_000, 0),
        ("视频播客：聊聊这十年的华语独立音乐", 9, 4356, 27_000, 0),
        ("在零下二十度的雪山小屋住一晚", 0, 1577, 440_000, 0),
        ("一座老城的黄昏，四十年没变的街口", 2, 962, 61_000, 0),
        ("星空下的盐湖，一整夜的 4K HDR 延时", 4, 492, 960_000, 0),
        ("米其林后厨的一天：从备料到收档", 3, 1485, 2_030_000, 0),
        ("我用一个月，把旧客厅改成了家庭影院", 5, 1170, 710_000, 0),
        ("进山三天，只带一口锅", 7, 1329, 1_420_000, 0),
        ("海岛民宿改造记：三个月，从毛坯到开业", 1, 1717, 890_000, 0),
        ("黑胶入门：第一张唱片该怎么选", 9, 746, 330_000, 0),
        ("沿着丝绸之路开一万公里（上）", 7, 2480, 1_870_000, 0),
        ("滑雪第三年，我终于敢上黑道了", 1, 665, 470_000, 0),
        ("一个人去北极圈过冬", 4, 2102, 1_210_000, 0),
        ("地铁末班车上的四个故事", 2, 955, 580_000, 0),
        ("第一次带爸妈去看雪山", 1, 1068, 2_660_000, 0),
    ]

    /// All mock videos. The first five carry watch progress, like a history.
    static let videos: [VideoCard] = videoRows.enumerated().map { index, row in
        let up = uploaders[row.1]
        return VideoCard(bvid: "BV1mock\(String(format: "%04d", index))", title: row.0,
                         cover: URL(string: "mock://cover/\(index)"), ownerName: up.name, ownerMID: up.mid, ownerFace: up.face,
                         durationText: BiliFormat.duration(row.2), durationSeconds: row.2, viewsText: BiliFormat.count(row.3),
                         published: Date(timeIntervalSince1970: 1_796_000_000 - Double(index) * 5400),
                         progress: row.4 > 0 ? row.4 : nil, page: row.4 > 0 ? 1 : nil)
    }

    /// `count` videos starting at `offset`, wrapping around, with ids made unique by `tag`.
    static func videos(_ count: Int, offset: Int = 0, tag: String = "") -> [VideoCard] {
        (0..<count).map { i in
            let source = videos[(offset + i) % videos.count]
            guard !tag.isEmpty || offset + i >= videos.count else { return source }
            return VideoCard(bvid: "\(source.bvid)\(tag)\(offset + i)", title: source.title, cover: source.cover,
                             ownerName: source.ownerName, ownerMID: source.ownerMID, ownerFace: source.ownerFace,
                             durationText: source.durationText, durationSeconds: source.durationSeconds,
                             viewsText: source.viewsText, published: source.published)
        }
    }

    /// Videos with watch progress.
    static var history: [VideoCard] { videos.filter { $0.progress != nil } }

    /// The detail of a mock video. `bvid` is a catalog id, with or without the suffix a feed adds.
    static func detail(bvid: String) throws -> VideoView {
        guard let index = videos.firstIndex(where: { bvid.hasPrefix($0.bvid) }) else { throw URLError(.fileDoesNotExist) }
        let card = videos[index], row = videoRows[index]
        // `VideoView` has no public initialiser, so it is decoded like a real response.
        let json: [String: Any] = [
            "bvid": bvid, "aid": 900_000 + index, "cid": 800_000 + index, "title": card.title, "duration": row.2,
            "pic": "mock://cover/\(index)",
            "owner": ["mid": card.ownerMID, "name": card.ownerName, "face": "mock://avatar/\(card.ownerMID)"],
            "pages": [["cid": 800_000 + index, "page": 1, "part": card.title, "duration": row.2]],
            "desc": "这是一段演示用的简介，内容是虚构的。",
            "pubdate": Int(1_796_000_000 - Double(index) * 5400),
            "stat": ["view": row.3, "danmaku": row.3 / 120, "like": row.3 / 18, "coin": row.3 / 60, "favorite": row.3 / 40],
        ]
        return try JSONDecoder().decode(VideoView.self, from: JSONSerialization.data(withJSONObject: json))
    }

    /// Anime, film and TV as poster models (2:3).
    static let seasons: [PosterModel] = [
        ("星海旅人 第二季", "更新至第 12 话", "9.8"), ("雨巷侦探社", "全 24 话", "9.5"), ("群山回响", "全 6 集", "9.3"),
        ("深海来信", "电影", "8.9"), ("夏日练习曲", "更新至第 8 话", "9.1"), ("长安十二食", "全 12 集", "9.4"),
        ("零下列车", "电影", "8.7"), ("我们的小行星", "更新至第 5 话", "9.0"),
    ].enumerated().map { index, row in
        PosterModel(id: "\(9000 + index)", title: row.0, posterURL: URL(string: "mock://poster/\(index + 3)"), subtitle: row.1, badge: row.2)
    }

    /// Live streamers as avatar models.
    static let liveRooms: [AvatarModel] = [
        ("深夜单机馆", "单机游戏"), ("海边电台", "聊天电台"), ("木工老陈", "手工"),
        ("山野直播间", "户外"), ("钢琴练习生", "音乐"), ("编程自习室", "学习陪伴"),
    ].enumerated().map { index, row in
        AvatarModel(id: "\(7000 + index)", name: row.0, avatarURL: URL(string: "mock://avatar/\(index + 20)"), subtitle: row.1, isLive: true)
    }
}
