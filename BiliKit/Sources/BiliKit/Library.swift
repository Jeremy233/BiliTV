import Foundation

// The personal library: watch history, watch later, favourites, followings and the "not interested"
// feedback on recommendations. Everything here needs login except public favourite folders and public
// following lists. Request shapes follow what the current web pages send (history, watchlater,
// space favlist, home feed); the write endpoints are implemented from those pages and never called.

// MARK: - History

public enum HistoryFilter: Sendable, Hashable, CaseIterable {
    case all
    /// Ordinary videos.
    case video
    case live
    /// 番剧 and 影视.
    case bangumi

    public var title: String {
        switch self {
        case .all: "全部"
        case .video: "视频"
        case .live: "直播"
        case .bangumi: "番剧影视"
        }
    }

    /// `type` of `history/cursor`: the site lists videos, 番剧 and 课程 together under "archive".
    var type: String {
        switch self {
        case .all: "all"
        case .video, .bangumi: "archive"
        case .live: "live"
        }
    }

    func keeps(business: String) -> Bool {
        switch self {
        case .all: true
        case .video: business == "archive"
        case .live: business == "live"
        case .bangumi: business == "pgc"
        }
    }
}

public enum HistoryDevice: Sendable, Hashable {
    case phone, pad, pc, tv, car, other

    public var title: String {
        switch self {
        case .phone: "手机"
        case .pad: "平板"
        case .pc: "电脑"
        case .tv: "电视"
        case .car: "车机"
        case .other: "其他设备"
        }
    }

    /// `history.dt`, grouped the way the web history page does.
    init(dt: Int?) {
        self = switch dt {
        case 1, 3, 5, 7, 12: .phone
        case 4, 6, 10, 13: .pad
        case 2, 14: .pc
        case 11, 33: .tv
        case 8: .car
        default: .other
        }
    }
}

public struct HistoryEntry: Sendable, Hashable, Identifiable {
    public enum Target: Sendable, Hashable {
        case video(bvid: String)
        /// A 番剧/影视 episode.
        case episode(epid: Int)
        case liveRoom(Int)
        /// 专栏, 课程 and anything else: open the web page if at all.
        case other(URL?)
    }

    /// Also the key `deleteHistory` sends ("archive_123").
    public let id: String
    public let target: Target
    public let title: String
    /// "第3话 …" for episodes, the part title for multi-part videos, the area for live rooms.
    public let subtitle: String?
    public let cover: URL?
    public let ownerName: String
    public let ownerMID: Int
    public let ownerFace: URL?
    /// "番剧", "电影", "直播中" …
    public let badge: String?
    public let device: HistoryDevice
    public let viewedAt: Date
    /// Seconds watched, `-1` when finished; `nil` for live rooms and articles.
    public let progress: Int?
    public let durationSeconds: Int?
    /// For `.video` entries: a grid card with progress and part filled in.
    public let card: VideoCard?

    public init(id: String, target: Target, title: String, subtitle: String?, cover: URL?, ownerName: String, ownerMID: Int,
                ownerFace: URL?, badge: String?, device: HistoryDevice, viewedAt: Date, progress: Int?, durationSeconds: Int?,
                card: VideoCard?) {
        self.id = id; self.target = target; self.title = title; self.subtitle = subtitle; self.cover = cover
        self.ownerName = ownerName; self.ownerMID = ownerMID; self.ownerFace = ownerFace; self.badge = badge
        self.device = device; self.viewedAt = viewedAt; self.progress = progress; self.durationSeconds = durationSeconds
        self.card = card
    }
}

/// Where the next history page starts.
public struct HistoryEntryCursor: Sendable, Hashable {
    let max: Int
    let viewAt: Int
    let business: String

    public init(max: Int, viewAt: Int, business: String) { self.max = max; self.viewAt = viewAt; self.business = business }
}

public struct HistoryEntryPage: Sendable {
    public let entries: [HistoryEntry]
    /// `nil` at the end.
    public let next: HistoryEntryCursor?

    public init(entries: [HistoryEntry], next: HistoryEntryCursor?) { self.entries = entries; self.next = next }
}

struct HistoryCursorDTO: Decodable {
    struct Cursor: Decodable { let max: FlexInt?; let view_at: FlexInt?; let business: String? }
    struct Item: Decodable {
        struct History: Decodable {
            let oid: FlexInt?
            let epid: FlexInt?
            let bvid: String?
            let page: FlexInt?
            let part: String?
            let business: String?
            let dt: FlexInt?
        }
        let title: String?
        let cover: String?
        let covers: LossyArray<String>?
        let uri: String?
        let history: History?
        let videos: FlexInt?
        let author_name: String?
        let author_face: String?
        let author_mid: FlexInt?
        let view_at: FlexInt?
        let progress: FlexInt?
        let duration: FlexInt?
        let badge: String?
        let show_title: String?
        let tag_name: String?
        let kid: FlexInt?

