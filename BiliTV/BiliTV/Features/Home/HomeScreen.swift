import SwiftUI
import BiliKit

/// 首页 (SPEC 6.1): the 继续观看 stage, the shelves of followed uploaders, 稍后再看 and live streamers,
/// and the endless 为你推荐 grid.
///
/// ⏯ at the top of the page brings a new batch of recommendations; further down it goes back to the top.
struct HomeScreen: View {
    @Environment(\.services) private var services
    @Environment(PlayerCoordinator.self) private var player
    @Environment(FollowStore.self) private var follows
    @Environment(AccountStore.self) private var account
    /// Optional: SwiftUI resolves navigation destinations in a pass where the tab's navigator is missing.
    @Environment(Navigator.self) private var navigator: Navigator?
    @State private var model: HomeModel?
    /// The cover in front of the deck: the stage's text and the light follow it.
    @State private var front: String?
    /// Bumped when the stage gets new items, so the deck starts again from its first cover.
    @State private var deckGeneration = 0
    /// Focus is on the stage: the light is at full strength and the page is at the top.
    @State private var stageLit = true
    @FocusState private var focus: HomeFocus?

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                if let model {
                    stage(model)
                    shelves(model)
                    recommendations(model)
                } else {
                    HomeStageSkeleton()
                }
            }
            .padding(.bottom, Theme.Metrics.safeV)
        }
        .modifier(FocusChanges(focus: $focus) { old, new in
            // The stage is where a video is most likely to be played: its play information is
            // fetched while focus rests on a cover (SPEC 6.18).
            if case let .stage(id)? = old, let request = stageVideoRequest(id) { player.cancelPrewarm(request) }
            if case let .stage(id)? = new, let request = stageVideoRequest(id) { player.prewarm(request) }
            guard let new else { return }
            if case let .stage(id) = new { front = id }
            let onStage = new.row == .stage
            if onStage != stageLit {
                withAnimation(.easeInOut(duration: 0.6)) { stageLit = onStage }
            }
            // The page scrolls by focus alone. Scrolling it again here, to bring each row to the
            // top, ran a second animation over the system's and the page lurched at its start.
        })
        // Rows that scroll away pass under a dark edge instead of being cut off.
        .overlay(alignment: .top) {
            LinearGradient(stops: [.init(color: .black.opacity(0.98), location: 0),
                                   .init(color: .black.opacity(0.9), location: 0.5),
                                   .init(color: .black.opacity(0), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 130)
                .ignoresSafeArea()
                .opacity(stageLit ? 0 : 1)
                .allowsHitTesting(false)
        }
        .ambientBackground(intensity: stageLit ? 0.62 : 0.34)
        // When the sidebar closes by itself, focus starts on the front cover.
        .defaultFocus($focus, front.map(HomeFocus.stage))
        .screenID("home")
        .onPlayPauseCommand(perform: playPause)
        .navigationDestination(for: HomeDestination.self) { destination in
            switch destination {
            case .following: FollowingScreen()
            case .watchLater: WatchLaterScreen()
            case .live: LiveScreen()
            }
        }
        .task(id: account.isLoggedIn) {
            if model == nil { model = HomeModel(service: services.home) }
            // At launch the account store may not have asked yet; asking here keeps a signed-in
            // user from seeing the signed-out stage first.
            let loggedIn = account.isLoggedIn ? true : await services.auth.currentCredentials() != nil
            guard !Task.isCancelled else { return }
            model?.load(loggedIn: loggedIn)
        }
        .onChange(of: stageIDs) { _, ids in
            guard let first = ids.first, !ids.contains(front ?? "") else { return }
            let wasOnStage = focus?.row == .stage
            front = first
            deckGeneration += 1
            if wasOnStage { focus = .stage(first) }
        }
        .task(id: front) {
            // The 合集 line and play count of the cover in front once focus rests on it, then of the
            // one behind it. Recommendations carry their play count already.
            guard let model, case let .resume(items) = model.stage,
                  let index = items.firstIndex(where: { $0.id == front }) else { return }
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await model.loadDetails(for: items[index])
            await model.loadDetails(for: items.dropFirst(index + 1).first)
        }
        .onChange(of: player.current) { previous, current in
            guard previous != nil, current == nil else { return }
            // The player reports the final position as it closes; read the history once it has.
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                await model?.refreshProgress()
            }
        }
    }

    // MARK: - Stage

    @ViewBuilder private func stage(_ model: HomeModel) -> some View {
        switch model.stage {
        case .loading:
            HomeStageSkeleton()
        case let .resume(items):
            stage(items, kind: .resume, model: model)
        case let .recommended(items):
            stage(items, kind: .recommended, model: model)
        case .empty:
            // Nothing else is on the page: the state sits in the middle of the screen. EmptyStateView has
            // no room for the action, so this is the same system view with one.
            ContentUnavailableView {
                Label("暂时没有推荐", systemImage: "sparkles.tv")
            } description: {
                Text("稍后再来看看，或者换一批试试。")
            } actions: {
                Button("换一批", systemImage: "arrow.clockwise") { Task { await model.shuffle() } }
            }
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home.empty")
        case let .failed(message):
            ErrorStateView(message: message) { model.reload() }
                .containerRelativeFrame(.vertical)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("home.error")
        }
    }

    private func stage(_ items: [HomeStageItem], kind: HomeStage.Kind, model: HomeModel) -> some View {
        HomeStage(items: items, kind: kind, details: model.details, front: front, showsLogin: !account.isLoggedIn,
                  isLit: stageLit, focus: $focus, play: { play($0) }, menu: { stageMenu($0, kind: kind, model: model) },
                  login: account.requireLogin)
            .id(deckGeneration)
    }

    private var stageItems: [HomeStageItem] {
        switch model?.stage {
        case let .resume(items), let .recommended(items): items
        default: []
        }
    }

    private var stageIDs: [String] { stageItems.map(\.id) }

    private func stageVideoRequest(_ id: String) -> PlayRequest? {
        guard let item = stageItems.first(where: { $0.id == id }), case let .video(card) = item.target else { return nil }
        return .video(card)
    }

    /// Resumes a stage item, or plays it from the start.
    private func play(_ item: HomeStageItem, fromStart: Bool = false) {
        var request: PlayRequest
        switch item.target {
        case let .video(card):
            request = .video(card)
        case let .episode(epID):
            request = .episode(epID: epID, title: item.title, cover: item.stageCoverURL)
            request.startPosition = item.progress.map(Double.init)
            request.sourceID = item.id
        }
        if fromStart { request.startPosition = nil }
        request.thumbnail = item.stageCoverURL
        player.play(request)
    }

    private func stageMenu(_ item: HomeStageItem, kind: HomeStage.Kind, model: HomeModel) -> [MenuAction] {
        switch kind {
        case .resume:
            return [MenuAction(id: "restart", title: "从头播放", systemImage: "arrow.counterclockwise") { play(item, fromStart: true) }]
        case .recommended:
            guard let card = item.card else { return [] }
            return [notInterested(card, model: model)]
        }
    }

    // MARK: - Shelves

    @ViewBuilder private func shelves(_ model: HomeModel) -> some View {
        if !model.following.isEmpty {
            Shelf("关注更新", name: "following", items: HomeShelfSlot.slots(model.following)) { slot in
                if let card = slot.item {
                    VideoLockup(model: LockupModel(card, meta: HomeFormat.ago(card.published))) { player.play(.video(card)) }
                        .videoContextMenu(card)
                        .focused($focus, equals: .shelf(.following, card.bvid))
                } else {
                    HomeShowAllCard(title: "全部") { navigator?.push(HomeDestination.following) }
                        .focused($focus, equals: .shelf(.following, "all"))
                        .accessibilityIdentifier("home.followingAll")
                }
            }
        }
        if !model.watchLater.isEmpty {
            Shelf("稍后再看", name: "watchLater", items: HomeShelfSlot.slots(model.watchLater)) { slot in
                if let card = slot.item {
                    VideoLockup(model: LockupModel(card, isFollowed: follows.isFollowed(card.ownerMID))) { player.play(.video(card)) }
                        .videoContextMenu(card)
                        .focused($focus, equals: .shelf(.watchLater, card.bvid))
                } else {
                    HomeShowAllCard(title: "全部 \(model.watchLaterTotal) 个") { navigator?.push(HomeDestination.watchLater) }
                        .focused($focus, equals: .shelf(.watchLater, "all"))
                        .accessibilityIdentifier("home.watchLaterAll")
                }
            }
        }
        if !model.live.isEmpty {
            Shelf("正在直播", name: "live", note: "\(model.live.count) 位关注的主播", items: HomeShelfSlot.slots(model.live)) { slot in
                if let room = slot.item {
                    AvatarLockup(model: AvatarModel(id: "\(room.roomID)", name: room.streamerName,
                                                    avatarURL: room.streamerFace.flatMap(Self.avatar), subtitle: room.areaName,
                                                    isLive: true)) {
                        player.play(.live(roomID: room.roomID, title: room.title, cover: room.coverURL(width: 1280, height: 720)))
                    }
                    .focused($focus, equals: .shelf(.live, "\(room.roomID)"))
                } else {
                    HomeShowAllCard(title: "全部", round: true) { navigator?.push(HomeDestination.live) }
                        .focused($focus, equals: .shelf(.live, "all"))
                        .accessibilityIdentifier("home.liveAll")
                }
            }
        }
    }

    // MARK: - Recommendations

    @ViewBuilder private func recommendations(_ model: HomeModel) -> some View {
        switch model.stage {
        case .resume, .recommended:
            VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
                SectionHeader(title: model.resume.isEmpty ? "更多推荐" : "为你推荐",
                              note: stageLit ? "按播放键换一批" : "按播放键回到顶部")
                HomeGrid(model: model) { card in
                    VideoLockup(model: LockupModel(card, isFollowed: follows.isFollowed(card.ownerMID))) { player.play(.video(card)) }
                        .videoContextMenu(card, extra: [notInterested(card, model: model)])
                        .focused($focus, equals: .grid(card.bvid))
                }
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home.recommendations")
        case .loading:
            VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
                SectionHeader(title: "为你推荐")
                GridSkeleton()
            }
            .padding(.horizontal, Theme.Metrics.safeH)
        case .empty, .failed:
            EmptyView()
        }
    }

    /// 不感兴趣: the card folds away, the next one takes its place and focus.
    private func notInterested(_ card: VideoCard, model: HomeModel) -> MenuAction {
        MenuAction(id: "dislike", title: "不感兴趣", systemImage: "hand.thumbsdown") {
            let onStage = stageIDs.contains(card.bvid)
            let next = Self.neighbour(of: card.bvid, in: onStage ? stageIDs : model.gridCards.map(\.bvid))
            Task {
                // First the menu hands focus back to the card.
                await waitForFocus(onStage ? .stage(card.bvid) : .grid(card.bvid), timeout: .seconds(2))
                if onStage {
                    // The next cover slides into the gap and becomes the front one, which is also where
                    // focus falls back to when the card goes.
                    withAnimation(Theme.Motion.spring) {
                        if let next { front = next }
                        model.dismiss(card)
                    }
                    if let next { focus = .stage(next) }
                } else {
                    // Focus moves on before the card goes, so it never falls back to the top of the page.
                    if let next {
                        focus = .grid(next)
                        await waitForFocus(.grid(next), timeout: .seconds(1))
                    }
                    withAnimation(Theme.Motion.spring) { model.dismiss(card) }
                }
            }
            Task {
                do {
                    try await model.reportNotInterested(card)
                    ToastCenter.shared.show(account.isLoggedIn ? "将减少此类推荐" : "已从推荐中移除", systemImage: "hand.thumbsdown")
                } catch {
                    ToastCenter.shared.show(actionErrorText(error), systemImage: "exclamationmark.triangle")
                }
            }
        }
    }

    /// Returns once focus is on `target`, or after `timeout`.
    private func waitForFocus(_ target: HomeFocus, timeout: Duration) async {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while focus != target, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// The item after `id`, or the one before it when `id` is the last.
    private static func neighbour(of id: String, in ids: [String]) -> String? {
        guard let index = ids.firstIndex(of: id) else { return nil }
        if index + 1 < ids.count { return ids[index + 1] }
        return index > 0 ? ids[index - 1] : nil
    }

    // MARK: - Play/pause

    private func playPause() {
        guard let model else { return }
        if (focus?.row ?? .stage) == .stage {
            Task {
                await model.shuffle()
                if !model.resume.isEmpty { ToastCenter.shared.show("已换一批推荐", systemImage: "arrow.clockwise") }
            }
        } else {
            focus = front.map(HomeFocus.stage)
        }
    }

    /// Avatars from Bilibili's image service at the size they are shown.
    private static func avatar(_ url: URL) -> URL? {
        URL(string: "\(url.absoluteString)@320w_320h_1c.webp")
    }
}

