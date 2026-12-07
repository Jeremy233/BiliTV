import Foundation

/// `x/web-interface/view` – resolves a bvid into its aid and the cids of its parts. The detail
/// page reads the richer `x/web-interface/wbi/view/detail` instead (see `VideoDetail.swift`).
public struct VideoView: Decodable, Sendable {
    public struct Page: Decodable, Sendable {
        public let cid: Int
        /// 1-based part number.
        public let page: Int
    }

    public let bvid: String
    public let aid: Int
    /// cid of the first page.
    public let cid: Int
    public let title: String
    public let pages: [Page]?
}

extension BiliClient {
    public func view(bvid: String) async throws -> VideoView {
        // Without a buvid3 cookie (not logged in) the endpoint answers with an HTML error page.
        try? await ensureBuvid()
        return try await get(VideoView.self, "https://api.bilibili.com/x/web-interface/view", query: ["bvid": bvid])
    }
}
