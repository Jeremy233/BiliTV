import Foundation

/// One live room as shown in a grid or a shelf, normalised across the endpoints that list rooms:
/// the live home, areas, followed streamers, search results and the dynamic feed.
public struct LiveRoomCard: Sendable, Hashable, Identifiable {
    public var id: Int { roomID }
    /// The real (long) room id; pass it to ``BiliClient/liveRoom(id:)`` and the stream calls.
    public let roomID: Int
    public let title: String
    /// Cover set by the streamer, https, without a size suffix (see ``coverURL(width:height:)``).
    public let cover: URL?
    /// A recent frame of the stream, refreshed by the server every few minutes.
    public let keyframe: URL?
    public let streamerUID: Int
    public let streamerName: String
    public let streamerFace: URL?
    public let areaID: Int?
    public let areaName: String?
    public let parentAreaID: Int?
    public let parentAreaName: String?
    /// What the site shows on the card: "2783人看过" or "90.9万人气".
    public let viewersText: String?
    /// False only where a list also returns rooms that are offline (search results).
    public let isLive: Bool

    public init(roomID: Int, title: String, cover: URL?, keyframe: URL?, streamerUID: Int, streamerName: String,
                streamerFace: URL?, areaID: Int?, areaName: String?, parentAreaID: Int?, parentAreaName: String?,
                viewersText: String?, isLive: Bool = true) {
        self.roomID = roomID; self.title = title; self.cover = cover; self.keyframe = keyframe
        self.streamerUID = streamerUID; self.streamerName = streamerName; self.streamerFace = streamerFace
        self.areaID = areaID; self.areaName = areaName; self.parentAreaID = parentAreaID
        self.parentAreaName = parentAreaName; self.viewersText = viewersText; self.isLive = isLive
    }

    /// For lists that know only the area's name: search results and the dynamic feed.
    public init(roomID: Int, title: String, cover: URL?, streamerName: String, streamerMID: Int, streamerFace: URL?,
                viewersText: String?, area: String?, isLive: Bool) {
        self.init(roomID: roomID, title: title, cover: cover, keyframe: nil, streamerUID: streamerMID,
                  streamerName: streamerName, streamerFace: streamerFace, areaID: nil, areaName: area,
                  parentAreaID: nil, parentAreaName: nil, viewersText: viewersText, isLive: isLive)
    }

    /// The streamer's user id under the name the rest of the app uses for uploaders.
    public var streamerMID: Int { streamerUID }
    /// The area's name, e.g. "原神" or "单机游戏"; nil when unknown.
    public var area: String? { areaName }

    /// Resized cover from Bilibili's image service: `…jpg@672w_378h_1c.webp`.
    public func coverURL(width: Int, height: Int) -> URL? {
        cover.flatMap { URL(string: "\($0.absoluteString)@\(width)w_\(height)h_1c.webp") }
    }
}

/// One page of live rooms.
public struct LiveRoomPage: Sendable {
    public let rooms: [LiveRoomCard]
    /// Pass back as `page` for more; `nil` at the end.
    public let nextPage: Int?

    public init(rooms: [LiveRoomCard], nextPage: Int?) { self.rooms = rooms; self.nextPage = nextPage }
}

/// A room in any of the list endpoints. Key names differ per endpoint, so all known spellings are read.
struct LiveRoomItemDTO: Decodable {
    struct WatchedShow: Decodable { let text_large: String? }
    let roomid: FlexInt?
    let room_id: FlexInt?
    let title: String?
    let cover: String?
    let user_cover: String?
    let cover_from_user: String?
    let keyframe: String?
    let system_cover: String?
    let uid: FlexInt?
    let uname: String?
    let face: String?
    let area_v2_id: FlexInt?
    let area_id: FlexInt?
    let area_v2_name: String?
    let area_name: String?
    let area_v2_parent_id: FlexInt?
    let parent_id: FlexInt?
    let area_v2_parent_name: String?
    let parent_name: String?
    let online: FlexInt?
    let watched_show: WatchedShow?
    let is_ad: Bool?

    var card: LiveRoomCard? {
        guard is_ad != true, let id = roomid?.value ?? room_id?.value, id > 0 else { return nil }
        let viewers = watched_show?.text_large.flatMap { $0.isEmpty ? nil : BiliFormat.siteCount($0) }
            ?? online?.value.flatMap { $0 > 0 ? BiliFormat.count($0) + "人气" : nil }
        return LiveRoomCard(roomID: id, title: title ?? "",
                            cover: BiliFormat.imageURL(cover ?? user_cover ?? cover_from_user),
                            keyframe: BiliFormat.imageURL(keyframe ?? system_cover),
                            streamerUID: uid?.value ?? 0, streamerName: uname ?? "", streamerFace: BiliFormat.imageURL(face),
                            areaID: area_v2_id?.value ?? area_id?.value, areaName: area_v2_name ?? area_name,
                            parentAreaID: area_v2_parent_id?.value ?? parent_id?.value,
                            parentAreaName: area_v2_parent_name ?? parent_name, viewersText: viewers)
    }

