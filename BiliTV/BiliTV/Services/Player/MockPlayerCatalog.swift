import Foundation
import BiliKit

/// Fictional data for the player, the info panel and the detail page under `-useMocks`: video
/// details with a 合集 and a multi-part video, chapters, subtitles, comments, an AI summary and
/// seasons to play episodes from. Nothing here is real Bilibili data.
extension MockCatalog {
    // MARK: Video detail

    /// The 合集 that `BV1mock0000` opens, in order.
    static let playerCollectionMembers = [0, 11, 13, 21, 4, 7]

    /// Parts of the one multi-part video, `BV1mock0002`.
    static let playerParts = ["序：夜班公交", "便利店的灯", "出租车上的人", "天亮之前"]

    static func playerVideoDetail(bvid: String) throws -> VideoDetail {
        let index = videos.firstIndex { bvid.hasPrefix($0.bvid) } ?? bvid.utf8.reduce(0) { ($0 * 31 + Int($1)) % 9973 } % videos.count
        let card = videos[index]
        let up = uploaders.first { $0.mid == card.ownerMID } ?? uploaders[0]
        let views = Int(Double(card.viewsText.flatMap(playerParseCount) ?? 120_000))
        let seconds = card.durationSeconds ?? 900
        let parts: [VideoPart] = index == 2
            ? Self.playerParts.enumerated().map { VideoPart(cid: 800_100 + $0.offset, page: $0.offset + 1, title: $0.element, durationSeconds: seconds / 4) }
            : [VideoPart(cid: 800_000 + index, page: 1, title: card.title, durationSeconds: seconds)]
        let collection: VideoCollection? = playerCollectionMembers.contains(index) ? Self.playerCollection : nil
        return VideoDetail(
            bvid: bvid, aid: 900_000 + index, cid: parts[0].cid, title: card.title, cover: card.cover,
            description: playerDescriptions[index % playerDescriptions.count], published: card.published, durationSeconds: seconds,
            stats: VideoStats(views: views, danmaku: views / 120, replies: views / 300, favourites: views / 40,
                              coins: views / 60, shares: views / 500, likes: views / 18),
            owner: VideoOwner(mid: up.mid, name: up.name, face: up.face, followers: up.fans, isFollowing: [103, 108].contains(up.mid)),
            parts: parts,
            tags: ["旅行", "纪录片", "4K", "自然"].enumerated().map { VideoTag(id: $0.offset + 1, name: $0.element, kind: .tag) },
            collection: collection,
            honours: index == 0 ? [VideoHonour(kind: .weekly, text: "每周必看 第 312 期")] : [],
            related: videos.filter { $0.bvid != card.bvid }.map(\.playerWithoutProgress))
    }

    private static var playerCollection: VideoCollection {
        let episodes = playerCollectionMembers.enumerated().map { position, index in
            let v = videos[index]
            return VideoCollection.Episode(id: 70_000 + position, aid: 900_000 + index, bvid: v.bvid, cid: 800_000 + index,
                                           title: v.title, cover: v.cover, durationSeconds: v.durationSeconds ?? 900,
                                           views: v.viewsText.flatMap(playerParseCount), published: v.published)
        }
        return VideoCollection(id: 6_100, ownerMID: 101, title: "去地球的尽头", cover: URL(string: "mock://cover/0"),
                               intro: "一个人，一台相机，去那些地图边缘的地方。", episodeCount: episodes.count,
                               sections: [VideoCollection.Section(id: 1, title: "正片", episodes: episodes)])
    }

    private static let playerDescriptions = [
        "这一期我们在火山岛上住了整整七天：凌晨三点爬上火山口等日出，跟着渔民出海，在只有一家小卖部的村子里过了一个台风夜。\n拍摄设备：无人机、两台相机和一只坏掉的三脚架。\n背景音乐见评论区置顶。",
        "从山脚的小镇出发，沿着冰川边缘走完十四公里。路上遇到的每一个人，都把自己的故事讲给我听。",
        "城市在凌晨三点会换一副面孔。这部短片记录了四段夜里的工作和四个还醒着的人。",
        "一碗面里有多少物理和化学？这一期把汤头、碱水和火候一样一样拆开讲。",
    ]

    private static func playerParseCount(_ text: String) -> Int? {
        let digits = text.filter { $0.isNumber || $0 == "." }
        guard let value = Double(digits) else { return nil }
        if text.contains("亿") { return Int(value * 100_000_000) }
        if text.contains("万") { return Int(value * 10_000) }
        return Int(value)
    }

