import Foundation
import Testing
@testable import BiliKit

/// Scrubbed anonymous answers: `space-card.json` (`x/web-interface/card?photo=true`),
/// `space-live-room.json` (`getRoomInfoOld`), `space-medialist.json` (`x/v2/medialist/resource/list`),
/// `space-seasons-series.json`, `space-season-archives.json`, `space-series-archives.json`.
@Suite struct SpaceTests {
    @Test func profile() throws {
        let room = LiveRoom(roomID: 1, isLive: true, title: "t", cover: nil)
        let p = try fixture("space-card", as: SpaceCardDTO.self).profile(mid: 10001, liveRoom: room)
        #expect(p.mid == 10001 && p.name == "示例用户1" && p.sign == "示例签名")
        #expect(p.face?.absoluteString == "https://i2.hdslb.com/bfs/fixture/face-2.jpg")
        #expect(p.banner?.absoluteString == "https://i0.hdslb.com/bfs/fixture/img-13.jpg")
        #expect(p.level == 6)
        #expect(p.verification == "示例认证" && p.vipLabel == "年度大会员")
        #expect(p.followers == 4_934_145 && p.following == 237)
        #expect(p.likes == 13_660_402 && p.videoCount == 358)
        #expect(!p.isFollowing)
        #expect(p.liveRoom == room)
    }

    @Test func liveRoom() throws {
        let room = try #require(try fixture("space-live-room", as: LiveRoomDTO.self).room)
        #expect(room == LiveRoom(roomID: 900_001, isLive: false, title: "示例直播间",
                                 cover: URL(string: "https://i0.hdslb.com/bfs/fixture/img-60.jpg")))
        #expect(try envelope(#"{"code":0,"data":{"roomStatus":0,"roomid":0}}"#, as: LiveRoomDTO.self).room == nil)
    }

    @Test func videosByOrder() throws {
        let page = try fixture("space-medialist", as: MediaListDTO.self).page
        #expect(page.cards.map(\.bvid) == ["BV1GL466zErB", "BV19naF66Ezb", "BV1Na4Q64Eos"])
        #expect(page.total == 358)
        #expect(page.next == SpaceVideoCursor(lastAID: 117_181_958_331_993))
        let c = page.cards[0]
        #expect(c.title == "空间视频8" && c.ownerName == "示例用户1" && c.ownerMID == 10001)
        #expect(c.durationText == "46:05" && c.viewsText == "139.8万")
        #expect(c.published == Date(timeIntervalSince1970: 1_794_024_000))
        let end = try envelope(#"{"code":0,"data":{"media_list":[{"id":1,"bv_id":"BV1","title":"t","type":2},{"id":2,"bv_id":"","title":"x"}],"has_more":false,"total_count":1}}"#,
                               as: MediaListDTO.self).page
        #expect(end.cards.map(\.bvid) == ["BV1"] && end.next == nil)
        #expect(SpaceVideoOrder.allCases.map(\.title) == ["最新发布", "最多播放", "最多收藏"])
    }

    @Test func collections() throws {
        let page = try fixture("space-seasons-series", as: SeasonsSeriesDTO.self).page(requested: 1, mid: 10001)
        #expect(page.total == 3 && page.nextPage == nil)
        #expect(page.collections.map(\.kind) == [.season, .series, .series])
        let season = page.collections[0]
        #expect(season.collectionID == 897_604 && season.ownerMID == 10001 && season.count == 31)
        #expect(season.title == "示例合集 4K HDR", "the plain title wins over the 合集· name")
        #expect(season.cover?.absoluteString == "https://archive.biliimg.com/bfs/fixture/img-4.jpg")
        #expect(season.id == "season-897604")
        let series = page.collections[1]
        #expect(series.collectionID == 484_071 && series.title == "示例系列13" && series.count == 41 && series.id == "series-484071")
    }

    @Test func collectionVideoPages() throws {
        let season = try fixture("space-season-archives", as: CollectionArchivesDTO.self).spacePage(requested: 1)
        #expect(season.cards.map(\.bvid) == ["BV1NY411f7rf", "BV1qP4y1R7Gs", "BV1KN411C7Kj"])
        #expect(season.cards[0].durationText == "23:38" && season.cards[0].viewsText == "321.7万")
        #expect(season.nextPage == 2)
        let series = try fixture("space-series-archives", as: CollectionArchivesDTO.self).spacePage(requested: 1)
        #expect(series.cards.map(\.bvid) == ["BV1XAew6mE6W", "BV1Lb411W7yc"])
        #expect(series.nextPage == 2)
        #expect(try fixture("space-series-archives", as: CollectionArchivesDTO.self).spacePage(requested: 21).nextPage == nil)
    }
}
