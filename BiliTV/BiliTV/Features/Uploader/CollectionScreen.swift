import SwiftUI
import BiliKit

/// The videos of one 合集 (in episode order) or 系列 (newest first): the title, "播放全部", which
/// hands the list to the player as a queue, and a numbered grid.
struct CollectionScreen: View {
    let mid: Int
    let id: Int
    let title: String
    let isSeries: Bool

    @Environment(\.services) private var services
    @Environment(PlayerCoordinator.self) private var player
    @Environment(AmbientLight.self) private var ambient
    @Environment(\.dismiss) private var dismiss
    @State private var videos: SearchPagedList<VideoCard, Int>?
    /// The name and size, looked up when the caller did not know the name (a launch argument).
    @State private var found: UploaderCollection?
    @FocusState private var isPlayAllFocused: Bool

    private var collection: UploaderCollection {
        UploaderCollection(kind: isSeries ? .series : .season, collectionID: id, ownerMID: mid, title: title, cover: nil,
                           count: 0, intro: "")
    }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 56) {
                header
                if let videos { grid(videos) }
            }
            .padding(.top, 50)
            .padding(.bottom, Theme.Metrics.safeV)
        }
        .ambientBackground(intensity: 0.34)
        .defaultFocus($isPlayAllFocused, true)
        .screenID("collection")
        .task {
            if videos == nil {
                videos = SearchPagedList { [service = services.uploader, collection] page in
                    let result = try await service.collectionVideos(collection, page: page ?? 1)
                    return (result.cards, result.nextPage)
                }
            }
            await videos?.loadIfNeeded()
        }
        .task {
            if title.isEmpty, found == nil {
                found = try? await services.uploader.collections(mid: mid, page: 1).collections.first { $0.id == collection.id }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text([isSeries ? "系列" : "合集", found.map { "共 \($0.count) 个" }].compactMap { $0 }.joined(separator: " · "))
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(title.isEmpty ? (found?.title ?? "") : title)
                .font(.title2.weight(.semibold))
                .lineLimit(2)
                .frame(maxWidth: 1300, alignment: .leading)
            if canPlay {
                Button(action: playAll) { Label("播放全部", systemImage: "play.fill") }
                    .primaryAction()
                    .focused($isPlayAllFocused)
                    .accessibilityIdentifier("collection.playAll")
                    .padding(.top, 20)
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .focusSection()
        // Focus on "播放全部" lights the room with the first episode.
        .onChange(of: isPlayAllFocused) { _, focused in
            if focused, let first = videos?.items.first { ambient.focus(imageURL: first.coverURL(width: 672, height: 378), tint: nil) }
        }
    }

    @ViewBuilder private func grid(_ videos: SearchPagedList<VideoCard, Int>) -> some View {
        switch videos.phase {
        case .idle, .loading:
            GridSkeleton().padding(.horizontal, Theme.Metrics.safeH)
        case .failed(let message):
            ErrorStateView(message: message) { Task { await videos.reload() } }
        case .loaded where videos.items.isEmpty:
            ContentUnavailableView {
                Label(isSeries ? "这个系列里还没有视频" : "这个合集里还没有视频", systemImage: "rectangle.stack")
            } actions: {
                Button("返回") { dismiss() }
            }
            .frame(maxWidth: .infinity, minHeight: 420)
        case .loaded:
            let numbers = Dictionary(uniqueKeysWithValues: videos.items.enumerated().map { ($1.bvid, $0 + 1) })
            LockupGrid(items: videos.items, onNearEnd: { Task { await videos.loadMore() } }) { card in
                VideoLockup(model: lockup(card, number: numbers[card.bvid] ?? 0)) { play(from: card) }
                    .onPlayPauseCommand { play(from: card) }
                    .videoContextMenu(card)
            }
            .padding(.horizontal, Theme.Metrics.safeH)
        }
    }

    private func lockup(_ card: VideoCard, number: Int) -> LockupModel {
        var model = LockupModel(card)
        model.badge = "\(number)"
        model.ownerName = nil
        model.ownerFace = nil
        model.meta = [card.viewsText.map { "\($0) 播放" }, uploaderPublishedText(card.published)].compactMap { $0 }.joined(separator: " · ")
        return model
    }

    /// False once the list turned out empty or failed; those states bring their own button.
    private var canPlay: Bool {
        switch videos?.phase {
        case .failed: false
        case .loaded: !(videos?.items.isEmpty ?? true)
        default: true
        }
    }

    private func playAll() {
        guard let first = videos?.items.first else { return }
        play(from: first)
    }

    /// Plays `card`, then the rest of the collection in order.
    private func play(from card: VideoCard) {
        guard let items = videos?.items, let index = items.firstIndex(of: card) else { return }
        player.play(.video(card, queue: Array(items[(index + 1)...])))
    }
}