        var entry: HistoryEntry? {
            guard let h = history, let business = h.business, let kid = kid?.value ?? h.oid?.value, let title else { return nil }
            // Articles send `cover: ""` and the picture in `covers`.
            let cover = BiliFormat.imageURL(cover) ?? BiliFormat.imageURL(covers?.elements.first)
            let viewedAt = Date(timeIntervalSince1970: TimeInterval(view_at?.value ?? 0))
            let part = h.page?.value
            let target: HistoryEntry.Target
            var subtitle: String?
            var card: VideoCard?
            switch business {
            case "archive" where !(h.bvid ?? "").isEmpty:
                let bvid = h.bvid ?? ""
                target = .video(bvid: bvid)
                if (videos?.value ?? 1) > 1, let p = h.part, !p.isEmpty { subtitle = "P\(part ?? 1) \(p)" }
                card = VideoCard(bvid: bvid, title: title, cover: cover, ownerName: author_name ?? "", ownerMID: author_mid?.value ?? 0,
                                 ownerFace: BiliFormat.imageURL(author_face), durationText: duration?.value.map(BiliFormat.duration),
                                 durationSeconds: duration?.value, viewsText: nil, published: viewedAt,
                                 progress: progress?.value, page: part)
            case "pgc" where (h.epid?.value ?? 0) > 0:
                target = .episode(epid: h.epid?.value ?? 0)
                subtitle = show_title
            case "live":
                target = .liveRoom(h.oid?.value ?? kid)
                subtitle = tag_name
            default:
                target = .other(BiliFormat.imageURL(uri))
            }
            let isVideoLike = business == "archive" || business == "pgc" || business == "cheese"
            return HistoryEntry(id: "\(business)_\(kid)", target: target, title: title,
                                subtitle: subtitle.flatMap { $0.isEmpty ? nil : $0 }, cover: cover,
                                ownerName: author_name ?? "", ownerMID: author_mid?.value ?? 0,
                                ownerFace: BiliFormat.imageURL(author_face), badge: badge.flatMap { $0.isEmpty ? nil : $0 },
                                device: HistoryDevice(dt: h.dt?.value), viewedAt: viewedAt,
                                progress: isVideoLike ? progress?.value : nil, durationSeconds: isVideoLike ? duration?.value : nil,
                                card: card)
        }

        var business: String { history?.business ?? "" }
    }
    let cursor: Cursor?
    let list: LossyArray<Item>?

    func page(keeping filter: HistoryFilter) -> HistoryEntryPage {
        let items = list?.elements ?? []
        let entries = items.filter { filter.keeps(business: $0.business) }.compactMap(\.entry)
        let next = cursor.flatMap { c -> HistoryEntryCursor? in
            guard let max = c.max?.value, max > 0, let viewAt = c.view_at?.value, !items.isEmpty else { return nil }
            return HistoryEntryCursor(max: max, viewAt: viewAt, business: c.business ?? "")
        }
        return HistoryEntryPage(entries: entries, next: next)
    }
}

extension BiliClient {
    /// Watch history, newest first. `.video` and `.bangumi` are filtered from the same server list,
    /// so up to five server pages are read to find entries of that kind before giving up on a page.
    public func historyEntries(_ filter: HistoryFilter = .all, after cursor: HistoryEntryCursor? = nil,
                               pageSize: Int = 30) async throws -> HistoryEntryPage {
        var cursor = cursor
        for _ in 0..<5 {
            let page = try await get(HistoryCursorDTO.self, "https://api.bilibili.com/x/web-interface/history/cursor", query: [
                "type": filter.type, "ps": String(pageSize), "max": String(cursor?.max ?? 0),
                "view_at": String(cursor?.viewAt ?? 0), "business": cursor?.business ?? "",
            ]).page(keeping: filter)
            if !page.entries.isEmpty || page.next == nil { return page }
            cursor = page.next
        }
        return HistoryEntryPage(entries: [], next: cursor)
    }

    public func deleteHistory(_ entry: HistoryEntry) async throws {
        try await postAction("https://api.bilibili.com/x/v2/history/delete", form: ["kid": entry.id])
    }

    /// Clears the whole history.
    public func clearHistory() async throws {
        try await postAction("https://api.bilibili.com/x/v2/history/clear", form: ["business": ""])
    }

    /// Whether recording of new history is paused (历史记录 → 暂停记录).
    public func isHistoryPaused() async throws -> Bool {
        try await get(FlexBool.self, "https://api.bilibili.com/x/v2/history/shadow").value
    }

