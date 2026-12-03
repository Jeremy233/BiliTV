import Foundation
import Testing
@testable import BiliKit

/// Loads `Fixtures/<name>.json` and unwraps the envelope.
func fixture<T: Decodable>(_ name: String, as type: T.Type = T.self) throws -> T {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try JSONDecoder().decode(Envelope<T>.self, from: Data(contentsOf: url)).unwrap()
}

/// Decodes an inline `{code, data}` envelope.
func envelope<T: Decodable>(_ json: String, as type: T.Type = T.self) throws -> T {
    try JSONDecoder().decode(Envelope<T>.self, from: Data(json.utf8)).unwrap()
}

/// `video-detail.json`: a scrubbed `x/web-interface/wbi/view/detail` answer for a 4K video in a 合集
/// (one Related entry hand-marked `is_ogv`). `video-detail-staff.json`: a 联合投稿 with two staff.
@Suite struct VideoDetailTests {
    func detail() throws -> VideoDetail {
        try #require(try fixture("video-detail", as: ViewDetailResponse.self).detail)
    }

    @Test func basics() throws {
        let d = try detail()
        #expect(d.bvid == "BV19u8BzREBk")
        #expect(d.aid == 114_942_367_762_120)
        #expect(d.cid == 31_381_131_141)
        #expect(d.title == "示例：大西洋孤岛上的火山")
        #expect(d.cover?.absoluteString == "https://i2.hdslb.com/bfs/fixture/img-1.jpg")
        #expect(d.published == Date(timeIntervalSince1970: 1_753_934_400))
        #expect(d.durationSeconds == 1375 && d.durationText == "22:55")
        #expect(d.stats == VideoStats(views: 4_356_907, danmaku: 8561, replies: 3614, favourites: 93670, coins: 101_932,
                                      shares: 30490, likes: 219_487))
        #expect(d.owner == VideoOwner(mid: 10001, name: "示例用户1", face: URL(string: "https://i2.hdslb.com/bfs/fixture/face-2.jpg"),
                                      followers: 4_934_135, isFollowing: false))
        #expect(d.staff.isEmpty)
        #expect(d.parts == [VideoPart(cid: 31_381_131_141, page: 1, title: "示例：大西洋孤岛上的火山", durationSeconds: 1375,
                                      width: 3840, height: 2160)])
    }

    @Test func copyrightHonoursAndFlags() throws {
        let d = try detail()
        #expect(d.honours == [VideoHonour(kind: .ranking, text: "全站排行榜最高第31名"), VideoHonour(kind: .other, text: "热门收录")])
        #expect(!d.isRepost)
        #expect(d.copyrightNote == "未经作者授权，禁止转载")
        #expect(!d.isInteractive)
        #expect(d.notice == nil)
    }

    @Test func tags() throws {
        let tags = try detail().tags
        #expect(tags.count == 8)
        #expect(tags[0].kind == .music && tags[0].name == "发现《示例曲目》")
        #expect(tags[1].kind == .topic && tags[1].id == 1_279_324 && tags[1].jumpURL != nil)
        #expect(tags[2] == VideoTag(id: 6776, name: "旅行", kind: .tag, jumpURL: nil))
    }

    @Test func collection() throws {
        let c = try #require(try detail().collection)
        #expect(c.id == 897_604 && c.ownerMID == 10001)
        #expect(c.title == "示例合集 4K HDR" && c.intro == "示例合集简介")
        #expect(c.cover?.absoluteString == "https://archive.biliimg.com/bfs/fixture/img-4.jpg")
        #expect(c.episodeCount == 31)
        #expect(c.sections.map(\.title) == ["正片"])
        #expect(c.episodes.map(\.bvid) == ["BV1NY411f7rf", "BV1qP4y1R7Gs", "BV1KN411C7Kj"])
        let first = c.episodes[0]
        #expect(first.id == 16_548_455 && first.aid == 262_599_742 && first.cid == 888_260_879)
        #expect(first.title == "合集第1")
        #expect(first.durationSeconds == 1418 && first.durationText == "23:38")
        #expect(first.views == 3_216_605)
        #expect(first.cover?.absoluteString == "https://i1.hdslb.com/bfs/fixture/img-5.jpg")
        #expect(first.published == Date(timeIntervalSince1970: 1_668_177_832))
        let space = c.spaceCollection
        #expect(space.kind == .season && space.collectionID == 897_604 && space.ownerMID == 10001 && space.count == 31)
    }

    @Test func relatedSkipsOGV() throws {
        let related = try detail().related
        #expect(related.map(\.bvid) == ["BV1bFHhzgEbC", "BV1uparzhEjs", "BV1Lt9yBnEbu"])
        let r = related[0]
        #expect(r.title == "相关视频4")
        #expect(r.ownerName == "示例用户2" && r.ownerMID == 10002)
        #expect(r.ownerFace?.absoluteString == "https://i1.hdslb.com/bfs/fixture/face-17.jpg")
        #expect(r.durationText == "1:07" && r.durationSeconds == 67)
        #expect(r.viewsText == "45万")
        #expect(r.published == Date(timeIntervalSince1970: 1_757_550_841))
    }

    @Test func staff() throws {
        let d = try #require(try fixture("video-detail-staff", as: ViewDetailResponse.self).detail)
        #expect(d.staff.map(\.role) == ["UP主", "赞助商"])
        #expect(d.staff[0] == VideoStaffMember(mid: 10005, name: "示例用户5", face: URL(string: "https://i0.hdslb.com/bfs/fixture/face-35.jpg"),
                                               role: "UP主", followers: 19_231_360))
        #expect(d.owner.mid == 10005 && d.owner.followers == 19_231_360)
        // copyright 3 is neither 自制 (1) nor 转载 (2); the video allows reposting.
        #expect(!d.isRepost && d.copyrightNote == nil)
        #expect(d.honours.first == VideoHonour(kind: .ranking, text: "全站排行榜最高第3名"))
        #expect(d.tags.isEmpty && d.related.isEmpty && d.collection == nil)
    }

    @Test func interactiveRepostWithNoticeAndRotatedPart() throws {
        let r = try envelope(#"""
        {"code":0,"data":{"View":{"bvid":"BV1xx411c7mD","aid":"7","title":"t","copyright":2,
          "rights":{"no_reprint":0,"is_stein_gate":1},"argue_info":{"argue_msg":"该视频含有危险行为，请勿模仿"},
          "pages":[{"cid":9,"page":1,"part":"p","duration":5,"dimension":{"width":1920,"height":1080,"rotate":1}}]},
          "Card":null,"Tags":null,"Related":null}}
        """#, as: ViewDetailResponse.self)
        let d = try #require(r.detail)
        #expect(d.aid == 7 && d.cid == 9, "string aid accepted, cid falls back to the first part")
        #expect(d.isInteractive && d.isRepost && d.copyrightNote == nil)
        #expect(d.notice == "该视频含有危险行为，请勿模仿")
        #expect(d.parts.first?.width == 1080 && d.parts.first?.height == 1920)
        #expect(d.durationSeconds == 5)
    }

    @Test func missingEssentialsYieldsNil() throws {
        let r = try envelope(#"{"code":0,"data":{"View":{"title":"no ids"}}}"#, as: ViewDetailResponse.self)
        #expect(r.detail == nil)
    }

    @Test func lenientHelpers() throws {
        struct B: Decodable { let a: FlexBool; let b: FlexBool; let c: FlexBool; let d: FlexBool }
        let b = try JSONDecoder().decode(B.self, from: Data(#"{"a":true,"b":1,"c":"1","d":"false"}"#.utf8))
        #expect(b.a.value && b.b.value && b.c.value && !b.d.value)

        struct Item: Decodable { let bvid: String }
        let lossy = try JSONDecoder().decode(LossyArray<Item>.self, from: Data(#"[{"bvid":1},null,{"bvid":"BV1"},{},{"bvid":"BV2"}]"#.utf8))
        #expect(lossy.elements.map(\.bvid) == ["BV1", "BV2"])
    }
}
