import Foundation
import BiliKit

/// Fictional uploader spaces for `-useMocks`, built on `MockCatalog.uploaders`. 山海纪行 (mid 101) is
/// live, so its page shows the "直播中" button; 103 and 108 are the ones the mock account follows.
extension MockCatalog {
    static func uploaderProfile(mid: Int) -> UploaderProfile {
        let index = uploaders.firstIndex { $0.mid == mid } ?? 0
        let up = uploaders[index]
        let verification = ["2025 百大 UP 主、知名旅行 UP 主", nil, "知名纪录片 UP 主", "美食领域优质创作者", nil,
                            "数码领域优质创作者", nil, "知名户外 UP 主", nil, nil][index % 10]
        let room = mid == 101 ? LiveRoom(roomID: 7000, isLive: true, title: "火山岛上看日出", cover: URL(string: "mock://cover/4")) : nil
        return UploaderProfile(mid: mid, name: up.name, face: up.face, banner: URL(string: "mock://cover/\(index + 6)"),
                               sign: searchUsers[index].sign, level: 6, verification: verification, vipLabel: index % 3 == 0 ? "年度大会员" : nil,
                               followers: up.fans, following: 120 + index * 31, likes: up.fans * 9 + 4_200,
                               videoCount: 60, isFollowing: [103, 108].contains(mid), liveRoom: room)
    }

    /// Three pages of 20. The order rotates the catalog so each sort shows a different first page.
    static func uploaderVideos(mid: Int, order: SpaceVideoOrder, after cursor: SpaceVideoCursor?) -> SpaceVideoPage {
        // The cursor's value is not public; the mock writes the next page number into it and finds it again.
        let page = (2...3).first { SpaceVideoCursor(lastAID: $0) == cursor } ?? 1
        let shift = (SpaceVideoOrder.allCases.firstIndex(of: order) ?? 0) * 7
        let cards = videos(20, offset: shift + (page - 1) * 20, tag: "up\(mid)-\(shift)-")
        return SpaceVideoPage(cards: cards, total: 60, next: page < 3 ? SpaceVideoCursor(lastAID: page + 1) : nil)
    }

    static func uploaderCollections(mid: Int) -> [UploaderCollection] {
        let seasons = [("火山岛七日", 7), ("北欧极光之旅", 12), ("一个人的冬天", 24), ("城市夜行", 31)]
        let series = [("旅行 vlog", 46), ("器材分享", 9)]
        return seasons.enumerated().map { i, row in
            UploaderCollection(kind: .season, collectionID: 5000 + i, ownerMID: mid, title: row.0,
                               cover: URL(string: "mock://cover/\(i * 3 + 1)"), count: row.1, intro: "")
        } + series.enumerated().map { i, row in
            UploaderCollection(kind: .series, collectionID: 6000 + i, ownerMID: mid, title: row.0,
                               cover: URL(string: "mock://cover/\(i * 5 + 2)"), count: row.1, intro: "")
        }
    }

    /// 30 a page, as many as the collection says it holds.
    static func uploaderCollectionVideos(_ collection: UploaderCollection, page: Int) -> SpacePage {
        let total = uploaderCollections(mid: collection.ownerMID).first { $0.id == collection.id }?.count ?? 12
        let start = (page - 1) * 30
        let count = max(0, min(30, total - start))
        let cards = videos(count, offset: collection.collectionID % 24 + start, tag: "c\(collection.collectionID)-")
        return SpacePage(cards: cards, nextPage: start + count < total ? page + 1 : nil)
    }
}
