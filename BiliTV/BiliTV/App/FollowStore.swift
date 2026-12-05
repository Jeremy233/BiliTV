import SwiftUI
import Observation

/// Who the user follows, for the 已关注 badge on video cards. Loaded once in the background
/// (a large follow list takes a few seconds) and kept in sync with follow / unfollow in the app.
@MainActor @Observable
final class FollowStore {
    private(set) var mids = Set<Int>()
    private var loading = false
    private var loaded = false

    func isFollowed(_ mid: Int) -> Bool { mid > 0 && mids.contains(mid) }

    /// Safe to call repeatedly; retries until a load succeeds (e.g. after logging in).
    func loadIfNeeded(_ services: AppServices) async {
        guard !loaded, !loading else { return }
        loading = true
        defer { loading = false }
        if let m = try? await services.interact.followedMIDs() {
            mids = m
            loaded = true
        }
    }

    func set(_ mid: Int, followed: Bool) {
        if followed { mids.insert(mid) } else { mids.remove(mid) }
    }

    func reset() { mids = []; loaded = false }
}
