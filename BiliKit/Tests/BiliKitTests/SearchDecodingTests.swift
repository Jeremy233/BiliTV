import Foundation
import Testing
@testable import BiliKit

/// `Fixtures/search-*.json` are scrubbed captures (2026-12-02) of the endpoints search.bilibili.com
/// calls: people, ids, titles and images replaced with fakes, lists shortened.
@Suite struct SearchDecodingTests {
    private func load<T: Decodable>(_ name: String, as type: T.Type) throws -> T {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Envelope<T>.self, from: Data(contentsOf: url)).unwrap()
    }

    private func decode<T: Decodable>(_ json: String, as type: T.Type) throws -> T {
        try JSONDecoder().decode(Envelope<T>.self, from: Data(json.utf8)).unwrap()
    }

    /// A refusal, `code:0, data:{v_voucher}`, decodes as an empty 综合 result, which read as 没有找到:
    /// the client looks for the voucher before it decodes.
    @Test func riskControlAnswerIsNotAnEmptyResult() throws {
        let refusal = Data(#"{"code":0,"message":"0","ttl":1,"data":{"v_voucher":"voucher_00000000-0000"}}"#.utf8)
        let overview = try JSONDecoder().decode(Envelope<SearchAllResult>.self, from: refusal).unwrap().overview
        #expect(overview.videos.cards.isEmpty && overview.users.isEmpty)
        #expect(BiliClient.voucher(in: refusal) == "voucher_00000000-0000")
        let url = try #require(Bundle.module.url(forResource: "search-all-season", withExtension: "json", subdirectory: "Fixtures"))
        #expect(BiliClient.voucher(in: try Data(contentsOf: url)) == nil)
    }

    @Test func videos() throws {
        let r = try load("search-video", as: SearchTypeResult<SearchVideoItem>.self)
        #expect(r.page?.value == 1 && r.numPages?.value == 50)
        let cards = r.items.compactMap(\.card)
        #expect(cards.map(\.bvid) == ["BV1FAKE00002X", "BV1FAKE00004X", "BV1FAKE00006X"])
        let c = cards[0]
        #expect(c.title == "示例标题关键词1")
        #expect(c.ownerName == "UP主1" && c.ownerMID == 10001)
        #expect(c.ownerFace?.absoluteString == "https://i0.hdslb.com/bfs/face/fake-face-1.jpg")
        #expect(c.cover?.absoluteString == "https://i0.hdslb.com/bfs/archive/fake-cover-1.jpg")
        #expect(c.durationSeconds == 679 && c.durationText == "11:19")
        #expect(c.viewsText == "3821.6万")
        #expect(c.published == Date(timeIntervalSince1970: 1_641_463_217))
    }

    @Test func noResultsHasNoResultKey() throws {
        let r = try load("search-empty", as: SearchTypeResult<SearchSeasonItem>.self)
        #expect(r.items.isEmpty)
        #expect(r.numPages?.value == 0)
    }

    @Test func bangumi() throws {
        let r = try load("search-bangumi", as: SearchTypeResult<SearchSeasonItem>.self)
        let s = try #require(r.items.first?.result)
        #expect(s.seasonID == 28747 && s.mediaID == 28_223_043)
        #expect(s.title == "示例标题关键词1")
        #expect(s.cover?.absoluteString == "https://i0.hdslb.com/bfs/archive/fake-cover-3.jpg")
        #expect(s.areas == "中国大陆" && s.styles == "小说改/玄幻/热血/励志")
        #expect(s.score == 9.7)
        #expect(s.episodesText == "更新至第202话")
        #expect(s.typeName == "国创" && s.badge == "出品")
    }

    @Test func filmsWithAndWithoutScore() throws {
        let seasons = try load("search-film", as: SearchTypeResult<SearchSeasonItem>.self).items.compactMap(\.result)
        #expect(seasons.map(\.seasonID) == [45189, 39188])
        // A new season nobody has rated yet sends score 0 with user_count 0.
        #expect(seasons[0].score == nil)
        #expect(seasons[1].score == 9.6)
        #expect(seasons[1].episodesText == "全6集")
        #expect(seasons[1].cover?.absoluteString == "https://i0.hdslb.com/bfs/archive/fake-cover-6.jpg")
        #expect(seasons.map(\.typeName) == ["纪录片", "纪录片"])
    }

    @Test func liveRooms() throws {
        let r = try load("search-live-room", as: SearchTypeResult<SearchLiveRoomItem>.self)
        #expect(r.numPages?.value == 25)
        let rooms = r.items.compactMap(\.card)
        #expect(rooms.map(\.roomID) == [900_001, 900_002])
        let room = rooms[0]
        #expect(room.title == "示例标题1" && rooms[1].title == "示例标题关键词2")
        #expect(room.streamerName == "UP主1" && room.streamerMID == 10001)
        #expect(room.streamerFace?.absoluteString == "https://i0.hdslb.com/bfs/face/fake-face-1.jpg")
        // The streamer's own cover, not the key frame in `cover`.
        #expect(room.cover?.absoluteString == "https://i0.hdslb.com/bfs/archive/fake-cover-2.jpg")
        #expect(room.viewersText == "1.4万人在看" && rooms[1].viewersText == "17人在看")
        #expect(room.area == "原神" && room.isLive)
    }

    @Test func overviewWithSeasonAndInlineLiveRoom() throws {
        let o = try load("search-all-season", as: SearchAllResult.self).overview
        // The video group mixes in a live room: it must not become a video.
        #expect(o.videos.cards.map(\.bvid) == ["BV1FAKE00004X"])
        #expect(o.videos.page == 1 && o.videos.numPages == 50)
        #expect(o.liveRooms.map(\.roomID) == [900_005])
        #expect(o.liveRooms.first?.viewersText == "1029人看过")
        #expect(o.bangumi.map(\.seasonID) == [28747])
        #expect(o.films.isEmpty && o.users.isEmpty)
        #expect(o.counts == [.video: 1000, .bangumi: 1, .film: 0, .liveRoom: 13, .user: 1000])
    }

    @Test func overviewWithUploaderAndUnknownGroups() throws {
        // Also carries `activity` and `web_game` groups, which are ignored.
        let o = try load("search-all-user", as: SearchAllResult.self).overview
        let u = try #require(o.users.first)
        #expect(o.users.count == 1)
        #expect(u.mid == 10001 && u.name == "UP主1" && u.sign == "示例文本1")
        #expect(u.fans == 20_978_889 && u.videos == 760)
        #expect(u.face?.absoluteString == "https://i0.hdslb.com/bfs/face/fake-face-1.jpg")
        #expect(o.videos.cards.count == 2)
        #expect(o.bangumi.isEmpty && o.liveRooms.isEmpty)
    }

    @Test func suggestions() throws {
        let r = try load("search-suggest", as: SuggestResult.self)
        #expect(r.terms == ["原神", "原神73前瞻时间", "原神代肝", "原神剧情"])
    }

    @Test func suggestionsTolerateAnUnexpectedResultShape() throws {
        let r = try decode(#"{"code":0,"data":{"code":0,"result":[],"stoken":"1"}}"#, as: SuggestResult.self)
        #expect(r.terms.isEmpty)
    }

    @Test func trending() throws {
        let words = try load("search-square", as: TrendingResult.self).words
        #expect(words.count == 10)
        #expect(words.compactMap(\.rank) == Array(1...10))
        #expect(words[0].keyword == "热搜词1" && words[0].title == "热搜词1")
        #expect(words[4].keyword == "热搜词5" && words[4].title == "热搜词5 完整标题")
        // The 新 badge; http is upgraded to https.
        #expect(words[0].markIcon?.absoluteString
            == "https://i0.hdslb.com/bfs/activity-plat/static/20221118/eaf2dd702d7cc14d8d9511190245d057/UF7B1wVKT2.png")
        #expect(words[5].markIcon == nil)
    }

    /// Hand-written: the capture had no pinned entry.
    @Test func trendingPinnedEntriesComeFirstWithoutRank() throws {
        let words = try decode("""
        {"code":0,"data":{"trending":{"title":"bilibili热搜","top_list":[{"keyword":"置顶","show_name":"置顶词","icon":""}],
          "list":[{"keyword":"甲","show_name":"甲","icon":null},{"keyword":"","show_name":"空"},{"keyword":"乙"}]}}}
        """, as: TrendingResult.self).words
        #expect(words.map(\.keyword) == ["置顶", "甲", "乙"])
        #expect(words.map(\.rank) == [nil, 1, 3])
        #expect(words[0].title == "置顶词" && words[0].markIcon == nil)
        #expect(words[2].title == "乙")
    }

    @Test func oneMalformedItemDoesNotFailThePage() throws {
        let r = try decode("""
        {"code":0,"data":{"page":1,"numPages":1,"result":[
          {"type":"video","bvid":"BV1ok","title":"ok","mid":"42","play":"123","duration":"1:02:03"},
          {"type":"video","bvid":{"unexpected":true},"title":"broken"},
          {"type":"ketang","bvid":"","title":"course"}
        ]}}
        """, as: SearchTypeResult<SearchVideoItem>.self)
        let cards = r.items.compactMap(\.card)
        #expect(cards.map(\.bvid) == ["BV1ok"])
        #expect(cards[0].ownerMID == 42 && cards[0].viewsText == "123")
        #expect(cards[0].durationSeconds == 3723 && cards[0].durationText == "1:02:03")
    }

    @Test func optionsMatchTheSite() {
        #expect(VideoSearchOrder.allCases.map(\.rawValue) == ["totalrank", "click", "pubdate", "dm", "stow"])
        #expect(VideoSearchOrder.allCases.map(\.title) == ["综合排序", "最多播放", "最新发布", "最多弹幕", "最多收藏"])
        #expect(VideoSearchDuration.allCases.map(\.rawValue) == [0, 1, 2, 3, 4])
        #expect(SearchType.allCases.map(\.title) == ["视频", "番剧", "影视", "直播", "用户"])
    }
}
