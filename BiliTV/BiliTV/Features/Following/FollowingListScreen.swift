import SwiftUI
import Observation
import BiliKit

/// 关注列表 (SPEC 6.11): everyone the user follows, newest first, six avatars to a row with the
/// name and one line of signature; more load near the end. Select opens the uploader. Opened from
/// 动态's top-right button and from the account part of 设置.
struct FollowingListScreen: View {
    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(Navigator.self) private var navigator: Navigator?
    @State private var model: FollowingListModel?
    @State private var scrolled = false

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 44) {
                DiscoverScreenTitle(title: "关注列表", note: model?.total.map { "共 \($0) 位" })
                if let mid = account.profile?.mid, let model, model.mid == mid {
                    DiscoverListState(list: model.users, emptyTitle: "还没有关注任何人",
                                  emptyMessage: "在 UP 主的主页里关注后，就会出现在这里。",
                                  loginMessage: Self.loginMessage, skeleton: .avatars, holdsFocusWhileLoading: true) {
                        grid(model.users)
                    }
                } else if account.isLoggedIn {
                    DiscoverLoadingGrid(shape: .avatars, holdsFocus: true).padding(.horizontal, Theme.Metrics.safeH)
                } else {
                    LoginRequiredView(message: Self.loginMessage).padding(.horizontal, Theme.Metrics.safeH)
                }
            }
            .padding(.vertical, Theme.Metrics.safeV)
            .discoverTracksScroll($scrolled)
        }
        .discoverTopEdgeShade(scrolled)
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
        LockupGrid(items: users.items, columns: 6, onNearEnd: { Task { await users.loadMore() } }) { user in
            AvatarLockup(model: AvatarModel(id: String(user.mid), name: user.name, avatarURL: discoverSizedImage(user.face, 300, 300),
                                            subtitle: user.sign.trimmingCharacters(in: .whitespacesAndNewlines).discoverNonEmpty),
                         size: 160) {
                navigator?.push(.uploader(mid: user.mid, name: user.name))
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
    }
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