    // MARK: Player extras

    /// Chapters and highlights for `BV1mock0000`, inside the 98 seconds of the sample stream mock
    /// playback uses; subtitles for every video.
    static func playerInfo(aid: Int) -> PlayerInfo {
        let subtitles = [PlayerSubtitleOption(lan: "ai-zh", name: "中文（自动生成）", url: URL(string: "mock://subtitle/zh")!, isAI: true),
                         PlayerSubtitleOption(lan: "en-US", name: "English", url: URL(string: "mock://subtitle/en")!, isAI: false)]
        guard aid == 900_000 else { return PlayerInfo(subtitles: subtitles) }
        let chapters = [("出发：飞往世界尽头", 0), ("第一天：登岛", 16), ("火山口的清晨", 34), ("岛上的人", 55), ("离开", 78)]
        return PlayerInfo(
            chapters: chapters.enumerated().map { i, c in
                VideoChapter(title: c.0, start: c.1, end: i + 1 < chapters.count ? chapters[i + 1].1 : 98)
            },
            highlights: [VideoChapter(title: "火山口日出", start: 40, end: 48), VideoChapter(title: "鲸鱼出现", start: 70, end: 76)],
            subtitles: subtitles)
    }

    static func playerCaptions(_ track: PlayerSubtitleOption) -> [PlayerCaptionLine] {
        let lines = track.lan.hasPrefix("en")
            ? ["The first light on the island rises from behind the crater.", "We set off at three in the morning.",
               "Nobody here locks their door.", "The wind changed before the rain came."]
            : ["岛上的第一缕光，是从火山口背后升起来的。", "我们凌晨三点出发，打着头灯往上爬。",
               "这里的人出门从来不锁门。", "台风来之前，风先变了方向。"]
        return (0..<300).map { i in PlayerCaptionLine(from: Double(i * 5), to: Double(i * 5) + 4.2, text: lines[i % lines.count]) }
    }

    // MARK: Comments

    private static let playerCommentRows: [(String, String, Int, Int)] = [
        ("山海纪行", "感谢大家喜欢这一期！下一站去冰岛，想看什么在评论区告诉我。背景音乐是《海上来的风》。", 52_000, 318),
        ("看海的鲸", "0:41 火山口那段日出我暂停看了好久，这就是坐在电视前看 4K 的意义。", 38_200, 96),
        ("夜航船", "跟着镜头走了一趟，像自己也在岛上住了七天[大哭]太好看了[嗑瓜子]", 21_400, 41),
        ("一只柚子", "1:10 鲸鱼出来的时候我在沙发上叫出了声", 18_900, 27),
        ("北方有雪", "台风夜那段好真实，小卖部老板太可爱了。", 12_300, 18),
        ("吃面不加香菜", "求无人机型号！0:25 那个俯冲镜头太稳了", 9_870, 64),
        ("落日飞车", "已三连，期待冰岛篇。", 7_640, 5),
        ("林间小路", "UP 每次都把普通人的故事拍得很温柔。", 6_520, 9),
        ("木木", "1:22 渔民说的那句话我记下来了：海不欠谁的。", 5_410, 12),
        ("Nova", "看完立刻去查了机票，然后默默关掉了。", 4_980, 33),
        ("小满", "背景音乐太适合这个画面了", 3_200, 2),
        ("晚风", "第一次在电视上看 B 站，弹幕不挡脸真的舒服。", 2_150, 4),
    ]

    static func playerComments(aid: Int, sort: CommentSort, loggedIn: Bool) -> CommentFeed {
        var rows = Array(playerCommentRows.dropFirst().enumerated())
        if sort == .newest { rows.reverse() }
        let entries = rows.map { offset, row in playerCommentEntry(id: 5_000 + offset, row: row, mid: 20_000 + offset, hoursAgo: sort == .newest ? offset : offset * 7) }
        let pinned = playerCommentEntry(id: 4_999, row: playerCommentRows[0], mid: 101, hoursAgo: 30, pinned: true)
        let shown = loggedIn ? entries : Array(entries.prefix(3))
        return CommentFeed(pinned: [pinned], comments: shown, total: 1_284, next: nil)
    }

