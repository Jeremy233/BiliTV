import Foundation
import BiliKit

/// Offline stand-in for `-useMocks`: actions succeed, lists come from MockBrowseService.
actor MockInteractService: InteractService {
    private var state = VideoRelation()

    func relation(bvid: String) async throws -> VideoRelation { state }
    func setLike(bvid: String, _ on: Bool) async throws { state.like = on }
    func addCoins(aid: Int, bvid: String, count: Int) async throws { state.coin += count }
    func setFollow(mid: Int, _ on: Bool) async throws { state.attention = on }
    func favFolders(aid: Int?) async throws -> [FavFolder] {
        [FavFolder(id: 1, title: "默认收藏夹", mediaCount: 12, favState: state.favorite ? 1 : 0),
         FavFolder(id: 2, title: "4K 杜比视界", mediaCount: 3, favState: 0)]
    }
    func setFavourite(aid: Int, add: [Int], remove: [Int]) async throws { state.favorite = !add.isEmpty }
    func addToWatchLater(bvid: String) async throws {}
    func watchLater() async throws -> [VideoCard] { MockBrowseService.cards("WatchLater") }
    func folderContents(id: Int, page: Int) async throws -> SpacePage { SpacePage(cards: MockBrowseService.cards("Fav\(id)-"), nextPage: nil) }
    func reportProgress(aid: Int, cid: Int, seconds: Int) async throws {}
    func comments(aid: Int, page: Int) async throws -> CommentPage { CommentPage(comments: [], total: 0, nextPage: nil) }
    func uploader(mid: Int) async throws -> UploaderCard {
        let up = MockCatalog.uploaders.first { $0.mid == mid } ?? MockCatalog.uploaders[0]
        return UploaderCard(mid: mid, name: up.name, face: up.face, sign: "这是一段演示用的签名。", fans: up.fans, archiveCount: 12, following: state.attention)
    }
    func uploaderVideos(mid: Int, page: Int) async throws -> SpacePage { SpacePage(cards: MockBrowseService.cards("Up\(mid)-"), nextPage: nil) }
    func followedMIDs() async throws -> Set<Int> { [103, 108] }
    func shortLink(_ url: String) async throws -> String { url }
    func subtitleTracks(aid: Int, cid: Int) async throws -> [SubtitleTrack] { [] }
    func subtitleLines(_ track: SubtitleTrack) async throws -> [SubtitleLine] { [] }

    private var isLoggedIn: Bool { !LaunchOptions.flag("-loggedOut") }

    func videoComments(aid: Int, sort: CommentSort, after cursor: CommentCursor?) async throws -> CommentFeed {
        try await MockState.gate()
        return MockState.isEmpty ? CommentFeed(pinned: [], comments: [], total: 0, next: nil)
            : MockCatalog.playerComments(aid: aid, sort: sort, loggedIn: isLoggedIn)
    }

    func commentReplies(aid: Int, root: Int, page: Int) async throws -> CommentReplyPage {
        try await MockState.gate()
        return MockCatalog.playerReplies(root: root, page: page)
    }

    func aiSummary(bvid: String, cid: Int, uploaderMID: Int) async throws -> AISummary? {
        guard isLoggedIn else { throw BiliError.api(code: -101, message: "账号未登录") }
        try await MockState.gate()
        return MockCatalog.playerAISummary(bvid: bvid)
    }

    func triple(bvid: String) async throws {
        state.like = true
        state.coin = max(state.coin, 1)
        state.favorite = true
    }

    func setSeasonFollow(seasonID: Int, _ on: Bool) async throws {}
    func reportEpisodeProgress(_ progress: PlayerEpisodeProgress) async throws {}
    func captions(_ track: PlayerSubtitleOption) async throws -> [PlayerCaptionLine] { MockCatalog.playerCaptions(track) }
    func danmakuBlocklist() async throws -> DanmakuBlocklist { DanmakuBlocklist(keywords: ["封面骗我"], patterns: ["^哈{4,}$"]) }
}
