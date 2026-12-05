import Foundation
import BiliKit

/// Fictional live rooms, areas and streamers for `-useMocks`. Rooms 7000…7005 match
/// `MockCatalog.liveRooms`; the streamers of 7006 and 7007 are the uploaders the mock account follows.
/// Special rooms: 7090 is offline, 7091 is region-blocked, and an unknown id (7404) does not exist.
extension MockCatalog {
    /// (title, streamer uid, streamer name, parent area id, area id, viewers)
    private static let liveRows: [(String, Int, String, Int, Int, Int)] = [
        ("通关前的最后一夜：独立游戏马拉松", 2001, "深夜单机馆", 6, 235, 23_400),
        ("下雨天的老歌点播，陪你到天亮", 2002, "海边电台", 5, 190, 8_642),
        ("从一块原木到一把椅子 · 第三天", 2003, "木工老陈", 10, 627, 12_310),
        ("海拔四千米，等一场日照金山", 2004, "山野直播间", 10, 123, 56_020),
        ("肖邦练习曲，今天死磕第四首", 2005, "钢琴练习生", 1, 145, 31_200),
        ("一起写代码：从零做一个天气 App", 2006, "编程自习室", 11, 376, 9_876),
        ("凌晨的城市漫游，走完老城区再回家", 103, "夜行纪录", 10, 123, 44_100),
        ("骑行川藏线第十二天：翻越东达山", 108, "在路上的阿哲", 10, 123, 128_300),
        ("春季联赛常规赛 第六周", 2009, "星落电竞", 13, 561, 982_000),
        ("期末周陪你自习，番茄钟五十分钟一轮", 2010, "小鹿学姐", 11, 376, 27_300),
        ("今晚做一锅潮汕牛肉火锅", 2011, "阿七的厨房", 10, 215, 19_050),
        ("五只小猫满月啦，猫房全天直播", 2012, "橘猫一家", 10, 369, 68_400),
        ("雨声和翻书声，助眠到天亮", 2013, "竹林听雨", 5, 193, 11_020),
        ("怀旧夜：一命通关横版射击", 2014, "老周的老游戏", 6, 237, 7_428),
        ("新衣装首播！今晚唱到十二点", 2015, "月下虚拟社", 9, 372, 156_000),
        ("冲分夜，今天必须上大师", 2016, "枪火研究所", 2, 329, 35_100),
        ("从零开局的帝国经营，第四十天", 2017, "星际指挥官", 2, 240, 8_893),
        ("拆解一台三十年前的随身听", 2018, "小林说科技", 11, 375, 22_400),
        ("观众出题我来拼：最难的拼图挑战", 2019, "方块大师", 3, 35, 6_031),
        ("一支舞跳一百遍，练到满意为止", 2020, "南城舞室", 1, 207, 16_200),
        ("一座城的千年：从城墙讲起", 2021, "历史夜话", 11, 377, 13_300),
        ("排练室直播：新歌第一次完整演一遍", 2022, "回声乐队", 1, 21, 49_000),
        ("恐怖解谜新作，全程不开灯", 2023, "夜雾探险", 6, 276, 38_700),
        ("观众用弹幕控制角色，一起闯关", 2024, "弹幕大乱斗", 15, 664, 26_100),
        ("今晚聊聊：最近一次被陌生人温暖", 2025, "晚风小酒馆", 14, 701, 5_512),
        ("试了二十款保温杯，只推荐这三个", 2026, "好物研究社", 300, 301, 3_307),
    ]

    /// (id, name, sub-areas as (id, name))
    private static let areaRows: [(Int, String, [(Int, String)])] = [
        (1, "娱乐", [(21, "视频唱见"), (207, "舞见"), (145, "音乐"), (868, "脱口秀")]),
        (2, "网游", [(86, "竞技对战"), (329, "射击对战"), (83, "角色扮演"), (240, "策略经营")]),
        (3, "手游", [(35, "休闲益智"), (163, "卡牌对战"), (255, "动作冒险")]),
        (6, "单机游戏", [(235, "独立游戏"), (236, "主机游戏"), (237, "怀旧经典"), (276, "恐怖解谜")]),
        (9, "虚拟主播", [(371, "虚拟日常"), (372, "虚拟歌姬"), (373, "虚拟游戏")]),
        (5, "电台", [(190, "聊天电台"), (192, "唱见电台"), (193, "助眠")]),
        (10, "生活", [(123, "户外"), (215, "美食"), (627, "手工"), (369, "萌宠"), (646, "日常")]),
        (11, "知识", [(376, "学习陪伴"), (375, "科技"), (377, "人文历史"), (378, "编程")]),
        (13, "赛事", [(561, "电竞赛事"), (562, "体育赛事")]),
        (15, "互动玩法", [(663, "互动游戏"), (664, "弹幕互动")]),
        (14, "聊天", [(701, "聊天室"), (702, "情感")]),
        (300, "购物", [(301, "好物分享")]),
    ]

    /// Parent areas with their sub-areas. Mock sub-areas have no icons.
    static let liveAreas: [LiveArea] = areaRows.map { parent in
        LiveArea(id: parent.0, name: parent.1,
                 subAreas: parent.2.map { LiveSubArea(id: $0.0, parentID: parent.0, name: $0.1, icon: nil) })
    }

