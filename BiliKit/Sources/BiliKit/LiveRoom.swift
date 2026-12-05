import Foundation

/// Whether a room is broadcasting.
public enum LiveStatus: Int, Sendable {
    case offline = 0
    case live = 1
    /// 轮播: the streamer is offline and the room loops recorded videos.
    case replay = 2
}

/// The streamer (主播) of a room.
public struct LiveStreamer: Sendable, Hashable {
    public let uid: Int
    public let name: String
    public let face: URL?
    /// 粉丝数; format with ``BiliFormat/count(_:)``.
    public let followers: Int?

    public init(uid: Int, name: String, face: URL?, followers: Int?) {
        self.uid = uid; self.name = name; self.face = face; self.followers = followers
    }
}

/// Everything the room screen shows besides the video and the danmaku.
public struct LiveRoomInfo: Sendable, Hashable, Identifiable {
    public var id: Int { roomID }
    /// The real (long) room id; the stream and danmaku calls need this one.
    public let roomID: Int
    /// The vanity id (e.g. 6), if the room has one.
    public let shortID: Int?
    public let status: LiveStatus
    public let title: String
    /// 简介, as plain text.
    public let description: String
    public let tags: [String]
    public let cover: URL?
    public let keyframe: URL?
    /// When the current broadcast started; `nil` unless live.
    public let liveSince: Date?
    public let areaID: Int?
    public let areaName: String?
    public let parentAreaID: Int?
    public let parentAreaName: String?
    public let streamer: LiveStreamer
    /// Popularity as the site words it, e.g. "6.2万人气".
    public let viewersText: String?
    /// 主播公告, if any.
    public let announcement: String?

    public init(roomID: Int, shortID: Int?, status: LiveStatus, title: String, description: String, tags: [String],
                cover: URL?, keyframe: URL?, liveSince: Date?, areaID: Int?, areaName: String?, parentAreaID: Int?,
                parentAreaName: String?, streamer: LiveStreamer, viewersText: String?, announcement: String?) {
        self.roomID = roomID; self.shortID = shortID; self.status = status; self.title = title
        self.description = description; self.tags = tags; self.cover = cover; self.keyframe = keyframe
        self.liveSince = liveSince; self.areaID = areaID; self.areaName = areaName; self.parentAreaID = parentAreaID
        self.parentAreaName = parentAreaName; self.streamer = streamer; self.viewersText = viewersText
        self.announcement = announcement
    }
}

/// `room/v1/Room/get_info`. Accepts short ids; answers code 1 for an unknown room.
struct LiveRoomInfoDTO: Decodable {
    let room_id: FlexInt?
    let short_id: FlexInt?
    let uid: FlexInt?
    let live_status: FlexInt?
    let title: String?
    let description: String?
    let tags: String?
    let user_cover: String?
    let keyframe: String?
    /// Beijing time, "2026-11-14 10:25:51"; "0000-00-00 00:00:00" when offline.
    let live_time: String?
    let area_id: FlexInt?
    let area_name: String?
    let parent_area_id: FlexInt?
    let parent_area_name: String?
    let attention: FlexInt?
    let online: FlexInt?

    private static let beijingTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    func info(master: LiveMasterInfoDTO) -> LiveRoomInfo? {
        guard let id = room_id?.value, id > 0 else { return nil }
        let status = LiveStatus(rawValue: live_status?.value ?? 0) ?? .offline
        let plain = { (s: String?) in (s.map(BiliFormat.stripHTML) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let announcement = plain(master.room_news?.content)
        return LiveRoomInfo(
            roomID: id, shortID: short_id?.value.flatMap { $0 > 0 ? $0 : nil }, status: status,
            title: title ?? "", description: plain(description),
            tags: (tags ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
            cover: BiliFormat.imageURL(user_cover), keyframe: BiliFormat.imageURL(keyframe),
            liveSince: status == .live ? live_time.flatMap(Self.beijingTime.date(from:)) : nil,
            areaID: area_id?.value, areaName: area_name, parentAreaID: parent_area_id?.value, parentAreaName: parent_area_name,
            streamer: LiveStreamer(uid: uid?.value ?? 0, name: master.info?.uname ?? "",
                                   face: BiliFormat.imageURL(master.info?.face),
                                   followers: master.follower_num?.value ?? attention?.value),
            viewersText: online?.value.flatMap { $0 > 0 ? BiliFormat.count($0) + "人气" : nil },
            announcement: announcement.isEmpty ? nil : announcement)
    }
}

/// `live_user/v1/Master/info`: the streamer's name, avatar, followers and announcement.
struct LiveMasterInfoDTO: Decodable {
    struct Info: Decodable { let uname: String?; let face: String? }
    struct News: Decodable { let content: String? }
    let info: Info?
    let follower_num: FlexInt?
    let room_news: News?
}

extension BiliClient {
    /// Room detail. `id` may be a short id; ``LiveRoomInfo/roomID`` is always the long one.
    /// Throws ``LiveError/roomNotFound`` for an unknown room.
    public func liveRoom(id: Int) async throws -> LiveRoomInfo {
        let room: LiveRoomInfoDTO
        do {
            room = try await get(LiveRoomInfoDTO.self, "https://api.live.bilibili.com/room/v1/Room/get_info",
                                 query: ["room_id": String(id)])
        } catch let BiliError.api(code, _) where code == 1 {
            throw LiveError.roomNotFound
        }
        guard let uid = room.uid?.value else { throw LiveError.roomNotFound }
        let master = try await get(LiveMasterInfoDTO.self, "https://api.live.bilibili.com/live_user/v1/Master/info",
                                   query: ["uid": String(uid)])
        guard let info = room.info(master: master) else { throw LiveError.roomNotFound }
        return info
    }
}
