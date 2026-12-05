import SwiftUI
import Observation
import BiliKit

/// The videos of one 合集 (in episode order) or 系列 (newest first), SPEC 6.6. A pushed page with
/// the skeleton of SPEC 3.6: its title on the leading side of the control bar, 播放全部 (the page's
/// one primary button, which plays the list in order) on the right, then the numbered grid.
struct CollectionScreen: View {
    let mid: Int
    let id: Int
    let title: String
    let isSeries: Bool
    /// What the page that opens it knows already: the title, the cover and the size.
    var known: UploaderCollection? = nil

    private enum Focus: Hashable {
        case playAll
        case video(String)
    }

    @Environment(\.services) private var services
    @Environment(PlayerCoordinator.self) private var player
    @Environment(AmbientLight.self) private var ambient
    @Environment(\.dismiss) private var dismiss
    @State private var model = CollectionModel()
    /// Whether focus is on 播放全部 rather than in the grid, where Back goes to 播放全部 before it
    /// leaves the page. Read only by `DetailTopEffects`, never by this body.
    @State private var top = DetailTopState()
    /// Moves focus; never read (see `FocusTracker`): `tracker` says where focus is.
    @FocusState private var focus: Focus?
    @State private var tracker = FocusTracker<Focus>()

    private var collection: UploaderCollection {
        UploaderCollection(kind: isSeries ? .series : .season, collectionID: id, ownerMID: mid, title: title, cover: nil,
                           count: 0, intro: "")
    }

    /// The title, cover and size, from the caller or looked up.
    private var info: UploaderCollection? { known ?? model.found }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 44) {
                ControlBar {
                    titleBlock
                } trailing: {
                    if canPlay {
                        Button(action: playAll) { Label("播放全部", systemImage: "play.fill").reportsFocus() }
                            .primaryAction()
                            .focused($focus, equals: .playAll)
                            .tracksFocus(.playAll, in: tracker)
                            .accessibilityIdentifier("collection.playAll")
                    }
                }
                if let videos = model.videos { grid(videos) }
            }
            .padding(.bottom, Theme.Metrics.safeV)
        }
        // One light for the whole page; Back from the grid goes to 播放全部 first (SPEC 4).
        .modifier(DetailTopEffects(top: top, light: (0.36, 0.36)) { focus = .playAll })
        .defaultFocus($focus, .playAll)
        .onAppear { tracker.onMove = { old, new in focusMoved(from: old, to: new) } }
        .screenID("collection")
        .task {
            await model.load(collection, service: services.uploader)
            // Coming back to the page, focus is where it was, and so is the light.
            if top.isAtTop { lightUpFirst() }
        }
        .task {
            // The caller did not know the title or the size (a route, a launch argument): look them up.
            guard known == nil else { return }
            await model.lookUp(collection, service: services.uploader)
        }
    }

    // MARK: - Title

    /// The page's name where a root page has the sidebar's pill (SPEC 3.6), and how many videos it holds.
    private var titleBlock: some View {
        HStack(alignment: .firstTextBaseline, spacing: 20) {
            Text(shownTitle)
                .font(.title3.weight(.bold))
                .foregroundStyle(Theme.Palette.primaryText)
                .lineLimit(1)
            Text(note)
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Palette.tertiaryText)
                .lineLimit(1)
                .layoutPriority(-1)
        }
    }

    private var shownTitle: String {
        if !title.isEmpty { return title }
        if let found = info?.title, !found.isEmpty { return found }
        return isSeries ? "系列" : "合集"
    }

    /// "合集 · 共 12 个".
    private var note: String {
        [isSeries ? "系列" : "合集", info.map { "共 \($0.count) 个" }].compactMap { $0 }.joined(separator: " · ")
    }

    /// While 播放全部 has focus, the room has the light of what it plays first.
    private func lightUpFirst() {
        guard let first = model.videos?.items.first else { return }
        ambient.focus(imageURL: first.coverURL(width: 672, height: 378), tint: nil)
    }

    private func focusMoved(from old: Focus?, to new: Focus?) {
        // Nil while a menu or the player has focus: nothing moved on the page.
        guard let new, (new == .playAll) != top.isAtTop else { return }
        top.isAtTop = new == .playAll
        if top.isAtTop { lightUpFirst() }
    }

    // MARK: - Grid

    @ViewBuilder private func grid(_ videos: SearchPagedList<VideoCard, Int>) -> some View {
        Group {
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
                let numbers = Dictionary(videos.items.enumerated().map { ($1.bvid, $0 + 1) }, uniquingKeysWith: { first, _ in first })
                LockupGrid(items: videos.items, onNearEnd: { Task { await videos.loadMore() } },
                           prefetch: { $0.coverURL(width: 672, height: 378) }) { card in
                    VideoLockup(model: lockup(card, number: numbers[card.bvid] ?? 0)) { play(from: card) }
                        .onPlayPauseCommand { play(from: card) }
                        .videoContextMenu(card)
                        .focused($focus, equals: .video(card.bvid))
                        .tracksFocus(.video(card.bvid), in: tracker)
                }
                .padding(.horizontal, Theme.Metrics.safeH)
            }
        }
        .animation(Theme.Motion.fade, value: videos.phase)
    }

    /// The number in the list on the artwork; the play count and the date under the title.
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
        switch model.videos?.phase {
        case .failed: false
        case .loaded: !(model.videos?.items.isEmpty ?? true)
        default: true
        }
    }

    private func playAll() {
        guard let first = model.videos?.items.first else { return }
        play(from: first)
    }

    /// Plays `card`, then the rest of the collection in order.
    private func play(from card: VideoCard) {
        guard let items = model.videos?.items, let index = items.firstIndex(of: card) else { return }
        player.play(.video(card, queue: Array(items[(index + 1)...])))
    }
}

/// The collection's videos and what was looked up about it. Made with the page: a state value
/// assigned at the start of a pushed page's `.task` can be lost, and the page then shows nothing.
@MainActor @Observable
private final class CollectionModel {
    private(set) var videos: SearchPagedList<VideoCard, Int>?
    /// The name, cover and size, when the caller did not know them.
    private(set) var found: UploaderCollection?

    func load(_ collection: UploaderCollection, service: any UploaderService) async {
        if videos == nil {
            videos = SearchPagedList { page in
                let result = try await service.collectionVideos(collection, page: page ?? 1)
                return (result.cards, result.nextPage)
            }
        }
        await videos?.loadIfNeeded()
    }

    func lookUp(_ collection: UploaderCollection, service: any UploaderService) async {
        guard found == nil else { return }
        found = try? await service.collections(mid: collection.ownerMID, page: 1).collections.first { $0.id == collection.id }
    }
}
