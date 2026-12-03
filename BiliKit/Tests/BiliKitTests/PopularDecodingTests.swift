import Foundation
import Testing
@testable import BiliKit

/// `Fixtures/popular-*.json` are scrubbed captures (2026-12-02) of the endpoints
/// https://www.bilibili.com/v/popular/ calls.
@Suite struct PopularDecodingTests {
    private func load<T: Decodable>(_ name: String, as type: T.Type) throws -> T {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Envelope<T>.self, from: Data(contentsOf: url)).unwrap()
    }

    @Test func popularWithReasons() throws {
        let page = try load("popular-list", as: PopularArchiveList.self).popularPage(requested: 1)
        #expect(page.nextPage == 2)
        #expect(page.videos.map(\.id) == ["BV1FAKE00003X", "BV1FAKE00006X", "BV1FAKE00009X"])
        #expect(page.videos.map(\.reason) == [nil, "12万点赞", nil])
        let c = page.videos[0].card
        #expect(c.title == "示例标题1" && c.ownerName == "UP主1" && c.ownerMID == 10001)
        #expect(c.ownerFace?.absoluteString == "https://i0.hdslb.com/bfs/face/fake-face-1.jpg")
        #expect(c.cover?.absoluteString == "https://i0.hdslb.com/bfs/archive/fake-cover-1.jpg")
        #expect(c.durationText == "9:09" && c.durationSeconds == 549)
        #expect(c.viewsText == "64.1万")
        #expect(c.published == Date(timeIntervalSince1970: 1_796_205_600))
    }

    @Test func popularEnds() throws {
        let r = try JSONDecoder().decode(Envelope<PopularArchiveList>.self,
                                         from: Data(#"{"code":0,"data":{"list":[],"no_more":true}}"#.utf8)).unwrap()
        #expect(r.popularPage(requested: 9).nextPage == nil)
    }

    @Test func weeklyIssues() throws {
        let issues = try load("popular-weekly-list", as: WeeklySeriesList.self).issues
        #expect(issues.map(\.number) == [401, 400, 399])
        #expect(issues[0].title == "花瓣飘来的方向")
        #expect(issues[0].period == "2026第401期 11.20 - 11.26")
    }

    @Test func weeklyVideosCarryTheEditorsNote() throws {
        let videos = try load("popular-weekly-one", as: PopularArchiveList.self).videos
        #expect(videos.map(\.reason) == ["拒绝意难平，CP通通HE", "守得云开见明月"])
        #expect(videos[0].card.durationText == "21:06")
        #expect(videos[0].card.viewsText == "1437.1万")
    }

    @Test func mustWatchUsesTheAchievement() throws {
        let r = try load("popular-precious", as: PopularArchiveList.self)
        #expect(r.explain == "我不允许还有人没看过这98个宝藏视频！")
        #expect(r.videos.map(\.reason) == ["示例文本1", "示例文本2"])
    }

    @Test func videoRanking() throws {
        let cards = try load("popular-ranking-video", as: PopularArchiveList.self).cards
        #expect(cards.map(\.bvid) == ["BV1FAKE00003X", "BV1FAKE00006X"])
        #expect(cards[0].durationText == "10:55" && cards[0].viewsText == "377.7万")
        #expect(cards[1].ownerName == "UP主2" && cards[1].ownerMID == 10002)
    }

    @Test func animeRankingComesInResult() throws {
        let seasons = try load("popular-ranking-anime", as: SeasonRankList.self).seasons
        #expect(seasons.map(\.rank) == [1, 2])
        #expect(seasons.map(\.seasonID) == [33378, 6262])
        let s = seasons[0]
        #expect(s.title == "示例标题1")
        #expect(s.cover?.absoluteString == "https://i0.hdslb.com/bfs/archive/fake-cover-1.jpg")
        #expect(s.episodesText == "更新至第1281话" && s.rating == "9.4分" && s.badge == "大会员")
        #expect(s.viewsText == "15.3亿" && s.followersText == "526万")
        #expect(seasons[1].episodesText == "全873话")
    }

    @Test func seasonRankingComesInData() throws {
        let seasons = try load("popular-ranking-season", as: SeasonRankList.self).seasons
        #expect(seasons.map(\.seasonID) == [28747, 45969])
        #expect(seasons[0].badge == "出品" && seasons[0].rating == "9.7分")
        #expect(seasons[1].episodesText == "更新至第111话")
        #expect(seasons[1].viewsText == "23亿" && seasons[1].followersText == "734.8万")
    }

    @Test func rankingTabsAreThe21OnThePage() {
        #expect(RankingTab.all.map(\.name) == ["全部", "番剧", "国创", "纪录片", "电影", "电视剧", "综艺", "动画", "游戏", "鬼畜",
                                               "音乐", "舞蹈", "影视", "娱乐", "知识", "科技数码", "美食", "汽车", "时尚美妆",
                                               "体育运动", "动物"])
        #expect(Set(RankingTab.all.map(\.id)).count == 21)
        for tab in RankingTab.all {
            if case let .videos(tid) = tab.kind, tid != 0 {
                #expect(Zone.all.contains { $0.tid == tid && $0.route == tab.route && $0.name == tab.name })
            }
        }
    }

    @Test func musicIssuesNewestFirst() throws {
        let issues = try load("popular-music-issues", as: MusicChartPeriods.self).issues
        #expect(issues.map(\.id) == [453, 451, 356, 354, 247, 245, 143, 141, 38, 36])
        #expect(issues[0].number == 233)
        #expect(issues[0].published == Date(timeIntervalSince1970: 1_795_773_601))
    }

    @Test func musicChart() throws {
        let entries = try load("popular-music-chart", as: MusicChartList.self).entries
        #expect(entries.map(\.rank) == [1, 2])
        #expect(entries.map(\.id) == ["MA409257943654000990", "MA645083801923369123"])
        let e = entries[0]
        #expect(e.title == "示例歌曲1" && e.singer == "UP主1" && e.album == "示例专辑1")
        let v = try #require(e.video)
        #expect(v.bvid == "BV1FAKE00003X" && v.title == "示例投稿1")
        #expect(v.ownerName == "UP主2" && v.ownerMID == 10001)
        #expect(v.cover?.absoluteString == "https://i0.hdslb.com/bfs/archive/fake-cover-2.jpg")
        #expect(v.durationText == "4:01" && v.viewsText == "531.2万")
    }
}