    /// The rooms of `liveRows`, ids 7000….
    static let liveCards: [LiveRoomCard] = liveRows.enumerated().map { index, row in
        let area = liveAreas.first { $0.id == row.3 }
        // Followed uploaders keep their uploader avatar; other streamers continue `liveRooms`' avatars.
        let face = row.1 < 1000 ? "mock://avatar/\(row.1)" : "mock://avatar/\(index + 20)"
        return LiveRoomCard(roomID: 7000 + index, title: row.0, cover: URL(string: "mock://cover/\(index + 40)"), keyframe: nil,
                            streamerUID: row.1, streamerName: row.2, streamerFace: URL(string: face),
                            areaID: row.4, areaName: area?.subAreas.first { $0.id == row.4 }?.name,
                            parentAreaID: row.3, parentAreaName: area?.name,
                            viewersText: BiliFormat.count(row.5) + "人看过")
    }

    /// Live now among the streamers the mock account follows (uploaders 103 and 108).
    static var liveFollowed: [LiveRoomCard] { liveCards.filter { $0.streamerUID == 103 || $0.streamerUID == 108 } }

    /// The live home, 15 rooms a page for six pages. After the catalog runs out the rooms repeat
    /// under new ids (7100…7163). Like the real service, page 3 and later need login.
    static func liveRecommended(page: Int) throws -> LiveRoomPage {
        if page >= 3, LaunchOptions.flag("-loggedOut") { throw LiveError.loginRequired }
        let rooms = (0..<15).map { i in liveCard(at: (page - 1) * 15 + i) }
        return LiveRoomPage(rooms: rooms, nextPage: page < 6 ? page + 1 : nil)
    }

    /// The rooms of one area; `areaID` 0 is the whole parent area. One page.
    static func liveRooms(parentAreaID: Int, areaID: Int, page: Int) -> LiveRoomPage {
        guard page == 1 else { return LiveRoomPage(rooms: [], nextPage: nil) }
        let rooms = liveCards.filter { $0.parentAreaID == parentAreaID && (areaID == 0 || $0.areaID == areaID) }
        return LiveRoomPage(rooms: rooms, nextPage: nil)
    }

    /// The room behind any id the mock lists hand out.
    static func liveCard(id: Int) -> LiveRoomCard? {
        switch id {
        case 7000..<(7000 + liveCards.count): liveCards[id - 7000]
        case 7100..<7200: liveCard(at: id - 7100 + liveCards.count)
        case 7090: offlineRoom
        case 7091: blockedRoom
        default: nil
        }
    }

    /// The room detail of a mock id; `offline` comes from the scenario (room 7090 is offline unless it
    /// starts). Throws ``LiveError/roomNotFound`` for an id no list hands out.
    static func liveRoomInfo(id: Int, offline: Bool) throws -> LiveRoomInfo {
        guard let card = liveCard(id: id) else { throw LiveError.roomNotFound }
        let index = id % 100
        return LiveRoomInfo(
            roomID: card.roomID, shortID: nil, status: offline ? .offline : .live, title: card.title,
            description: "这是一段演示用的直播间简介，内容是虚构的。", tags: [], cover: card.cover, keyframe: nil,
            liveSince: offline ? nil : Date().addingTimeInterval(-Double(25 + index * 37) * 60),
            areaID: card.areaID, areaName: card.areaName, parentAreaID: card.parentAreaID, parentAreaName: card.parentAreaName,
            streamer: LiveStreamer(uid: card.streamerUID, name: card.streamerName, face: card.streamerFace,
                                   followers: 12_000 + index * 7_919),
            viewersText: offline ? nil : card.viewersText,
            announcement: offline ? "每周六晚上八点开播，这周休息一次。" : nil)
    }

    /// `liveCards` repeated under fresh ids once `position` runs past the catalog.
    private static func liveCard(at position: Int) -> LiveRoomCard {
        let base = liveCards[position % liveCards.count]
        guard position >= liveCards.count else { return base }
        return LiveRoomCard(roomID: 7100 + position - liveCards.count, title: base.title, cover: base.cover, keyframe: nil,
                            streamerUID: base.streamerUID, streamerName: base.streamerName, streamerFace: base.streamerFace,
                            areaID: base.areaID, areaName: base.areaName, parentAreaID: base.parentAreaID,
                            parentAreaName: base.parentAreaName, viewersText: base.viewersText)
    }

    private static let offlineRoom = LiveRoomCard(
        roomID: 7090, title: "周末读书会：这周读一本关于海的书", cover: URL(string: "mock://cover/66"), keyframe: nil,
        streamerUID: 2090, streamerName: "书页沙沙", streamerFace: URL(string: "mock://avatar/90"),
        areaID: 377, areaName: "人文历史", parentAreaID: 11, parentAreaName: "知识", viewersText: nil, isLive: false)

    private static let blockedRoom = LiveRoomCard(
        roomID: 7091, title: "海外联赛转播", cover: URL(string: "mock://cover/67"), keyframe: nil,
        streamerUID: 2091, streamerName: "远方体育", streamerFace: URL(string: "mock://avatar/91"),
        areaID: 562, areaName: "体育赛事", parentAreaID: 13, parentAreaName: "赛事", viewersText: "3.2万人看过")
}