    /// Cards without ads, invalid entries and repeats, in order.
    static func cards(_ items: [LiveRoomItemDTO]) -> [LiveRoomCard] {
        var seen = Set<Int>()
        return items.compactMap(\.card).filter { seen.insert($0.roomID).inserted }
    }
}

/// `xlive/web-interface/v1/index/getListV2` (the live home page).
struct LiveHomeDTO: Decodable {
    let recommend_room_list: LiveLossyList<LiveRoomItemDTO>?
    let list: LiveLossyList<LiveRoomItemDTO>?
    let has_more: FlexInt?

    func page(requested: Int) -> LiveRoomPage {
        // Page 1 leads with the featured rooms, which the list repeats; the site shows them first.
        let items = (recommend_room_list?.elements ?? []) + (list?.elements ?? [])
        return LiveRoomPage(rooms: LiveRoomItemDTO.cards(items), nextPage: has_more?.value == 1 ? requested + 1 : nil)
    }
}

/// `xlive/web-interface/v1/second/getList`, the endpoint of the site's area pages.
struct LiveAreaRoomsDTO: Decodable {
    let list: LiveLossyList<LiveRoomItemDTO>?
    let has_more: FlexInt?

    func page(requested: Int) -> LiveRoomPage {
        LiveRoomPage(rooms: LiveRoomItemDTO.cards(list?.elements ?? []), nextPage: has_more?.value == 1 ? requested + 1 : nil)
    }
}

/// `xlive/web-ucenter/v1/xfetter/GetWebList` (needs login). Shape not verified: rooms may come as
/// `rooms` or `list`, and offline entries are skipped.
struct LiveFollowedDTO: Decodable {
    struct Item: Decodable {
        let live_status: FlexInt?
        let room: LiveRoomItemDTO
        init(from decoder: Decoder) throws {
            live_status = try decoder.container(keyedBy: K.self).decodeIfPresent(FlexInt.self, forKey: .live_status)
            room = try LiveRoomItemDTO(from: decoder)
        }
        enum K: String, CodingKey { case live_status }
    }
    let rooms: LiveLossyList<Item>?
    let list: LiveLossyList<Item>?
    let count: FlexInt?

    func page(requested: Int, pageSize: Int) -> LiveRoomPage {
        let items = (rooms ?? list)?.elements ?? []
        let live = items.filter { ($0.live_status?.value ?? 1) == 1 }.map(\.room)
        let more = count?.value.map { requested * pageSize < $0 } ?? (items.count == pageSize)
        return LiveRoomPage(rooms: LiveRoomItemDTO.cards(live), nextPage: more ? requested + 1 : nil)
    }
}

extension BiliClient {
    /// Live home recommendations, 15 rooms a page; page 1 starts with the featured rooms.
    /// The site treats -101 on a later page as "log in to see more": that is ``LiveError/loginRequired``.
    public func liveRecommended(page: Int = 1) async throws -> LiveRoomPage {
        try await live {
            try await get(LiveHomeDTO.self, "https://api.live.bilibili.com/xlive/web-interface/v1/index/getListV2",
                          query: ["platform": "web", "page": String(page)])
        }.page(requested: page)
    }

    /// Rooms of a parent area (`areaID` 0: all its sub-areas) or of one sub-area, in the site's default order.
    /// Signed like the site's area page, except for its page-issued `w_webid` token. Anonymous calls
    /// were refused with code -352 (risk control) on 2026-12-02; see docs/api/live.md.
    public func liveRooms(parentAreaID: Int, areaID: Int = 0, page: Int = 1) async throws -> LiveRoomPage {
        try await live {
            try await getSigned(LiveAreaRoomsDTO.self, "https://api.live.bilibili.com/xlive/web-interface/v1/second/getList", query: [
                "platform": "web", "parent_area_id": String(parentAreaID), "area_id": String(areaID),
                "sort_type": "", "page": String(page), "vajra_business_key": "", "web_location": "444.253",
            ])
        }.page(requested: page)
    }

    /// Streamers the logged-in user follows who are live now. Throws ``LiveError/loginRequired`` when logged out.
    public func liveFollowed(page: Int = 1, pageSize: Int = 10) async throws -> LiveRoomPage {
        try await live {
            try await get(LiveFollowedDTO.self, "https://api.live.bilibili.com/xlive/web-ucenter/v1/xfetter/GetWebList",
                          query: ["page": String(page), "page_size": String(pageSize)])
        }.page(requested: page, pageSize: pageSize)
    }
}
