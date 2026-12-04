import Foundation

/// `x/web-interface/view` – used to resolve a bvid into cids, and for the detail page / player
/// (title, description, parts and the UGC 合集 the video belongs to).
public struct VideoView: Decodable, Sendable {
    public struct Page: Decodable, Sendable {
        public struct Dimension: Decodable, Sendable {
            public let width: Int
            public let height: Int
            public let rotate: Int?
        }
        public let cid: Int
        public let page: Int
        public let part: String
        public let duration: Int
        public let dimension: Dimension?
    }

    public struct Owner: Decodable, Sendable {
        public let mid: Int
        public let name: String
        public let face: String?
    }

    public struct Stat: Decodable, Sendable {
        public let view: Int?
        public let danmaku: Int?
        public let like: Int?
        public let coin: Int?
        public let favorite: Int?
    }

    public let bvid: String
    public let aid: Int
    /// cid of the first page.
    public let cid: Int
    public let title: String
    /// Total seconds over all pages.
    public let duration: Int
    public let pic: String?
    public let owner: Owner?
    public let pages: [Page]?
    public let desc: String?
    /// Seconds since epoch.
    public let pubdate: Int?
    public let stat: Stat?
    /// The uploader's 合集 this video is in, if any.
    public let ugcSeason: UGCSeason?

    enum CodingKeys: String, CodingKey {
        case bvid, aid, cid, title, duration, pic, owner, pages, desc, pubdate, stat
        case ugcSeason = "ugc_season"
    }
}

/// A UGC 合集 (`ugc_season` of `x/web-interface/view`): sections → episodes, each episode a video.
public struct UGCSeason: Decodable, Sendable {
    public struct Section: Decodable, Sendable {
        public let id: Int
        public let title: String?
        public let episodes: [Episode]?
    }

    public struct Episode: Decodable, Sendable, Identifiable {
        public struct Arc: Decodable, Sendable {
            public struct Author: Decodable, Sendable { public let mid: Int?; public let name: String? }
            public struct Stat: Decodable, Sendable { public let view: Int? }
            public let pic: String?
            public let duration: Int?
            public let pubdate: Int?
            public let author: Author?
            public let stat: Stat?
        }
        public let id: Int
        public let aid: Int
        public let cid: Int
        public let bvid: String
        public let title: String
        public let arc: Arc?
        /// Parts of a multi-part episode.
        public let pages: [VideoView.Page]?

        public var card: VideoCard {
            let d = arc?.duration
            return VideoCard(bvid: bvid, title: title, cover: BiliFormat.imageURL(arc?.pic),
                             ownerName: arc?.author?.name ?? "", ownerMID: arc?.author?.mid ?? 0,
                             durationText: d.map(BiliFormat.duration), durationSeconds: d,
                             viewsText: arc?.stat?.view.map(BiliFormat.count),
                             published: arc?.pubdate.map { Date(timeIntervalSince1970: TimeInterval($0)) })
        }
    }

    public let id: Int
    public let title: String
    public let cover: String?
    public let sections: [Section]?
    /// Total episodes over all sections.
    public let epCount: Int?

    enum CodingKeys: String, CodingKey {
        case id, title, cover, sections
        case epCount = "ep_count"
    }

    /// All episodes in order, sections flattened.
    public var episodes: [Episode] { (sections ?? []).flatMap { $0.episodes ?? [] } }
}

extension BiliClient {
    public func view(bvid: String) async throws -> VideoView {
        // Without a buvid3 cookie (not logged in) the endpoint answers with an HTML error page.
        try? await ensureBuvid()
        return try await get(VideoView.self, "https://api.bilibili.com/x/web-interface/view", query: ["bvid": bvid])
    }
}