    public func setHistoryPaused(_ paused: Bool) async throws {
        try await postAction("https://api.bilibili.com/x/v2/history/shadow/set", form: ["switch": paused ? "true" : "false"])
    }
}

// MARK: - Watch later

extension BiliClient {
    public func removeFromWatchLater(aid: Int) async throws {
        try await postAction("https://api.bilibili.com/x/v2/history/toview/del", form: ["aid": String(aid)])
    }

    /// Removes the videos already watched to the end.
    public func removeWatchedFromWatchLater() async throws {
        try await postAction("https://api.bilibili.com/x/v2/history/toview/clear", form: ["clean_type": "2"])
    }

    /// Empties the list.
    public func clearWatchLater() async throws {
        try await postAction("https://api.bilibili.com/x/v2/history/toview/clear", form: ["clean_type": "0"])
    }
}

// MARK: - Favourites

/// A favourite folder (own or subscribed) or a subscribed 合集, as shown in the library grid.
public struct FavFolderCard: Sendable, Hashable, Identifiable {
    public var id: Int { folder.id }
    public let folder: FavFolder
    public let cover: URL?
    public let ownerName: String
    public let ownerMID: Int
    public let isPrivate: Bool
    /// Set for a subscribed 合集: list its videos with `collectionVideos(_:)`. Folders use `favFolderVideos`.
    public let collection: UploaderCollection?

    public init(folder: FavFolder, cover: URL?, ownerName: String, ownerMID: Int, isPrivate: Bool = false,
                collection: UploaderCollection? = nil) {
        self.folder = folder; self.cover = cover; self.ownerName = ownerName; self.ownerMID = ownerMID
        self.isPrivate = isPrivate; self.collection = collection
    }
}

public struct FavFolderPage: Sendable {
    public let folders: [FavFolderCard]
    public let nextPage: Int?

    public init(folders: [FavFolderCard], nextPage: Int?) { self.folders = folders; self.nextPage = nextPage }
}

public enum FavOrder: Sendable, Hashable, CaseIterable {
    case recentlyAdded, mostPlayed, newest

    public var title: String {
        switch self {
        case .recentlyAdded: "最近收藏"
        case .mostPlayed: "最多播放"
        case .newest: "最近投稿"
        }
    }

    var param: String {
        switch self {
        case .recentlyAdded: "mtime"
        case .mostPlayed: "view"
        case .newest: "pubtime"
        }
    }
}

struct FavFolderListDTO: Decodable {
    struct Folder: Decodable {
        struct Upper: Decodable { let mid: FlexInt?; let name: String? }
        let id: FlexInt?
        let title: String?
        let cover: String?
        let media_count: FlexInt?
        let attr: FlexInt?
        let mid: FlexInt?
        let upper: Upper?
        let intro: String?
        /// Subscriptions only: 11 folder, 21 合集.
        let type: FlexInt?

        var card: FavFolderCard? {
            guard let id = id?.value, let title else { return nil }
            let ownerMID = upper?.mid?.value ?? mid?.value ?? 0
            let cover = BiliFormat.imageURL(cover)
            let count = media_count?.value ?? 0
            let collection = type?.value == 21
                ? UploaderCollection(kind: .season, collectionID: id, ownerMID: ownerMID, title: title, cover: cover, count: count, intro: intro ?? "")
                : nil
            return FavFolderCard(folder: FavFolder(id: id, title: title, mediaCount: count), cover: cover,
                                 ownerName: upper?.name ?? "", ownerMID: ownerMID, isPrivate: (attr?.value ?? 0) & 1 == 1,
                                 collection: collection)
        }
    }
    let list: LossyArray<Folder>?
    let has_more: FlexBool?

    func page(requested pn: Int) -> FavFolderPage {
        let folders = (list?.elements ?? []).compactMap(\.card)
        return FavFolderPage(folders: folders, nextPage: (has_more?.value ?? false) && !folders.isEmpty ? pn + 1 : nil)
    }
}

extension BiliClient {
    /// Folders `mid` created, with covers. Other people's private folders are left out by the server.
    public func createdFavFolders(mid: Int, page: Int = 1, pageSize: Int = 20) async throws -> FavFolderPage {
        try await get(FavFolderListDTO.self, "https://api.bilibili.com/x/v3/fav/folder/created/list", query: [
            "up_mid": String(mid), "pn": String(page), "ps": String(pageSize),
        ]).page(requested: page)
    }

    /// Folders and 合集 `mid` subscribed to.
    public func subscribedFavFolders(mid: Int, page: Int = 1, pageSize: Int = 20) async throws -> FavFolderPage {
        try await get(FavFolderListDTO.self, "https://api.bilibili.com/x/v3/fav/folder/collected/list", query: [
            "up_mid": String(mid), "pn": String(page), "ps": String(pageSize), "platform": "web",
        ]).page(requested: page)
    }

