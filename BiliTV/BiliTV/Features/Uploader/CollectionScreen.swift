import SwiftUI
import Observation
import BiliKit

/// The videos of one 合集 (in episode order) or 系列 (newest first), SPEC 6.6. The top is a hero:
/// the collection's cover sharp at the top right, its title on the left and 播放全部, the page's
/// one primary button, which plays the list in order. Below, the numbered grid.
struct CollectionScreen: View {
    let mid: Int
    let id: Int
    let title: String
    let isSeries: Bool
    /// What the page that opens it knows already: the cover, the size and the introduction.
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
    /// Focus is on 播放全部: the cover's light is at full strength, and Back leaves the page.
    @State private var heroLit = true
    @FocusState private var focus: Focus?

    private static let heroHeight: CGFloat = 460

    private var collection: UploaderCollection {
        UploaderCollection(kind: isSeries ? .series : .season, collectionID: id, ownerMID: mid, title: title, cover: nil,
                           count: 0, intro: "")
    }

    /// The cover, size and introduction, from the caller or looked up.
    private var info: UploaderCollection? { known ?? model.found }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                hero
                if let videos = model.videos { grid(videos) }
            }
            .padding(.bottom, Theme.Metrics.safeV)
        }
        .ambientBackground(intensity: heroLit ? 0.62 : 0.34)
        .defaultFocus($focus, .playAll)
        .modifier(FocusChangeReader(focus: $focus, changed: focusChanged))
        // Back from the grid goes to 播放全部 first (SPEC 4).
        .onExitCommand(perform: heroLit ? nil : { focus = .playAll })
        .screenID("collection")
        .task {
            await model.load(collection, service: services.uploader)
            // Coming back to the page, focus is where it was, and so is the light.
            if heroLit { lightUpHero() }
        }
        .task {
            // The caller did not know the cover or the size (a route, a launch argument): look them up.
            guard known == nil else { return }
            await model.lookUp(collection, service: services.uploader)
            if heroLit { lightUpHero() }
        }
    }

    // MARK: - Hero

    private var shownTitle: String { title.isEmpty ? (info?.title ?? "") : title }

    /// The collection's cover, or its first video's.
    private var heroArt: URL? {
        searchImageURL(info?.cover, width: 1600, height: 900) ?? model.videos?.items.first?.coverURL(width: 1600, height: 900)
    }

    /// "合集 · 共 12 个".
    private var kicker: String {
        [isSeries ? "系列" : "合集", info.map { "共 \($0.count) 个" }].compactMap { $0 }.joined(separator: " · ")
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(kicker)
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Palette.secondaryText)
                .padding(.bottom, 12)
            Text(shownTitle)
                .font(Theme.Typography.heroTitle)
                .foregroundStyle(Theme.Palette.primaryText)
                .lineLimit(2)
                .frame(maxWidth: VideoDetailHero.textWidth, alignment: .leading)
            if let intro = info?.intro.trimmingCharacters(in: .whitespacesAndNewlines), !intro.isEmpty {
                Text(intro)
                    .font(.body)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .lineLimit(2)
                    .frame(maxWidth: VideoDetailHero.textWidth, alignment: .leading)
                    .padding(.top, 18)
            }
            if canPlay {
                Button(action: playAll) { Label("播放全部", systemImage: "play.fill") }
                    .primaryAction()
                    .focused($focus, equals: .playAll)
                    .accessibilityIdentifier("collection.playAll")
                    .padding(.top, 40)
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .frame(maxWidth: .infinity, minHeight: Self.heroHeight, alignment: .bottomLeading)
        .background(alignment: .topTrailing) {
            HeroBackdrop(url: heroArt)
                // Over the top safe area, up to the edge of the screen.
                .offset(y: -Theme.Metrics.safeV)
        }
        .focusSection()
    }

    private func lightUpHero() {
        guard let art = heroArt else { return }
        ambient.focus(imageURL: art, tint: nil)
    }

    private func focusChanged(from old: Focus?, to new: Focus?) {
        guard let new else { return }
        let onHero = new == .playAll
        guard onHero != heroLit else { return }
        withAnimation(.easeInOut(duration: 0.6)) { heroLit = onHero }
        if onHero { lightUpHero() }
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
