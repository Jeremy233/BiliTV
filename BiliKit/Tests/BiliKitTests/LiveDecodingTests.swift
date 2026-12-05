import Foundation
import Testing
@testable import BiliKit

/// Decoding of the live endpoints. Fixtures are real responses with ids, names, avatars, covers,
/// titles and signed URLs replaced by fake values (see Fixtures/README.md).
@Suite struct LiveDecodingTests {
    private func load<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Envelope<T>.self, from: Data(contentsOf: url)).unwrap()
    }

    @Test func areas() throws {
        let areas = try load(LiveAreaListDTO.self, "live-area-list").areas
        // The malformed third parent is dropped, not fatal.
        #expect(areas.map(\.id) == [2, 3])
        #expect(areas[0].name == "网游")
        let lol = try #require(areas[0].subAreas.first)
        #expect(lol == LiveSubArea(id: 86, parentID: 2, name: "英雄联盟",
                                   icon: URL(string: "https://i0.hdslb.com/bfs/vc/fake-area-icon-86.png")))
        #expect(areas[1].subAreas.map(\.id) == [35, 1034])
    }

    @Test func homeLeadsWithFeaturedAndDropsAdsAndRepeats() throws {
        let page = try load(LiveHomeDTO.self, "live-home").page(requested: 1)
        #expect(page.rooms.map(\.roomID) == [1001, 1002, 1003])
        #expect(page.nextPage == 2)
        let r = page.rooms[2]
        #expect(r.title == "直播间3")
        #expect(r.streamerName == "主播3" && r.streamerUID == 9003)
        #expect(r.streamerFace?.absoluteString == "https://i0.hdslb.com/bfs/face/fake-face-3.jpg")
        #expect(r.keyframe?.absoluteString == "https://i0.hdslb.com/bfs/live-key-frame/fake-keyframe-3.jpg")
        #expect(r.areaID == 89 && r.areaName == "CS2" && r.parentAreaID == 2 && r.parentAreaName == "网游")
        #expect(r.viewersText == "1.4万人看过")
        #expect(r.coverURL(width: 480, height: 270)?.absoluteString
            == "https://i0.hdslb.com/bfs/live/new_room_cover/fake-cover-3.jpg@480w_270h_1c.webp")
    }

    @Test func roomCardFallbacks() throws {
        // second/getList spells keys differently; a missing watched_show falls back to `online`.
        let json = #"""
        {"roomid":"5","title":"t","user_cover":"//i0.hdslb.com/c.jpg","system_cover":"http://i0.hdslb.com/k.jpg",
         "uid":7,"uname":"u","area_id":86,"parent_id":2,"area_name":"英雄联盟","parent_name":"网游","online":23456}
        """#
        let card = try #require(try JSONDecoder().decode(LiveRoomItemDTO.self, from: Data(json.utf8)).card)
        #expect(card.roomID == 5)
        #expect(card.cover?.absoluteString == "https://i0.hdslb.com/c.jpg")
        #expect(card.keyframe?.absoluteString == "https://i0.hdslb.com/k.jpg")
        #expect(card.areaID == 86 && card.parentAreaID == 2 && card.areaName == "英雄联盟")
        #expect(card.viewersText == "2.3万人气")
    }

    @Test func roomDetail() throws {
        let room = try load(LiveRoomInfoDTO.self, "live-room-info")
        let info = try #require(room.info(master: try load(LiveMasterInfoDTO.self, "live-master-info")))
        #expect(info.roomID == 7000001 && info.shortID == 6)
        #expect(info.status == .live)
        #expect(info.title == "测试直播间标题")
        #expect(info.description == "简介 & 说明")
        #expect(info.tags == ["标签一", "标签二"])
        #expect(info.cover?.absoluteString == "https://i0.hdslb.com/bfs/live/fake-user-cover.jpg")
        #expect(info.keyframe?.absoluteString == "https://i0.hdslb.com/bfs/live-key-frame/fake-keyframe.jpg")
        // "2026-11-14 10:25:51" is Beijing time.
        #expect(info.liveSince == Date(timeIntervalSince1970: 1_794_623_151))
        #expect(info.areaID == 561 && info.areaName == "游戏赛事" && info.parentAreaID == 13 && info.parentAreaName == "赛事")
        #expect(info.streamer == LiveStreamer(uid: 9001, name: "主播甲",
                                              face: URL(string: "https://i0.hdslb.com/bfs/face/fake-face.jpg"), followers: 123456))
        #expect(info.viewersText == "6.2万人气")
        #expect(info.announcement == "每晚八点直播")
    }

    @Test func offlineRoomHasNoStartTime() throws {
        let room = try JSONDecoder().decode(LiveRoomInfoDTO.self, from: Data(#"""
        {"room_id":5,"uid":7,"live_status":0,"live_time":"0000-00-00 00:00:00","online":0,"title":"t"}
        """#.utf8))
        let info = try #require(room.info(master: try JSONDecoder().decode(LiveMasterInfoDTO.self, from: Data(#"{"info":null,"room_news":{"content":""}}"#.utf8))))
        #expect(info.status == .offline && info.liveSince == nil && info.viewersText == nil && info.announcement == nil)
    }

    @Test func playInfoPrefersFMP4HEVCAtTheSameQuality() throws {
        let info = try load(LivePlayInfoDTO.self, "live-play-info").playInfo(headers: BiliClient.liveMediaHeaders)
        #expect(info.roomID == 7000002 && info.status == .live)
        #expect(info.qualities == [LiveQuality(qn: 10000, label: "原画"), LiveQuality(qn: 250, label: "超清")])
        #expect(info.current == LiveQuality(qn: 250, label: "超清"))
        #expect(info.variants.map { "\($0.container.rawValue)-\($0.codec.rawValue)" } == ["fmp4-hevc", "fmp4-avc", "ts-avc"])
        #expect(info.variants[0].urls.map(\.absoluteString) == [1, 2].map {
            "https://cdn-line-\($0).example.bilivideo.com/live-bvc/000000/live_fake_fmp4-hevc/index.m3u8?expires=0&len=0&pt=web&qn=250&sign=REDACTED"
        })
        #expect(info.headers["Referer"] == "https://live.bilibili.com/")
    }

    private func playInfo(_ data: String) throws -> LivePlayInfo {
        try JSONDecoder().decode(LivePlayInfoDTO.self, from: Data(data.utf8)).playInfo(headers: [:])
    }

    private func stream(_ format: String, _ codec: String, qn: Int, accept: [Int]) -> String {
        #"{"format_name":"\#(format)","codec":[{"codec_name":"\#(codec)","current_qn":\#(qn),"accept_qn":\#(accept),"base_url":"/\#(codec).m3u8?","url_info":[{"host":"https://h","extra":"x=1"}]}]}"#
    }

    @Test func higherQualityWinsOverCodecPreference() throws {
        let info = try playInfo(#"""
        {"room_id":1,"live_status":1,"playurl_info":{"playurl":{"stream":[{"protocol_name":"http_hls","format":[
          \#(stream("fmp4", "hevc", qn: 250, accept: [250])), \#(stream("fmp4", "avc", qn: 10000, accept: [10000, 400]))]}]}}}
        """#)
        #expect(info.variants.map(\.codec) == [.avc, .hevc])
        #expect(info.current?.qn == 10000 && info.current?.label == "10000")
        #expect(info.qualities.map(\.qn) == [10000, 400, 250])
    }

    @Test func playInfoErrors() throws {
        #expect(throws: LiveError.offline) { try playInfo(#"{"live_status":0}"#) }
        #expect(throws: LiveError.locked) { try playInfo(#"{"live_status":1,"is_locked":true}"#) }
        #expect(throws: LiveError.encrypted) { try playInfo(#"{"live_status":1,"encrypted":true,"pwd_verified":false}"#) }
        // FLV only, and HEVC in TS: nothing AVPlayer plays.
        #expect(throws: LiveError.noPlayableStream) {
            try playInfo(#"""
            {"live_status":1,"playurl_info":{"playurl":{"stream":[
              {"protocol_name":"http_stream","format":[\#(stream("flv", "avc", qn: 250, accept: [250]))]},
              {"protocol_name":"http_hls","format":[\#(stream("ts", "hevc", qn: 250, accept: [250]))]}]}}}
            """#)
        }
    }

    /// Synthetic: anonymous requests are refused (-352), so no real response exists. Keys follow the
    /// site's own mapping code for this endpoint.
    @Test func areaRoomsSynthetic() throws {
        let page = try JSONDecoder().decode(Envelope<LiveAreaRoomsDTO>.self, from: Data(#"""
        {"code":0,"data":{"has_more":1,"new_tags":[{"id":0,"name":"推荐","sort_type":""}],"list":[
          {"roomid":11,"uid":21,"title":"a","uname":"甲","face":"https://i0.hdslb.com/f.jpg","cover":"https://i0.hdslb.com/c.jpg",
           "system_cover":"https://i0.hdslb.com/k.jpg","online":1234,"area_id":86,"parent_id":2,
           "area_v2_name":"英雄联盟","area_v2_parent_name":"网游","watched_show":{"switch":true,"text_large":"100人看过"}},
          {"roomid":"bad","title":7}]}}
        """#.utf8)).unwrap().page(requested: 1)
        #expect(page.rooms.map(\.roomID) == [11])
        #expect(page.rooms[0].areaID == 86 && page.rooms[0].parentAreaID == 2 && page.rooms[0].areaName == "英雄联盟")
        #expect(page.rooms[0].keyframe?.absoluteString == "https://i0.hdslb.com/k.jpg")
        #expect(page.nextPage == 2)
    }

    /// Synthetic: the endpoint needs login. Either list key, offline entries skipped, paging by `count`.
    @Test func followedSynthetic() throws {
        func page(_ json: String, _ n: Int) throws -> LiveRoomPage {
            try JSONDecoder().decode(Envelope<LiveFollowedDTO>.self, from: Data(json.utf8)).unwrap().page(requested: n, pageSize: 2)
        }
        let first = try page(#"""
        {"code":0,"data":{"count":3,"rooms":[
          {"room_id":1,"uid":2,"uname":"甲","title":"a","live_status":1,"cover_from_user":"https://i0.hdslb.com/c.jpg","keyframe":"https://i0.hdslb.com/k.jpg"},
          {"room_id":3,"uid":4,"uname":"乙","title":"b","live_status":0}]}}
        """#, 1)
        #expect(first.rooms.map(\.roomID) == [1])
        #expect(first.rooms[0].cover?.absoluteString == "https://i0.hdslb.com/c.jpg")
        #expect(first.nextPage == 2)
        let last = try page(#"{"code":0,"data":{"count":3,"list":[{"roomid":5,"title":"c"}]}}"#, 2)
        #expect(last.rooms.map(\.roomID) == [5] && last.nextPage == nil)
    }

    @Test func lastHomePageHasNoNext() throws {
        let page = try JSONDecoder().decode(Envelope<LiveHomeDTO>.self, from: Data(#"""
        {"code":0,"data":{"list":[{"roomid":1,"title":"a"},{"title":"no id"}],"has_more":0}}
        """#.utf8)).unwrap().page(requested: 4)
        #expect(page.rooms.map(\.roomID) == [1])
        #expect(page.nextPage == nil)
    }
}
