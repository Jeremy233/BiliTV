import SwiftUI
import BiliKit

/// 首页. A simple first version built from the shared components: a "继续观看" shelf from the
/// watch history and the recommendation grid. The home agent replaces it with the full design
/// (stage with the continue-watching deck, more shelves).
struct HomeScreen: View {
    @Environment(\.services) private var services
    @Environment(PlayerCoordinator.self) private var player
    @Environment(FollowStore.self) private var follows
    @Environment(AccountStore.self) private var account
    @State private var history: [VideoCard] = []
    @State private var feed: FeedModel?

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                if !history.isEmpty {
                    Shelf("继续观看", name: "continue", items: history) { card in
                        VideoLockup(model: LockupModel(card, meta: resumeText(card))) { player.play(.video(card)) }
                            .videoContextMenu(card)
                    }
                }
                VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
                    SectionHeader(title: "为你推荐", note: "按播放键换一批")
                    recommendations
                }
                .padding(.horizontal, Theme.Metrics.safeH)
            }
            .padding(.vertical, Theme.Metrics.safeV)
        }
        .ambientBackground()
        .screenID("home")
        .onPlayPauseCommand { Task { await feed?.reload() } }
        .task {
            if feed == nil {
                let browse = services.browse
                feed = FeedModel { token in
                    let index = token?.index ?? 1
                    return (try await browse.recommended(index: index), .index(index + 1))
                }
            }
            await feed?.loadIfNeeded()
        }
        .task(id: account.isLoggedIn) {
            history = (try? await services.browse.history(after: nil).cards.filter { ($0.progress ?? 0) > 0 }.prefix(12).map { $0 }) ?? []
        }
    }

    @ViewBuilder private var recommendations: some View {
        if let feed, !feed.cards.isEmpty {
            LockupGrid(items: feed.cards) { card in
                VideoLockup(model: LockupModel(card, isFollowed: follows.isFollowed(card.ownerMID))) { player.play(.video(card)) }
                    .videoContextMenu(card)
                    .onAppear { Task { await feed.loadMore(after: card) } }
            }
        } else if case .failed(let message) = feed?.phase {
            ErrorStateView(message: message) { Task { await feed?.reload() } }
        } else {
            GridSkeleton()
        }
    }

    private func resumeText(_ card: VideoCard) -> String? {
        guard let progress = card.progress, progress > 0 else { return nil }
        return "看到 \(BiliFormat.duration(progress))"
    }
}