    /// The videos of a folder, sorted and optionally filtered by a keyword.
    public func favFolderVideos(folderID: Int, order: FavOrder = .recentlyAdded, keyword: String = "",
                                page: Int = 1, pageSize: Int = 20) async throws -> SpacePage {
        try await get(FavResourceList.self, "https://api.bilibili.com/x/v3/fav/resource/list", query: [
            "media_id": String(folderID), "pn": String(page), "ps": String(pageSize), "keyword": keyword,
            "order": order.param, "type": "0", "tid": "0", "platform": "web",
        ]).page(requested: page)
    }
}

// MARK: - Followings

public struct FollowedUser: Sendable, Hashable, Identifiable {
    public var id: Int { mid }
    public let mid: Int
    public let name: String
    public let face: URL?
    public let sign: String
    /// 认证 text, if any.
    public let verification: String?
    public let followedAt: Date?

    public init(mid: Int, name: String, face: URL?, sign: String, verification: String? = nil, followedAt: Date? = nil) {
        self.mid = mid; self.name = name; self.face = face; self.sign = sign; self.verification = verification
        self.followedAt = followedAt
    }
}

public struct FollowingPage: Sendable {
    public let users: [FollowedUser]
    public let total: Int
    public let nextPage: Int?

    public init(users: [FollowedUser], total: Int, nextPage: Int?) { self.users = users; self.total = total; self.nextPage = nextPage }
}

struct FollowingsDTO: Decodable {
    struct User: Decodable {
        struct Verify: Decodable { let desc: String? }
        let mid: FlexInt?
        let uname: String?
        let face: String?
        let sign: String?
        let official_verify: Verify?
        let mtime: FlexInt?
    }
    let list: LossyArray<User>?
    let total: FlexInt?

    func page(requested pn: Int, pageSize: Int) -> FollowingPage {
        let users: [FollowedUser] = (list?.elements ?? []).compactMap { u in
            guard let mid = u.mid?.value else { return nil }
            return FollowedUser(mid: mid, name: u.uname ?? "", face: BiliFormat.imageURL(u.face), sign: u.sign ?? "",
                                verification: u.official_verify?.desc.flatMap { $0.isEmpty ? nil : $0 },
                                followedAt: u.mtime?.value.map { Date(timeIntervalSince1970: TimeInterval($0)) })
        }
        let total = total?.value ?? users.count
        return FollowingPage(users: users, total: total, nextPage: !users.isEmpty && pn * pageSize < total ? pn + 1 : nil)
    }
}

extension BiliClient {
    /// Who `mid` follows, most recent first.
    public func followings(mid: Int, page: Int = 1, pageSize: Int = 50) async throws -> FollowingPage {
        try await get(FollowingsDTO.self, "https://api.bilibili.com/x/relation/followings", query: [
            "vmid": String(mid), "pn": String(page), "ps": String(pageSize), "order": "desc",
            "gaia_source": "main_web", "web_location": "333.1387",
        ]).page(requested: page, pageSize: pageSize)
    }
}

// MARK: - Recommendation feedback

public enum NotInterestedReason: Sendable, Hashable, CaseIterable {
    case content
    case uploader

    public var title: String {
        switch self {
        case .content: "内容不感兴趣"
        case .uploader: "不想看此UP主"
        }
    }

    var id: String {
        switch self {
        case .content: "1"
        case .uploader: "4"
        }
    }
}

extension BiliClient {
    /// 不感兴趣 on a home-feed video, as the web home page sends it. `trackID` is the feed item's `track_id`.
    public func markNotInterested(aid: Int, ownerMID: Int, trackID: String? = nil, reason: NotInterestedReason = .content) async throws {
        try await postAction("https://api.bilibili.com/x/web-interface/feedback/dislike",
                             form: Self.dislikeForm(aid: aid, ownerMID: ownerMID, trackID: trackID, reason: reason))
    }

    /// Takes a `markNotInterested` back.
    public func undoNotInterested(aid: Int, ownerMID: Int, trackID: String? = nil, reason: NotInterestedReason = .content) async throws {
        try await postAction("https://api.bilibili.com/x/web-interface/feedback/dislike/cancel",
                             form: Self.dislikeForm(aid: aid, ownerMID: ownerMID, trackID: trackID, reason: reason))
    }

    static func dislikeForm(aid: Int, ownerMID: Int, trackID: String?, reason: NotInterestedReason) -> [String: String] {
        ["app_id": "100", "platform": "5", "from_spmid": "", "spmid": "333.1007.0.0", "goto": "av", "id": String(aid),
         "mid": String(ownerMID), "track_id": trackID ?? "", "feedback_page": "1", "reason_id": reason.id]
    }
}
