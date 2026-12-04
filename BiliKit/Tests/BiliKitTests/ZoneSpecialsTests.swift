import Foundation
import Testing
@testable import BiliKit

/// `Fixtures/zone-special-*.json` are scrubbed captures (2026-12-03) of the lists behind the 超高清 and
/// 视频播客 pages: `x/activity_components/eva_operation/list` page 1 of 2 and
/// `medialist/gateway/base/detail` page 1. Each has extra entries the decoder must skip, added by hand.
@Suite struct ZoneSpecialsTests {
    private func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Envelope<T>.self, from: Data(contentsOf: url)).unwrap()
    }

    @Test func operationList() throws {
        let page = try decode(SpecialOperationList.self, "zone-special-hd").zonePage(requested: 1, pageSize: 50)
        // A non-video entry and one without its object are dropped.
        #expect(page.cards.map(\.bvid) == ["BV1FAKE00301X", "BV1FAKE00302X", "BV1FAKE00303X"])
        #expect(page.nextPage == 2)
        let c = page.cards[0]
        #expect(c.title == "示例超高清视频1")
        #expect(c.cover?.absoluteString == "https://i0.hdslb.com/bfs/archive/fake-cover-301.jpg")
        #expect(c.ownerName == "UP主11" && c.ownerMID == 10011)
        #expect(c.ownerFace?.absoluteString == "https://i0.hdslb.com/bfs/face/fake-face-10011.jpg")
        #expect(c.durationText == "40:31" && c.durationSeconds == 2431 && c.viewsText == "341.8万")
        #expect(c.published == Date(timeIntervalSince1970: 1_782_484_777))
    }

    @Test func operationListLastPage() throws {
        let page = try decode(SpecialOperationList.self, "zone-special-hd").zonePage(requested: 2, pageSize: 50)
        #expect(page.nextPage == nil)
    }

    @Test func playlist() throws {
        let list = try decode(SpecialPlaylistDetail.self, "zone-special-podcast")
        let page = list.zonePage(requested: 1, pageSize: 20)
        // The deleted entry (attr 9) is dropped.
        #expect(page.cards.map(\.bvid) == ["BV1FAKE00401X", "BV1FAKE00402X", "BV1FAKE00403X"])
        #expect(page.nextPage == 2)
        let c = page.cards[0]
        #expect(c.title == "示例视频播客1" && c.ownerName == "UP主21" && c.ownerMID == 10021)
        #expect(c.cover?.absoluteString == "https://i0.hdslb.com/bfs/archive/fake-cover-401.jpg")
        #expect(c.durationText == "52:45" && c.viewsText == "181.3万")
        #expect(list.zonePage(requested: 29, pageSize: 20).nextPage == nil)
    }

    @Test func playlistPastTheEnd() throws {
        let json = #"{"code":0,"message":"success","data":{"info":{"media_count":575},"medias":null}}"#
        let list = try JSONDecoder().decode(Envelope<SpecialPlaylistDetail>.self, from: Data(json.utf8)).unwrap()
        let page = list.zonePage(requested: 30, pageSize: 20)
        #expect(page.cards.isEmpty && page.nextPage == nil)
    }

    @Test func table() {
        #expect(ZoneSpecial.all.map(\.name) == ["超高清", "视频播客"])
        #expect(ZoneSpecial.all.map(\.route) == ["hd", "video_podcast"])
    }
}
