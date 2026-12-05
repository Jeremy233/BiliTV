import SwiftUI
import Observation
import BiliKit

/// 关注列表 (SPEC 6.11): everyone the user follows, newest first, six avatars to a row with the
/// name and one line of signature; more load near the end. Select opens the uploader. Opened from
/// 动态's control bar and from the account part of 设置.
struct FollowingListScreen: View {
    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(Navigator.self) private var navigator: Navigator?
    @State private var model: FollowingListModel?

    /// Avatars in the six-column grid: the lockup is 26pt wider, inside a 260pt column.
    static let avatarSize: CGFloat = 180

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: DiscoverLayout.belowControlBar) {
                ControlBar(leading: {
                    DiscoverPageTitle(title: "关注列表", note: model?.total.map { "共 \($0) 位" })
                })
                if let mid = account.profile?.mid, let model, model.mid == mid {
                    DiscoverListState(list: model.users, emptyTitle: "还没有关注任何人",
                                      emptyMessage: "在 UP 主的主页里关注后，就会出现在这里。",
                                      loginMessage: Self.loginMessage, skeleton: .avatars, holdsFocusWhileLoading: true) {
                        grid(model.users)
                    }
                } else if account.isLoggedIn {
                    DiscoverLoadingGrid(shape: .avatars, holdsFocus: true).padding(.horizontal, Theme.Metrics.safeH)
                } else {
                    DiscoverStateFrame { LoginRequiredView(message: Self.loginMessage) }
                }
            }
            .padding(.bottom, Theme.Metrics.safeV)
        }
        .ambientBackground(intensity: 0.3)
        .screenID("followingList")
        .task(id: account.profile?.mid) {
            guard let mid = account.profile?.mid else { model = nil; return }
            if model?.mid != mid { model = FollowingListModel(mid: mid, services: services) }
            await model?.users.loadIfNeeded()
        }
    }

    private static let loginMessage = "登录后，这里会列出你关注的所有 UP 主。"

    private func grid(_ users: DiscoverPagedList<FollowedUser, Int>) -> some View {
        LockupGrid(items: users.items, columns: 6, onNearEnd: { Task { await users.loadMore() } },
                   prefetch: { Self.avatarURL($0) }, prefetchPixels: 320) { user in
            AvatarLockup(model: AvatarModel(id: String(user.mid), name: user.name, avatarURL: Self.avatarURL(user),
                                            subtitle: user.sign.trimmingCharacters(in: .whitespacesAndNewlines).discoverNonEmpty),
                         size: Self.avatarSize) {
                navigator?.push(.uploader(mid: user.mid, name: user.name))
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
    }

    /// What `AvatarLockup` shows, at the size it decodes to.
    private static func avatarURL(_ user: FollowedUser) -> URL? { discoverSizedImage(user.face, 320, 320) }
}

/// One account's following list, with the total the server reports.
@MainActor @Observable
final class FollowingListModel {
    let mid: Int
    private(set) var total: Int?
    @ObservationIgnored private let services: AppServices

    init(mid: Int, services: AppServices) {
        self.mid = mid
        self.services = services
    }

    @ObservationIgnored lazy var users = DiscoverPagedList<FollowedUser, Int> { [weak self, services, mid] page in
        let result = try await services.following.followings(mid: mid, page: page ?? 1)
        self?.total = result.total
        return (result.users, result.nextPage)
    }
}
