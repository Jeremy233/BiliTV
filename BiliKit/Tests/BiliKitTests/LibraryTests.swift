import Foundation
import Testing
@testable import BiliKit

/// Everything here needs login, so the fixtures (`library-*.json`) are hand-written in the shapes the
/// web history, favlist and following pages read. None of them was checked against a logged-in answer.
@Suite struct LibraryTests {
    func history(_ filter: HistoryFilter) throws -> HistoryEntryPage {
        try fixture("library-history", as: HistoryCursorDTO.self).page(keeping: filter)
    }

    @Test func historyEntries() throws {
        let page = try history(.all)
        #expect(page.entries.map(\.id) == ["archive_1000000001", "archive_1000000002", "pgc_3000", "live_900001", "article_5000"])
        #expect(page.next == HistoryEntryCursor(max: 1_000_000_005, viewAt: 1_700_000_000, business: "article"))

        let multiPart = page.entries[0]
        #expect(multiPart.target == .video(bvid: "BV1xx411c7aa"))
        #expect(multiPart.subtitle == "P2 第二部分")
        #expect(multiPart.device == .pc && multiPart.device.title == "电脑")
        #expect(multiPart.viewedAt == Date(timeIntervalSince1970: 1_700_000_400))
        #expect(multiPart.progress == 120 && multiPart.durationSeconds == 600)
        #expect(multiPart.cover?.absoluteString == "https://i0.hdslb.com/bfs/fixture/h-1.jpg")
        let card = try #require(multiPart.card)
        #expect(card.bvid == "BV1xx411c7aa" && card.page == 2 && card.progress == 120 && card.durationText == "10:00")

        let finished = page.entries[1]
        #expect(finished.progress == -1 && finished.device == .tv && finished.ownerMID == 10002 && finished.subtitle == nil)
        #expect(finished.cover?.absoluteString == "https://i1.hdslb.com/bfs/fixture/h-2.jpg")

        let episode = page.entries[2]
        #expect(episode.target == .episode(epid: 300_001))
        #expect(episode.subtitle == "第3话 示例标题" && episode.badge == "番剧" && episode.device == .phone)
        #expect(episode.progress == 600 && episode.card == nil)

        let live = page.entries[3]
        #expect(live.target == .liveRoom(900_001) && live.subtitle == "单机游戏" && live.badge == "直播中")
        #expect(live.device == .pad && live.progress == nil && live.durationSeconds == nil)

        let article = page.entries[4]
        #expect(article.target == .other(URL(string: "https://www.bilibili.com/read/cv5000")))
        #expect(article.cover?.absoluteString == "https://i0.hdslb.com/bfs/fixture/h-5.jpg")
    }

    @Test func historyFilters() throws {
        #expect(try history(.video).entries.map(\.id) == ["archive_1000000001", "archive_1000000002"])
        #expect(try history(.bangumi).entries.map(\.id) == ["pgc_3000"])
        #expect(try history(.live).entries.map(\.id) == ["live_900001"])
        #expect(HistoryFilter.allCases.map(\.title) == ["全部", "视频", "直播", "番剧影视"])
        #expect(HistoryFilter.bangumi.type == "archive" && HistoryFilter.live.type == "live")
    }

    @Test func historyEnd() throws {
        let page = try envelope(#"{"code":0,"data":{"cursor":{"max":0,"view_at":0,"business":""},"list":[]}}"#, as: HistoryCursorDTO.self)
            .page(keeping: .all)
        #expect(page.entries.isEmpty && page.next == nil)
    }

    @Test func devices() {
        #expect([1, 3, 5, 7, 12].allSatisfy { HistoryDevice(dt: $0) == .phone })
        #expect([4, 6, 10, 13].allSatisfy { HistoryDevice(dt: $0) == .pad })
        #expect(HistoryDevice(dt: 33) == .tv && HistoryDevice(dt: 11) == .tv && HistoryDevice(dt: 14) == .pc)
        #expect(HistoryDevice(dt: 8) == .car && HistoryDevice(dt: 0) == .other && HistoryDevice(dt: nil) == .other)
    }

    @Test func createdFolders() throws {
        let page = try fixture("library-fav-created", as: FavFolderListDTO.self).page(requested: 1)
        #expect(page.folders.map(\.id) == [1_000_001, 1_000_002])
        #expect(page.nextPage == 2)
        let first = page.folders[0]
        #expect(first.folder == FavFolder(id: 1_000_001, title: "默认收藏夹", mediaCount: 12))
        #expect(first.cover?.absoluteString == "https://i0.hdslb.com/bfs/fixture/fav-1.jpg")
        #expect(first.ownerName == "示例用户1" && first.ownerMID == 10001 && !first.isPrivate && first.collection == nil)
        let secret = page.folders[1]
        #expect(secret.isPrivate && secret.folder.mediaCount == 3 && secret.ownerMID == 10001 && secret.cover == nil)
    }

    @Test func subscribedFolders() throws {
        let page = try fixture("library-fav-collected", as: FavFolderListDTO.self).page(requested: 1)
        #expect(page.nextPage == nil)
        #expect(page.folders[0].collection == nil && page.folders[0].ownerName == "示例用户2")
        let season = try #require(page.folders[1].collection)
        #expect(season == UploaderCollection(kind: .season, collectionID: 897_604, ownerMID: 10001, title: "示例合集 4K HDR",
                                             cover: URL(string: "https://archive.biliimg.com/bfs/fixture/season.jpg"),
                                             count: 31, intro: "示例合集简介"))
        #expect(FavOrder.allCases.map(\.param) == ["mtime", "view", "pubtime"])
        #expect(FavOrder.allCases.map(\.title) == ["最近收藏", "最多播放", "最近投稿"])
    }

    @Test func followings() throws {
        let dto = try fixture("library-followings", as: FollowingsDTO.self)
        let page = dto.page(requested: 1, pageSize: 2)
        #expect(page.users.map(\.mid) == [10003, 10004] && page.total == 3 && page.nextPage == 2)
        #expect(page.users[0] == FollowedUser(mid: 10003, name: "示例用户3", face: URL(string: "https://i0.hdslb.com/bfs/fixture/face-3.jpg"),
                                              sign: "示例签名", verification: "示例认证",
                                              followedAt: Date(timeIntervalSince1970: 1_700_000_000)))
        #expect(page.users[1].verification == nil && page.users[1].face?.absoluteString == "https://i1.hdslb.com/bfs/fixture/face-4.jpg")
        #expect(page.users[1].followedAt == Date(timeIntervalSince1970: 1_690_000_000))
        #expect(dto.page(requested: 1, pageSize: 50).nextPage == nil)
    }

    @Test func notInterestedForm() {
        let form = BiliClient.dislikeForm(aid: 11, ownerMID: 22, trackID: nil, reason: .uploader)
        #expect(form["goto"] == "av" && form["id"] == "11" && form["mid"] == "22" && form["reason_id"] == "4")
        #expect(form["track_id"] == "" && form["feedback_page"] == "1" && form["app_id"] == "100" && form["platform"] == "5")
        #expect(BiliClient.dislikeForm(aid: 1, ownerMID: 2, trackID: "t", reason: .content)["reason_id"] == "1")
        #expect(NotInterestedReason.allCases.map(\.title) == ["内容不感兴趣", "不想看此UP主"])
    }
}
