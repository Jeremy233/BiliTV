import Foundation
import Observation
import BiliKit

/// How many items 动态 has gained since the user last opened it: the number for the sidebar badge
/// of 动态 (SPEC 4). The shell has no badge hook yet; `RootView` connects it like this:
///
///     item(.following) { FollowingScreen() }
///         .badge(FollowingBadge.shared.count)
///     …
///     .task(id: account.isLoggedIn) { await FollowingBadge.shared.track(services, signedIn: account.isLoggedIn) }
///
/// `track` asks the server now and then every five minutes until its task is cancelled. Opening
/// 动态 resets the count (`FollowingScreen` calls `markSeen` with the feed's first page). Where the
/// user stopped reading is kept across launches.
@MainActor @Observable
final class FollowingBadge {
    static let shared = FollowingBadge()

    /// 0 when there is nothing new, or while signed out.
    private(set) var count = 0

    @ObservationIgnored private var baseline = UserDefaults.standard.string(forKey: FollowingBadge.key)

    /// Mock runs keep their own baseline, so they never feed a fictional one to the real service.
    private static var key: String { LaunchOptions.useMocks ? "following.updateBaseline.mock" : "following.updateBaseline" }

    /// Keeps `count` current while signed in. Returns when cancelled, or at once when signed out.
    func track(_ services: AppServices, signedIn: Bool) async {
        guard signedIn else { count = 0; return }
        while !Task.isCancelled {
            await refresh(services)
            try? await Task.sleep(for: .seconds(300))
        }
    }

    func refresh(_ services: AppServices) async {
        do {
            if let baseline {
                count = try await services.following.newItemCount(since: baseline)
            } else if let first = try await services.following.feed(.all, offset: nil).updateBaseline {
                // The first run starts counting from what is newest now.
                markSeen(first)
            }
        } catch {
            // Keep the last count; the next round asks again.
        }
    }

    /// The user has seen the feed up to `baseline`, a first page's `updateBaseline`.
    func markSeen(_ baseline: String) {
        self.baseline = baseline
        UserDefaults.standard.set(baseline, forKey: Self.key)
        count = 0
    }
}
