import Foundation
import Testing
@testable import BiliKit

/// Raw bytes of `Fixtures/<name>.json`. The `pgc-*` fixtures are real answers captured 2026-12-02,
/// trimmed and scrubbed (placeholder media URLs, fake uploader block).
func pgcFixtureData(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

/// A fixture decoded through the client's envelope, as `BiliClient.get` does.
func pgcFixture<T: Decodable>(_ name: String, as type: T.Type) throws -> T {
    try JSONDecoder().decode(Envelope<T>.self, from: pgcFixtureData(name)).unwrap()
}

@Suite struct PGCBrowseTests {
    @Test func bannersV4KeepSeasonsAndSkipWebPages() throws {
        let banners = try pgcFixture("pgc-page-v3-anime", as: PGCChannelPage.self).banners
        #expect(banners.map(\.seasonID) == [28621, 113353])
        let b = banners[0]
        #expect(b.id == "ss28621")
        #expect(b.title == "美妙射击部")
        #expect(b.tagline == "美少女枪手们的日常")
        #expect(b.image?.absoluteString == "https://i0.hdslb.com/bfs/bangumi/image/81df95737dbdb6042e7bbfac76fee4b7983318c3.png")
        #expect(b.logo?.absoluteString == "https://i0.hdslb.com/bfs/bangumi/image/a5ffbf9ce455ad7009d080152da04267f05672ff.png")
        #expect(b.episodeID == nil)
    }

    @Test func bannersV2TakeTheSeasonFromTheLink() throws {
        let banners = try pgcFixture("pgc-page-v2-movie", as: PGCChannelPage.self).banners
        #expect(banners.map(\.seasonID) == [317366, 377288])
        #expect(banners[0].title == "《欢迎来龙餐馆》")
        #expect(banners[0].tagline == "添麻烦了，哥。")
        #expect(banners[0].image?.host == "i0.hdslb.com")
        #expect(banners[0].logo == nil)
    }

    @Test func playLinks() {
        let season = PGCDecode.playTarget("https://www.bilibili.com/bangumi/play/ss28621?from_spmid=666.4.0.1")
        #expect(season.seasonID == 28621 && season.episodeID == nil)
        let episode = PGCDecode.playTarget("//www.bilibili.com/bangumi/play/ep8012073?theme=movie")
        #expect(episode.seasonID == nil && episode.episodeID == 8012073)
        let web = PGCDecode.playTarget("https://www.bilibili.com/blackboard/era/1kO2OlzPApGa4hXG.html")
        #expect(web.seasonID == nil && web.episodeID == nil)
    }

    @Test func ranking() throws {
        let cards = try pgcFixture("pgc-rank-list", as: PGCRankList.self).cards(seasonType: 1)
        #expect(cards.map(\.seasonID) == [33378, 6262, 38157])
        #expect(cards.map(\.rank) == [1, 2, 3])
        let c = cards[0]
        #expect(c.title == "名侦探柯南")
        #expect(c.badge == PGCBadge(text: "大会员", color: "#FB7299"))
        #expect(c.progressText == "更新至第1281话")
        #expect(c.rating == 9.4)
        #expect(c.statText == "15.3亿")
        #expect(c.cover?.scheme == "https")
        #expect(c.horizontalCover?.absoluteString.hasPrefix("https://i0.hdslb.com/bfs/bangumi/image/6c108526") == true)
        #expect(c.seasonType == 1)
    }

    @Test func feedV3FlattensGroupsAndSkipsNestedRankings() throws {
        let page = try pgcFixture("pgc-feed-v3", as: PGCFeed.self).page
        #expect(page.cards.map(\.seasonID) == [38158, 6260, 45574])
        #expect(page.nextCursor == 58)
        let c = page.cards[0]
        #expect(c.title == "银魂 第二季")
        #expect(c.episodeID == 397306)
        #expect(c.subtitle == "最无厘头的热血动画")
        #expect(c.rating == 9.9)
        #expect(c.progressText == "全64话")
        #expect(c.statText == "2.5亿")
        #expect(c.horizontalCover != nil)
        #expect(c.seasonType == 1)
    }

    @Test func feedV2() throws {
        let page = try pgcFixture("pgc-feed-v2", as: PGCFeed.self).page
        #expect(page.cards.map(\.seasonID) == [317366, 218526, 253354])
        #expect(page.nextCursor == 14)
        #expect(page.cards[0].progressText == nil)  // film tags carry no episode state
        #expect(page.cards[0].rating == 9.8)
        #expect(page.cards[2].rating == nil)
    }

    @Test func feedEnd() throws {
        let json = #"{"code":0,"message":"success","data":{"coursor":20,"has_next":false,"items":[]}}"#
        let feed = try JSONDecoder().decode(Envelope<PGCFeed>.self, from: Data(json.utf8)).unwrap()
        #expect(feed.page.nextCursor == nil)
        #expect(feed.page.cards.isEmpty)
    }

    @Test func oneBadItemDoesNotFailThePage() throws {
        let json = #"{"code":0,"data":{"coursor":2,"has_next":true,"items":[{"season_id":{"bad":1},"title":7},{"season_id":"5","title":"ok"}]}}"#
        let page = try JSONDecoder().decode(Envelope<PGCFeed>.self, from: Data(json.utf8)).unwrap().page
        #expect(page.cards.map(\.seasonID) == [5])
    }

    @Test func timeline() throws {
        let days = try pgcFixture("pgc-timeline", as: LossyArray<PGCTimelineDTO>.self).elements.compactMap(\.day)
        #expect(days.map(\.dateText) == ["11-28", "12-3", "12-4"])
        #expect(days[0].date == Date(timeIntervalSince1970: 1_795_795_200))
        #expect(days[0].weekday == 6)
        #expect(days[0].weekdayText == "周六")
        #expect(days[1].isToday)
        #expect(days[1].episodes.isEmpty)

        let aired = days[0].episodes[0]
        #expect(aired.seasonID == 324706)
        #expect(aired.episodeID == 7332921)
        #expect(aired.title == "好奇心俱乐部（ Question Club）")
        #expect(aired.episodeTitle == "第23话")
        #expect(aired.time == "17:00")
        #expect(aired.publishDate == Date(timeIntervalSince1970: 1_795_856_400))
        #expect(aired.isPublished)
        #expect(aired.cover != nil && aired.episodeCover?.scheme == "https")
        #expect(!aired.isDelayed && aired.delayReason == nil)

        let delayed = days[0].episodes[1]
        #expect(delayed.isDelayed)
        #expect(delayed.episodeID == nil)
        #expect(delayed.episodeTitle == "第1282话")
        #expect(delayed.delayReason == "数码修复，本周停更")
        #expect(!delayed.isPublished)

        #expect(days[2].episodes.map(\.isPublished) == [false, false])
    }

    @Test func indexFilters() throws {
        let f = try pgcFixture("pgc-index-condition", as: PGCIndexConditionDTO.self).filters
        #expect(f.filters.map(\.field) == ["season_version", "spoken_language_type", "area", "is_finish", "copyright",
                                           "season_status", "season_month", "year", "style_id"])
        let year = try #require(f.filters.first { $0.field == "year" })
        #expect(year.name == "年份")
        #expect(year.options.first == PGCIndexOption(value: "-1", name: "全部"))
        #expect(year.options[1] == PGCIndexOption(value: "[2027,2028)", name: "2027"))
        #expect(f.orders.map(\.field) == ["3", "0", "4", "2", "5"])
        #expect(f.orders.map(\.name) == ["追番人数", "更新时间", "最高评分", "播放数量", "开播时间"])
        #expect(f.orders.map(\.allowsAscending) == [true, true, false, true, true])
    }

    @Test func indexResult() throws {
        let page = try pgcFixture("pgc-index-result", as: PGCIndexResultDTO.self).page(requested: 1)
        #expect(page.total == 930)
        #expect(page.nextPage == 2)
        #expect(page.cards.map(\.seasonID) == [835, 688, 877])
        let c = page.cards[0]
        #expect(c.title == "我们仍未知道那天所看见的花的名字。")
        #expect(c.badge?.text == "大会员")
        #expect(c.progressText == "全11话")
        #expect(c.rating == 9.6)
        #expect(c.statText == "553.9万追番")
        #expect(c.subtitle == "难忘的催泪夏天")
        #expect(c.episodeID == 15014)
        #expect(page.cards[1].badge == nil)  // badge_info with empty text
    }

    @Test func channels() {
        #expect(PGCChannel.allCases.map(\.title) == ["番剧", "国创", "电影", "电视剧", "纪录片", "综艺"])
        #expect(PGCChannel.allCases.filter(\.hasTimeline) == [.anime, .guochuang])
        #expect(PGCChannel.documentary.rawValue == 3)
    }
}
