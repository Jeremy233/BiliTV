import Foundation

/// `x/web-interface/view` – used to resolve a bvid into cids.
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
}

extension BiliClient {
    public func view(bvid: String) async throws -> VideoView {
        try await get(VideoView.self, "https://api.bilibili.com/x/web-interface/view", query: ["bvid": bvid])
    }
}