    static func playerReplies(root: Int, page: Int) -> CommentReplyPage {
        let texts = ["同感！", "我也是在这里暂停的", "UP 回复一下无人机型号吧", "已经看了三遍了", "冰岛篇冲", "这里的配乐是什么呀",
                     "画面太好看了", "下次带上我"]
        let replies = texts.enumerated().map { i, text in
            playerCommentEntry(id: root * 100 + page * 10 + i, row: ("回复用户\(i + 1)", text, 120 - i * 9, 0), mid: 30_000 + i, hoursAgo: i * 3)
        }
        return CommentReplyPage(root: nil, replies: replies, total: page == 1 ? 16 : 8, nextPage: page == 1 ? 2 : nil)
    }

    private static func playerCommentEntry(id: Int, row: (String, String, Int, Int), mid: Int, hoursAgo: Int, pinned: Bool = false) -> CommentEntry {
        let comment = Comment(id: id, userName: row.0, avatar: URL(string: "mock://avatar/\(id % 12 + 30)"), message: row.1,
                              likes: row.2, time: Date(timeIntervalSince1970: 1_796_000_000 - Double(hoursAgo) * 3600),
                              replyCount: row.3, replies: [])
        return CommentEntry(comment: comment, mid: mid, level: 5, isPinned: pinned, upLiked: id == 5_000, isByUploader: mid == 101,
                            pictures: row.1.contains("[大哭]") ? [URL(string: "mock://cover/4"), URL(string: "mock://cover/7")].compactMap { $0 } : [],
                            timeText: hoursAgo < 24 ? "\(max(1, hoursAgo)) 小时前" : "\(hoursAgo / 24) 天前",
                            replyText: row.3 > 0 ? "共 \(row.3) 条回复" : nil, labels: id == 5_000 ? ["UP主觉得很赞"] : [],
                            timestamps: playerTimestamps(row.1), emotes: playerEmotes(row.1))
    }

    /// The mock emotes, drawn as small avatars.
    private static func playerEmotes(_ text: String) -> [String: URL] {
        let codes = ["[大哭]": "mock://avatar/31", "[嗑瓜子]": "mock://avatar/34"]
        return codes.filter { text.contains($0.key) }.compactMapValues(URL.init(string:))
    }

    /// "4:05" → 245 s. (BiliKit's parser is internal; the mocks only need the simple form.)
    private static func playerTimestamps(_ text: String) -> [CommentTimestamp] {
        guard let regex = try? NSRegularExpression(pattern: #"\b(\d{1,2}):(\d{2})\b"#) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard let minutes = Int(ns.substring(with: m.range(at: 1))), let seconds = Int(ns.substring(with: m.range(at: 2))) else { return nil }
            return CommentTimestamp(text: ns.substring(with: m.range), seconds: minutes * 60 + seconds)
        }
    }

    // MARK: AI summary

    static func playerAISummary(bvid: String) -> AISummary? {
        guard bvid.hasPrefix("BV1mock0000") else { return nil }
        return AISummary(
            summary: "UP 主在一座火山岛上住了七天，记录了登岛、凌晨攀登火山口看日出、随渔民出海和台风夜的经历，并穿插岛上居民的生活和对“慢”的理解。",
            outline: [
                AISummary.Section(title: "登岛与第一印象", start: 16, points: [
                    AISummary.Point(text: "坐了三趟船才到岛上，全岛只有一家小卖部", start: 19),
                    AISummary.Point(text: "民宿老板讲岛上为什么不锁门", start: 27),
                ]),
                AISummary.Section(title: "火山口的日出", start: 34, points: [
                    AISummary.Point(text: "凌晨三点出发，两小时爬到火山口", start: 36),
                    AISummary.Point(text: "日出时云海从火山口溢出来", start: 41),
                ]),
                AISummary.Section(title: "出海和台风夜", start: 55, points: [
                    AISummary.Point(text: "跟着渔民出海，第一次看到鲸鱼", start: 70),
                    AISummary.Point(text: "台风夜在小卖部躲雨，听老板讲年轻时的事", start: 82),
                ]),
            ])
    }

    // MARK: Seasons to play

