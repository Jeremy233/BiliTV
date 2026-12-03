import SwiftUI
import BiliKit

/// A whole screen that is one paged grid of videos: a title, then lockups, with loading, empty,
/// error and login states. Enough for simple lists (a favourites folder, an uploader's videos);
/// richer screens compose `Shelf` and `LockupGrid` themselves.
///
///     VideoFeedScreen(title: "稍后再看") { services in
///         { _ in (try await services.interact.watchLater(), nil) }
///     }
struct VideoFeedScreen<Header: View>: View {
    let title: String
    /// Text after the uploader's name; defaults to the play count.
    var meta: (VideoCard) -> String? = { _ in nil }
    /// Extra long-press items for a card.
    var extraActions: (VideoCard) -> [MenuAction] = { _ in [] }
    let makeLoader: (AppServices) -> FeedModel.Loader
    @ViewBuilder var header: () -> Header

    @Environment(\.services) private var services
    @Environment(PlayerCoordinator.self) private var player
    @Environment(FollowStore.self) private var follows
    @State private var model: FeedModel?

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 36) {
                header()
                Text(title).font(.title3).bold()
                content
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .padding(.vertical, Theme.Metrics.safeV)
        }
        .ambientBackground(intensity: 0.35)
        // ⏯ refreshes, as in the rest of the app.
        .onPlayPauseCommand { Task { await model?.reload() } }
        .task {
            if model == nil { model = FeedModel(loader: makeLoader(services)) }
            await model?.loadIfNeeded()
        }
    }

    @ViewBuilder private var content: some View {
        if let model {
            if model.cards.isEmpty {
                switch model.phase {
                case .idle, .loading: GridSkeleton()
                case .needsLogin: LoginRequiredView()
                case .failed(let message): ErrorStateView(message: message) { Task { await model.reload() } }
                case .loaded: EmptyStateView(title: "这里还没有内容")
                }
            } else {
                LockupGrid(items: model.cards) { card in
                    VideoLockup(model: LockupModel(card, meta: meta(card), isFollowed: follows.isFollowed(card.ownerMID))) {
                        player.play(.video(card))
                    }
                    .videoContextMenu(card, extra: extraActions(card))
                    .onAppear { Task { await model.loadMore(after: card) } }
                }
                if model.isLoadingMore { ProgressView().frame(maxWidth: .infinity).padding(40) }
            }
        } else {
            GridSkeleton()
        }
    }
}

extension VideoFeedScreen where Header == EmptyView {
    init(title: String, meta: @escaping (VideoCard) -> String? = { _ in nil },
         extraActions: @escaping (VideoCard) -> [MenuAction] = { _ in [] },
         makeLoader: @escaping (AppServices) -> FeedModel.Loader) {
        self.init(title: title, meta: meta, extraActions: extraActions, makeLoader: makeLoader, header: { EmptyView() })
    }
}
