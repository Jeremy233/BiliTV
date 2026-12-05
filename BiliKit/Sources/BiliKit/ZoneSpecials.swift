import Foundation

// 超高清 and 视频播客: entries of the home page channel list that open special pages instead of a
// zone. Each page shows a list the site keeps by hand; these are the same lists, read the way the
// pages read them (page config and component scripts checked 2026-12-03):
//
// - 超高清专区, https://www.bilibili.com/blackboard/era/Vp41b8bsU9Wkog3X.html: a `VideolistPc`
//   component with `data_id` 29ERA1wloghvjau00, loaded 50 at a time from
//   `x/activity_components/eva_operation/list`.
// - 视频播客专区, https://www.bilibili.com/blackboard/era/jpyPhRRrMn3fmZ2B.html: a `PcPlaylist`
//   component showing the public playlist 3628308062, loaded from `medialist/gateway/base/detail`.
//
// 公益 links to love.bilibili.com, which is not a video list.

/// A special page of the channel list that has no zone id.
public struct ZoneSpecial: Sendable, Hashable, Identifiable {
    public enum Source: Sendable, Hashable {
        /// A list kept on the site's activity platform, by its source id.
        case operationList(String)
        /// A public playlist (a favourites folder), by its media id.
        case playlist(Int)
    }

    public let name: String
    /// The channel list's route for the entry.
    public let route: String
    public let source: Source
    public var id: String { route }

    public init(name: String, route: String, source: Source) { self.name = name; self.route = route; self.source = source }

    /// About a hundred 4K videos picked by the site, in the page's order.
    public static let ultraHD = ZoneSpecial(name: "超高清", route: "hd", source: .operationList("29ERA1wloghvjau00"))
    /// Long talk videos, newest first.
    public static let videoPodcast = ZoneSpecial(name: "视频播客", route: "video_podcast", source: .playlist(3628308062))
    /// 超高清, then 视频播客.
    public static let all: [ZoneSpecial] = [.ultraHD, .videoPodcast]
}

// MARK: - DTOs

/// `x/activity_components/eva_operation/list`: `{list, page{num, ps, total}}`.
struct SpecialOperationList: Decodable {
    struct Item: Decodable {
        struct Object: Decodable {
            struct Owner: Decodable { let mid: FlexInt?; let name: String?; let face: String? }
            struct Stat: Decodable { let view: FlexInt? }
            let title: String?
            let pic: String?
            let duration: FlexInt?
            let pubdate: FlexInt?
            let owner: Owner?
            let stat: Stat?
        }
        /// The bvid when `object_type` is 1 (a video).
        let object_id: Lenient.Text?
        let object_type: FlexInt?
        let object: Object?

        var card: VideoCard? {
            guard object_type?.value == 1, let bv = Lenient.text(object_id?.value), bv.hasPrefix("BV"),
                  let o = object, let title = Lenient.text(o.title) else { return nil }
            let seconds = o.duration?.value
            return VideoCard(bvid: bv, title: title, cover: BiliFormat.imageURL(o.pic), ownerName: o.owner?.name ?? "",
                             ownerMID: o.owner?.mid?.value ?? 0, ownerFace: BiliFormat.imageURL(o.owner?.face),
                             durationText: seconds.map(BiliFormat.duration), durationSeconds: seconds,
                             viewsText: o.stat?.view?.value.map(BiliFormat.count), published: Lenient.date(o.pubdate))
        }
    }
    struct Page: Decodable { let total: FlexInt? }
    let list: [Lenient.Item<Item>]?
    let page: Page?

    func zonePage(requested pn: Int, pageSize: Int) -> ZonePage {
        let raw = list ?? []
        let more = !raw.isEmpty && pn * pageSize < (page?.total?.value ?? 0)
        return ZonePage(cards: raw.compactMap { $0.value?.card }, nextPage: more ? pn + 1 : nil)
    }
}

/// `medialist/gateway/base/detail`: `{info{media_count}, medias}`; `medias` is null past the end.
struct SpecialPlaylistDetail: Decodable {
    struct Info: Decodable { let media_count: FlexInt? }
    struct Media: Decodable {
        struct Upper: Decodable { let mid: FlexInt?; let name: String?; let face: String? }
        struct Count: Decodable { let play: FlexInt? }
        let bvid: String?
        let bv_id: String?
        let title: String?
        let cover: String?
        let duration: FlexInt?
        let pubtime: FlexInt?
        /// 2 is a video.
        let type: FlexInt?
        /// 0 is available; the favourites API marks deleted videos with a non-zero value.
        let attr: FlexInt?
        let upper: Upper?
        let cnt_info: Count?

        var card: VideoCard? {
            guard (type?.value ?? 2) == 2, (attr?.value ?? 0) == 0, let bv = Lenient.text(bvid) ?? Lenient.text(bv_id),
                  let title = Lenient.text(self.title) else { return nil }
            let seconds = duration?.value
            return VideoCard(bvid: bv, title: title, cover: BiliFormat.imageURL(cover), ownerName: upper?.name ?? "",
                             ownerMID: upper?.mid?.value ?? 0, ownerFace: BiliFormat.imageURL(upper?.face),
                             durationText: seconds.map(BiliFormat.duration), durationSeconds: seconds,
                             viewsText: cnt_info?.play?.value.map(BiliFormat.count), published: Lenient.date(pubtime))
        }
    }
    let info: Info?
    let medias: [Lenient.Item<Media>]?

    func zonePage(requested pn: Int, pageSize: Int) -> ZonePage {
        let raw = medias ?? []
        let more = !raw.isEmpty && pn * pageSize < (info?.media_count?.value ?? 0)
        return ZonePage(cards: raw.compactMap { $0.value?.card }, nextPage: more ? pn + 1 : nil)
    }
}

// MARK: - Requests

extension BiliClient {
    /// The videos of a special page in the page's order: 50 per page for 超高清, 20 for 视频播客.
    public func specialVideos(_ special: ZoneSpecial, page: Int = 1) async throws -> ZonePage {
        try await ensureBuvid()
        switch special.source {
        case let .operationList(sourceID):
            return try await get(SpecialOperationList.self, "https://api.bilibili.com/x/activity_components/eva_operation/list",
                                 query: ["source_id": sourceID, "pn": String(page), "ps": "50"])
                .zonePage(requested: page, pageSize: 50)
        case let .playlist(mediaID):
            return try await get(SpecialPlaylistDetail.self, "https://api.bilibili.com/medialist/gateway/base/detail",
                                 query: ["media_id": String(mediaID), "pn": String(page), "ps": "20"])
                .zonePage(requested: page, pageSize: 20)
        }
    }
}