    /// Episodes are numbered `seasonID * 10 + n`. 9000 plays; 9002 is region-locked here; 9003 must be
    /// bought; 9100 has 26 episodes, more than the two dozen after which 选集 builds its row lazily (its
    /// ids run on to 91026). Any other episode id gets a one-episode season of its own, so lists built
    /// elsewhere play.
    static func playbackSeason(episodeID: Int) -> PGCSeason {
        let seasonID = episodeID / 10
        switch seasonID {
        case 9000:
            let titles = ["启航", "星图上没有的港口", "旧船长", "第七颗卫星", "回声", "雨季", "灯塔守夜人", "离港", "无风带",
                          "信号", "远方的来信", "归航"]
            // The sample stream is 98 s long: the intro and outro marks fit inside it.
            return playerSeasonFixture(id: 9000, title: "星海旅人 第二季", type: 1, poster: 3, cover: 1, titles: titles,
                          opening: 0...20, ending: 80...96)
        case 9002:
            return playerSeasonFixture(id: 9002, title: "群山回响", type: 3, poster: 5, cover: 5,
                          titles: ["雪线以上", "牧场", "河谷", "山里的学校", "迁徙", "回响"], regionLimited: true)
        case 9003:
            return playerSeasonFixture(id: 9003, title: "深海来信", type: 2, poster: 6, cover: 6, titles: ["正片"], status: 8)
        case 9100...9102:
            return playerSeasonFixture(id: 9100, title: "长夜行舟", type: 1, poster: 2, cover: 2, titles: (1...26).map { "航段 \($0)" })
        default:
            return playerSeasonFixture(id: seasonID, title: "示例剧集", type: 1, poster: 4, cover: 7, titles: ["第一集"], firstEpisode: episodeID)
        }
    }

    private static func playerSeasonFixture(id: Int, title: String, type: Int, poster: Int, cover: Int, titles: [String],
                               opening: ClosedRange<TimeInterval>? = nil, ending: ClosedRange<TimeInterval>? = nil,
                               regionLimited: Bool = false, status: Int = 2, firstEpisode: Int? = nil) -> PGCSeason {
        let isFilm = type == 2
        let episodes = titles.enumerated().map { i, name in
            let number = i + 1
            return PGCEpisode(id: firstEpisode ?? id * 10 + number, aid: 910_000 + id * 10 + number, bvid: "BV1mockEp\(id)\(number)",
                              cid: 810_000 + id * 10 + number, title: "\(number)", longTitle: name,
                              displayTitle: isFilm ? name : "第\(number)话 \(name)", cover: URL(string: "mock://cover/\((cover + i) % 12)"),
                              duration: 98, badge: regionLimited ? PGCBadge(text: "受限") : (status == 8 ? PGCBadge(text: "付费") : nil),
                              status: status, isRegionLimited: regionLimited, published: nil, opening: opening, ending: ending)
        }
        return PGCSeason(
            seasonID: id, mediaID: id + 100_000, seasonType: type, title: title, originalTitle: nil,
            cover: URL(string: "mock://poster/\(poster)"), horizontalCover: URL(string: "mock://cover/\(cover)"),
            synopsis: "一艘老旧的星际货船和它的四名船员，在银河边缘寻找一座只存在于传说中的港口。",
            rating: 9.6, ratingCount: 18_000,
            stats: PGCSeasonStats(views: 82_000_000, danmakus: 1_200_000, followers: 3_400_000, coins: 210_000, likes: 960_000,
                                  replies: 54_000, shares: 12_000, followText: "340万追番"),
            publishText: "2026年10月4日", updateText: isFilm ? nil : "每周六 22:00 更新", isFinished: false, isStarted: true,
            areas: ["中国大陆"], styles: ["科幻", "冒险"], staff: "导演：示例导演", cast: "船长：示例声优",
            episodes: episodes, sections: [], siblings: [],
            user: PGCUserStatus(isLoggedIn: true, isFollowing: false, followStatus: nil, hasPaid: false, lastEpisodeID: nil, lastPosition: nil),
            rights: PGCRights(regionLimited: regionLimited, allowsPreview: false, requiresMembership: false, isPaid: status == 8,
                              price: status == 8 ? "6.0" : nil, paymentTip: nil))
    }
}

private extension VideoCard {
    /// The same video without history progress, as a related list shows it.
    var playerWithoutProgress: VideoCard {
        VideoCard(bvid: bvid, title: title, cover: cover, ownerName: ownerName, ownerMID: ownerMID, ownerFace: ownerFace,
                  durationText: durationText, durationSeconds: durationSeconds, viewsText: viewsText, published: published)
    }
}
