import Foundation

// Library reads that keep the numeric ids the write endpoints need: the watch-later list (for
// `removeFromWatchLater(aid:)`) and the videos of a favourite folder (for `setFavourite(aid:add:remove:)`).
// `watchLater()` and `favFolderVideos(…)` drop them. Both need login: the shapes follow the web
// watch-later and favlist pages and were never seen in a logged-in answer.

/// A video in the watch-later list or in a favourite folder, with its aid.
public struct LibraryVideo: Sendable, Hashable, Identifiable {
    public var id: String { card.bvid }
    public let aid: Int
    /// In the watch-later list `progress` is the seconds watched, `-1` when finished.
    public let card: VideoCard

    public init(aid: Int, card: VideoCard) { self.aid = aid; self.card = card }
}

public struct LibraryVideoPage: Sendable {
    public let videos: [LibraryVideo]
    /// `nil` at the end.
    public let nextPage: Int?

    public init(videos: [LibraryVideo], nextPage: Int?) { self.videos = videos; self.nextPage = nextPage }
}

/// `x/v2/history/toview`.
struct WatchLaterListDTO: Decodable {
    struct Item: Decodable {
        struct Owner: Decodable { let mid: FlexInt?; let name: String?; let face: String? }
        struct Stat: Decodable { let view: FlexInt? }
        let aid: FlexInt?
        let bvid: String?
        let title: String?
        let pic: String?
        let duration: FlexInt?
        let pubdate: FlexInt?
        let owner: Owner?
        let stat: Stat?
        let progress: FlexInt?

        var video: LibraryVideo? {
            guard let aid = aid?.value, let bvid, !bvid.isEmpty, let title else { return nil }
            let progress = progress?.value
            let card = VideoCard(bvid: bvid, title: title, cover: BiliFormat.imageURL(pic), ownerName: owner?.name ?? "",
                                 ownerMID: owner?.mid?.value ?? 0, ownerFace: BiliFormat.imageURL(owner?.face),
                                 durationText: duration?.value.map(BiliFormat.duration), durationSeconds: duration?.value,
                                 viewsText: stat?.view?.value.map(BiliFormat.count),
                                 published: pubdate?.value.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                                 progress: progress == 0 ? nil : progress)
            return LibraryVideo(aid: aid, card: card)
        }
    }
    let list: LossyArray<Item>?

    var videos: [LibraryVideo] { (list?.elements ?? []).compactMap(\.video) }
}

/// `x/v3/fav/resource/list`.
struct FavFolderMediaDTO: Decodable {
    struct Media: Decodable {
        struct Upper: Decodable { let mid: FlexInt?; let name: String?; let face: String? }
        struct Count: Decodable { let play: FlexInt? }
        let id: FlexInt?
        /// 2 video, 12 audio, 21 合集.
        let type: FlexInt?
        /// 0 available; 9 deleted by the uploader, 1 deleted for another reason.
        let attr: FlexInt?
        let title: String?
        let cover: String?
        let duration: FlexInt?
        let upper: Upper?
        let cnt_info: Count?
        let pubtime: FlexInt?
        let bvid: String?
        let bv_id: String?

        var video: LibraryVideo? {
            guard (type?.value ?? 2) == 2, (attr?.value ?? 0) == 0, let aid = id?.value, let title,
                  let bvid = [bvid, bv_id].compactMap({ $0 }).first(where: { !$0.isEmpty }) else { return nil }
            let card = VideoCard(bvid: bvid, title: title, cover: BiliFormat.imageURL(cover), ownerName: upper?.name ?? "",
                                 ownerMID: upper?.mid?.value ?? 0, ownerFace: BiliFormat.imageURL(upper?.face),
                                 durationText: duration?.value.map(BiliFormat.duration), durationSeconds: duration?.value,
                                 viewsText: cnt_info?.play?.value.map(BiliFormat.count),
                                 published: pubtime?.value.map { Date(timeIntervalSince1970: TimeInterval($0)) })
            return LibraryVideo(aid: aid, card: card)
        }
    }
    let medias: LossyArray<Media>?
    let has_more: FlexBool?

    func page(requested pn: Int) -> LibraryVideoPage {
        let videos = (medias?.elements ?? []).compactMap(\.video)
        return LibraryVideoPage(videos: videos, nextPage: (has_more?.value ?? false) ? pn + 1 : nil)
    }
}

extension BiliClient {
    /// The watch-later list, most recently added first, with aids.
    public func watchLaterVideos() async throws -> [LibraryVideo] {
        try await get(WatchLaterListDTO.self, "https://api.bilibili.com/x/v2/history/toview").videos
    }

    /// The videos of a favourite folder with their aids. Videos the uploader deleted and other kinds
    /// of item (audio, 合集) are left out.
    public func favFolderEntries(folderID: Int, order: FavOrder = .recentlyAdded, page: Int = 1,
                                 pageSize: Int = 20) async throws -> LibraryVideoPage {
        try await get(FavFolderMediaDTO.self, "https://api.bilibili.com/x/v3/fav/resource/list", query: [
            "media_id": String(folderID), "pn": String(page), "ps": String(pageSize), "keyword": "",
            "order": order.param, "type": "0", "tid": "0", "platform": "web",
        ]).page(requested: page)
    }
}