/// The recommendation grid in a view of its own, so more recommendations arriving rebuild the grid
/// and not the whole page.
private struct HomeGrid<Cell: View>: View {
    let model: HomeModel
    @ViewBuilder let cell: (VideoCard) -> Cell

    var body: some View {
        let cards = model.gridCards
        if !cards.isEmpty {
            LockupGrid(items: cards, prefetch: { $0.coverURL(width: 672, height: 378) }) { card in
                cell(card).onAppear { Task { await model.feed.loadMore(after: card) } }
            }
            if model.feed.isLoadingMore { GridSkeleton(rows: 1) }
        } else if case let .failed(message) = model.feed.phase {
            ErrorStateView(message: message) { Task { await model.feed.reload() } }
        } else if model.feed.phase == .loading || !model.resumeLoaded {
            GridSkeleton()
        }
    }
}

/// Calls `action` when focus moves on the home screen. Reading focus here instead of in the screen's
/// body keeps a move of focus from rebuilding the whole page: only this modifier depends on it.
private struct FocusChanges: ViewModifier {
    let focus: FocusState<HomeFocus?>.Binding
    let action: (HomeFocus?, HomeFocus?) -> Void

    func body(content: Content) -> some View {
        content.onChange(of: focus.wrappedValue) { old, new in action(old, new) }
    }
}

/// Where the trailing cards of the shelves go.
enum HomeDestination: Hashable {
    case following, watchLater, live
}

/// A shelf's items followed by its trailing card.
struct HomeShelfSlot<Item: Identifiable>: Identifiable {
    /// Nil for the trailing card.
    let item: Item?

    var id: String { item.map { "\($0.id)" } ?? "all" }

    static func slots(_ items: [Item]) -> [HomeShelfSlot] { items.map { HomeShelfSlot(item: $0) } + [HomeShelfSlot(item: nil)] }
}

/// The card at the end of a shelf that opens the whole list: "全部 ›", "全部 23 个 ›".
struct HomeShowAllCard: View {
    let title: String
    /// Round, for a row of avatars.
    var round = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                Image(systemName: "chevron.right").imageScale(.small)
            }
            .font(.callout)
            .frame(width: round ? 150 : 220, height: round ? 150 : (Theme.Metrics.columnWidth(4) * 9 / 16).rounded())
        }
        .buttonBorderShape(round ? .circle : .roundedRectangle)
    }
}
