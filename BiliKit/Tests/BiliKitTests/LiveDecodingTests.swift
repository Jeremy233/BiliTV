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
        #expect(card.viewersText == "2.3万")
    }

    @Test func lastHomePageHasNoNext() throws {
        let page = try JSONDecoder().decode(Envelope<LiveHomeDTO>.self, from: Data(#"""
        {"code":0,"data":{"list":[{"roomid":1,"title":"a"},{"title":"no id"}],"has_more":0}}
        """#.utf8)).unwrap().page(requested: 4)
        #expect(page.rooms.map(\.roomID) == [1])
        #expect(page.nextPage == nil)
    }
}
