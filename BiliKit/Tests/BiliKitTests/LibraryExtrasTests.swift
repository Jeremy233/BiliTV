import Foundation
import Testing
@testable import BiliKit

/// `library-toview.json` and `library-fav-resources.json` are hand-written in the shapes the web
/// watch-later and favlist pages read: both endpoints need login and were never called with an account.
@Suite struct LibraryExtrasTests {
    @Test func watchLaterKeepsAids() throws {
        let videos = try fixture("library-toview", as: WatchLaterListDTO.self).videos
        #expect(videos.map(\.aid) == [900_000_101, 900_000_102, 900_000_103])
        #expect(videos.map(\.id) == ["BV1fx411c7a1", "BV1fx411c7a2", "BV1fx411c7a3"])

        let fresh = videos[0].card
        #expect(fresh.progress == nil && fresh.durationText == "12:34" && fresh.viewsText == "1.2万")
        #expect(fresh.cover?.absoluteString == "https://i0.hdslb.com/bfs/fixture/tv-1.jpg")
        #expect(fresh.ownerName == "示例用户1" && fresh.ownerMID == 10001)
        #expect(fresh.published == Date(timeIntervalSince1970: 1_700_000_000))

        let half = videos[1].card
        #expect(half.progress == 300 && half.durationSeconds == 600 && half.ownerMID == 10002 && half.ownerFace == nil)
        #expect(half.cover?.absoluteString == "https://i1.hdslb.com/bfs/fixture/tv-2.jpg" && half.viewsText == "98")

        let finished = videos[2].card
        #expect(finished.progress == -1 && finished.cover == nil && finished.published == nil)
    }

    @Test func folderKeepsAidsAndDropsWhatCannotPlay() throws {
        let page = try fixture("library-fav-resources", as: FavFolderMediaDTO.self).page(requested: 1)
        #expect(page.videos.map(\.aid) == [900_000_201, 900_000_202, 900_000_205])
        #expect(page.nextPage == 2)

        let first = page.videos[0].card
        #expect(first.bvid == "BV1fx411c7b1" && first.durationText == "1:02:03" && first.viewsText == "1.2亿")
        #expect(first.ownerFace?.absoluteString == "https://i0.hdslb.com/bfs/fixture/face-1.jpg" && first.progress == nil)

        let strings = page.videos[1].card
        #expect(strings.bvid == "BV1fx411c7b2" && strings.durationText == "1:01" && strings.viewsText == "42")
        #expect(strings.ownerMID == 10002 && strings.published == Date(timeIntervalSince1970: 1_690_000_000))
        #expect(strings.cover?.absoluteString == "https://i1.hdslb.com/bfs/fixture/fav-v2.jpg")
    }

    @Test func emptyFolder() throws {
        let page = try envelope(#"{"code":0,"data":{"info":{"id":1,"media_count":0},"medias":null,"has_more":false}}"#,
                                as: FavFolderMediaDTO.self).page(requested: 1)
        #expect(page.videos.isEmpty && page.nextPage == nil)
    }

    @Test func emptyWatchLater() throws {
        let videos = try envelope(#"{"code":0,"data":{"count":0,"list":null}}"#, as: WatchLaterListDTO.self).videos
        #expect(videos.isEmpty)
    }
}
