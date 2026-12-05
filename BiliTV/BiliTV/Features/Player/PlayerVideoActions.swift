import SwiftUI
import Observation
import BiliKit

/// Like, coin, favourite, watch later, follow and 一键三连 for one video, with the account's state
/// for it. Shared by the player's 简介 tab and the detail page. Every action that needs an account
/// asks for the login instead when nobody is signed in; results are confirmed with a toast.
@MainActor @Observable
final class PlayerVideoActions {
    private(set) var bvid: String
    private(set) var aid: Int?
    private(set) var relation = VideoRelation()
    /// The like count shown on the button, adjusted by the user's own like.
    private(set) var likes: Int?
    private(set) var uploaderMID: Int?
    private(set) var uploaderName = ""

    @ObservationIgnored private let services: AppServices
    @ObservationIgnored private let account: AccountStore
    @ObservationIgnored private let follows: FollowStore
    /// Opens the QR login where the actions live (the player has no access to the app's own cover).
    @ObservationIgnored var requireLogin: () -> Void

    init(bvid: String, services: AppServices, account: AccountStore, follows: FollowStore, requireLogin: @escaping () -> Void) {
        self.bvid = bvid
        self.services = services
        self.account = account
        self.follows = follows
        self.requireLogin = requireLogin
    }

    /// Points the actions at another video and reads the account's state for it.
    func load(bvid: String, aid: Int?, likes: Int?, uploader: VideoOwner?) async {
        if bvid != self.bvid { relation = VideoRelation() }
        self.bvid = bvid
        self.aid = aid
        self.likes = likes
        uploaderMID = uploader?.mid
        uploaderName = uploader?.name ?? ""
        if let uploader, uploader.isFollowing { relation.attention = true }
        guard account.isLoggedIn, let r = try? await services.interact.relation(bvid: bvid), self.bvid == bvid else { return }
        relation = r
    }

    var isFollowingUploader: Bool {
        guard let mid = uploaderMID else { return false }
        return relation.attention || follows.isFollowed(mid)
    }

    func toggleLike() {
        let on = !relation.like
        run(on ? "已点赞" : "已取消点赞", systemImage: on ? "hand.thumbsup.fill" : "hand.thumbsup") { [bvid, services] in
            try await services.interact.setLike(bvid: bvid, on)
        } then: { [self] in
            relation.like = on
            likes = likes.map { $0 + (on ? 1 : -1) }
        }
    }

    func coin(_ count: Int) {
        run("已投 \(count) 个硬币", systemImage: "bitcoinsign.circle.fill") { [bvid, aid, services] in
            guard let aid else { throw BiliError.invalidResponse }
            try await services.interact.addCoins(aid: aid, bvid: bvid, count: count)
        } then: { [self] in
            relation.coin += count
            // The coins left, for the next time 投币 asks.
            Task { await account.refresh() }
        }
    }

    /// How many more coins this video can take from the account (at most two in all).
    var coinsLeft: Int { max(0, 2 - relation.coin) }

    func triple() {
        run("三连成功", systemImage: "sparkles") { [bvid, services] in
            try await services.interact.triple(bvid: bvid)
        } then: { [self] in
            if !relation.like { likes = likes.map { $0 + 1 } }
            relation.like = true
            relation.coin = max(relation.coin, 1)
            relation.favorite = true
        }
    }

    func addToWatchLater() {
        run("已加入稍后再看", systemImage: "text.badge.plus") { [bvid, services] in
            try await services.interact.addToWatchLater(bvid: bvid)
        }
    }

    func toggleFollow() {
        guard let mid = uploaderMID, mid > 0 else { return }
        let on = !isFollowingUploader
        run(on ? "已关注 \(uploaderName)" : "已取消关注", systemImage: on ? "person.crop.circle.badge.checkmark" : "person.crop.circle") { [services] in
            try await services.interact.setFollow(mid: mid, on)
        } then: { [self] in
            relation.attention = on
            follows.set(mid, followed: on)
        }
    }

    /// After the folder picker saved: whether the video is in any folder now.
    func favouriteChanged(_ isFavourite: Bool) {
        relation.favorite = isFavourite
        ToastCenter.shared.show(isFavourite ? "已收藏" : "已取消收藏", systemImage: isFavourite ? "star.fill" : "star")
    }

    /// Runs `action` when someone is signed in, and asks for the login otherwise: for a step that
    /// comes before an action, such as the coin dialog or the unfollow confirmation (the detail page).
    func guarded(_ action: () -> Void) {
        guard account.isLoggedIn else { requireLogin(); return }
        action()
    }

    private func run(_ success: String, systemImage: String, _ operation: @escaping () async throws -> Void,
                     then: @escaping () -> Void = {}) {
        guard account.isLoggedIn else { requireLogin(); return }
        Task {
            do {
                try await operation()
                then()
                ToastCenter.shared.show(success, systemImage: systemImage)
            } catch let error as BiliError where error.isNotLoggedIn {
                requireLogin()
            } catch {
                ToastCenter.shared.show(actionErrorText(error), systemImage: "exclamationmark.triangle")
            }
        }
    }
}
