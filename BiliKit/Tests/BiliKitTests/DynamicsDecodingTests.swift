import Foundation
import Testing
@testable import BiliKit

/// The dynamics endpoints need login, so their fixtures are hand-built (2026-12-02): the feed uses
/// the real envelope and one real, scrubbed image post from the anonymous `feed/hot` list; the video,
/// episode and live items follow the module layout of that post and of the t.bilibili.com scripts.
/// `dynamics-not-logged-in.json` is a real capture. See docs/api/discovery.md for what is unverified.
@Suite struct DynamicsDecodingTests {
    private func load<T: Decodable>(_ name: String, as type: T.Type) throws -> T {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Envelope<T>.self, from: Data(contentsOf: url)).unwrap()
    }

    private func decode<T: Decodable>(_ json: String, as type: T.Type) throws -> T {
        try JSONDecoder().decode(Envelope<T>.self, from: Data(json.utf8)).unwrap()
    }

    @Test func feedKeepsVideosEpisodesAndLiveOnly() throws {
        let page = try load("dynamics-feed", as: DynamicFeedResult.self).page
        // Skipped: the image post, the forward, the hidden item and the malformed one.
        #expect(page.items.map(\.id) == ["1010000000000000001", "1010000000000000002", "1010000000000000003",
                                         "1010000000000000004"])
        #expect(page.nextOffset == "1010000000000000008")
        #expect(page.updateBaseline == "1010000000000000001")
    }

    @Test func videoItem() throws {
        let item = try load("dynamics-feed", as: DynamicFeedResult.self).page.items[0]
        #expect(item.publishedText == "1小时前")
        #expect(item.published == Date(timeIntervalSince1970: 1_796_200_000))
        guard case let .video(card) = item.content else { Issue.record("not a video: \(item.content)"); return }
        #expect(card.bvid == "BV1FAKE00101X" && card.title == "示例视频动态")
        #expect(card.cover?.absoluteString == "https://i0.hdslb.com/bfs/archive/fake-cover-101.jpg")
        #expect(card.ownerName == "UP主2" && card.ownerMID == 10002)
        #expect(card.ownerFace?.absoluteString == "https://i0.hdslb.com/bfs/face/fake-face-10002.jpg")
        #expect(card.durationText == "7:05" && card.viewsText == "1.2万")
        #expect(card.published == item.published)
    }

    @Test func episodeItem() throws {
        let item = try load("dynamics-feed", as: DynamicFeedResult.self).page.items[1]
        #expect(item.authorName == "示例番剧" && item.authorMID == 0)
        guard case let .episode(ep) = item.content else { Issue.record("not an episode: \(item.content)"); return }
        #expect(ep.seasonID == 700_001 && ep.episodeID == 800_001)
        #expect(ep.title == "第5话 示例剧集" && ep.badge == "番剧")
        #expect(ep.cover?.absoluteString == "https://i0.hdslb.com/bfs/archive/fake-cover-102.jpg")
    }

    @Test func liveRecommendationParsesTheEmbeddedJSON() throws {
        let item = try load("dynamics-feed", as: DynamicFeedResult.self).page.items[2]
        #expect(item.publishedText == "刚刚" && item.published == Date(timeIntervalSince1970: 1_796_210_000))
        guard case let .live(room) = item.content else { Issue.record("not live: \(item.content)"); return }
        #expect(room.roomID == 600_001 && room.title == "示例直播间")
        #expect(room.cover?.absoluteString == "https://i0.hdslb.com/bfs/live/new_room_cover/fake-live-1.jpg")
        #expect(room.streamerName == "UP主3" && room.streamerMID == 10003)
        #expect(room.viewersText == "1.2万人看过" && room.area == "单机游戏" && room.isLive)
    }

    @Test func liveCard() throws {
        let item = try load("dynamics-feed", as: DynamicFeedResult.self).page.items[3]
        guard case let .live(room) = item.content else { Issue.record("not live: \(item.content)"); return }
        #expect(room.roomID == 600_002 && room.title == "示例回放")
        #expect(room.viewersText == "3456人看过" && room.area == "虚拟主播")
        #expect(!room.isLive)
    }

    @Test func liveRecommendationAlsoAcceptsAnObject() throws {
        let page = try decode("""
        {"code":0,"data":{"has_more":false,"offset":"9","items":[{"id_str":"1","visible":true,"modules":{
          "module_author":{"mid":5,"name":"主播","pub_ts":1700000000,"pub_time":"刚刚"},
          "module_dynamic":{"major":{"type":"MAJOR_TYPE_LIVE_RCMD","live_rcmd":{"content":{"live_play_info":
            {"room_id":"77","title":"t","online":12345,"live_status":1}}}}}}}]}}
        """, as: DynamicFeedResult.self).page
        #expect(page.nextOffset == nil)
        guard case let .live(room) = page.items.first?.content else { Issue.record("not live"); return }
        #expect(room.roomID == 77 && room.viewersText == "1.2万" && room.isLive)
    }

    @Test func portal() throws {
        let portal = try load("dynamics-portal", as: DynamicPortalResult.self).portal
        #expect(portal.uploaders.map(\.mid) == [10002, 10004, 10007])
        #expect(portal.uploaders.map(\.hasUpdate) == [true, false, true])
        #expect(portal.uploaders[0].name == "UP主2")
        #expect(portal.uploaders[0].face?.absoluteString == "https://i0.hdslb.com/bfs/face/fake-face-10002.jpg")
        #expect(portal.moreUploaders == "3")
        #expect(portal.liveNow.map(\.roomID) == [600_001, 600_003])
        #expect(portal.liveNow.map(\.streamerMID) == [10003, 10006])
        #expect(portal.liveNow[0].title == "示例直播间" && portal.liveNow[0].streamerName == "UP主3")
        #expect(portal.liveNow.allSatisfy { $0.isLive && $0.cover == nil })
    }

    @Test func portalWithoutUpListMoreSendsAPlainArray() throws {
        let portal = try decode(#"{"code":0,"data":{"up_list":[{"mid":1,"uname":"a","has_update":true}],"live_users":null}}"#,
                                as: DynamicPortalResult.self).portal
        #expect(portal.uploaders.map(\.mid) == [1] && portal.moreUploaders == nil && portal.liveNow.isEmpty)
    }

    @Test func moreUploaders() throws {
        let r = try load("dynamics-uplist", as: DynamicPortalResult.UpList.self)
        #expect(r.uploaders.map(\.mid) == [10008] && r.nextOffset == nil)
    }

    @Test func updateCount() throws {
        #expect(try load("dynamics-update", as: DynamicUpdateResult.self).update_num?.value == 3)
    }

    @Test func loggedOutIsReportedAsNotLoggedIn() throws {
        let url = try #require(Bundle.module.url(forResource: "dynamics-not-logged-in", withExtension: "json",
                                                 subdirectory: "Fixtures"))
        let env = try JSONDecoder().decode(Envelope<DynamicFeedResult>.self, from: Data(contentsOf: url))
        #expect { try env.unwrap() } throws: { ($0 as? BiliError)?.isNotLoggedIn == true }
    }

    @Test func feedTypes() {
        #expect(DynamicFeedType.allCases.map(\.rawValue) == ["all", "video", "pgc"])
        #expect(DynamicFeedType.allCases.map(\.title) == ["全部", "视频投稿", "追番追剧"])
    }
}
