import SwiftUI
import BiliKit

/// 首页 (SPEC 6.1): the sections 设置 › 首页 turns on, in its order. The first one with anything in
/// it is the first row, under the hero; the others follow as rows; 为你推荐 last is the endless grid.
/// Signed out, only 为你推荐.
///
/// ⏯ in the first row brings a new batch of recommendations. Below the first row, ⏯ and Back both
/// bring focus back to it (SPEC 4); from there Back opens the sidebar.
struct HomeScreen: View {
    @Environment(\.services) private var services
    @Environment(PlayerCoordinator.self) private var player
    @Environment(FollowStore.self) private var follows
    @Environment(AccountStore.self) private var account
    @Environment(AmbientLight.self) private var ambient: AmbientLight?
    /// Optional: SwiftUI resolves navigation destinations in a pass where the tab's navigator is missing.
    @Environment(Navigator.self) private var navigator: Navigator?
    @State private var model: HomeModel?
    /// The item the hero shows and whether focus is in the first row. Only small views and modifiers
    /// read it, never this body.
    @State private var hero = HomeHeroState()
    /// Moves focus; never read (see `FocusTracker`): `tracker` says where focus is.
    @FocusState private var focus: HomeFocus?
    @State private var tracker = FocusTracker<HomeFocus>()

    var body: some View {
        let layout = SettingsStore.shared.homeLayout.sections
        let plan = model?.plan
        ScreenScroll {
            VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                if let model, let plan {
                    ZStack(alignment: .topLeading) { top(model, plan.top) }
                        // Content arriving fades in over the placeholders (SPEC 3.5).
                        .animation(Theme.Motion.fade, value: plan.top)
                    ForEach(plan.rows) { section in row(section, model: model) }
                    if let waiting = plan.waiting { placeholder(for: waiting, isGrid: waiting == model.sections.last && waiting == .recommended) }
                    if let grid = plan.grid { recommendations(model, grid: grid) }
                } else {
                    HomeHeroSkeleton()
                }
            }
            .padding(.bottom, Theme.Metrics.safeV)
        }
        .onFocusMove(in: tracker) { old, new in focusMoved(from: old, to: new) }
        .modifier(FirstRowEffects(hero: hero, back: plan?.leads == true ? backToFirstRow : nil))
        // Focus coming into the page (the sidebar closing) lands on the item the hero shows: at launch
        // the first item of the first row.
        .modifier(HeroDefaultFocus(hero: hero, focus: $focus))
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
            // At launch the account store has not heard from the server yet. A login stored on the
            // device is enough to start loading the signed-in page: waiting for the server's word
            // first held every request of the page back by a round trip or two.
            let stored = account.isLoggedIn ? true : await services.auth.hasStoredLogin()
            guard !Task.isCancelled else { return }
            model?.load(loggedIn: stored, layout: layout)
            // A stored login the server no longer accepts: the signed-out page after all.
            if stored, !account.isLoggedIn, await services.auth.currentCredentials() == nil, !Task.isCancelled {
                model?.load(loggedIn: false, layout: layout)
            }
        }
        .onChange(of: layout) { _, layout in model?.use(layout) }
        .onChange(of: model?.hasLateArrivals == true) { _, arrived in
            // Late sections come in while focus is in the first row, or outside the page.
            if arrived, tracker.current?.isInFirstRow ?? true { model?.revealLate() }
        }
        .onChange(of: firstRowIDs, initial: true) { old, ids in
            guard let first = ids.first, !ids.contains(hero.shown ?? "") else { return }
            // A new first row (loaded, 换一批, signed in, another section leading): the hero shows its
            // first item, and focus that was in the old row, or on 扫码登录, goes there too. The
            // focused card may have gone with the old row already.
            hero.show(first)
            if tracker.current?.isInFirstRow == true || (!old.isEmpty && tracker.current == nil && hero.inFirstRow) {
                place(.first(first))
            }
            if ambient?.source == nil, let item = model?.leadItems.first {
                // The room is lit before focus first reaches the row (the sidebar is open at launch).
                ambient?.focus(imageURL: item.lockup(isFollowed: false).coverURL, tint: nil)
            }
        }
        .onPlayerClosed {
            // The player reports the final position as it closes; read the history once it has.
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                await model?.refreshProgress()
            }
        }
    }

    // MARK: - Hero and first row

    @ViewBuilder private func top(_ model: HomeModel, _ top: HomeModel.Plan.Top) -> some View {
        switch top {
        case .loading:
            HomeHeroSkeleton()
        case let .lead(section):
            HomeHero(items: model.leadItems(section), section: section, model: model, hero: hero, showsLogin: !account.isLoggedIn,
                     // 继续观看 resumes; the other sections' videos open as 设置 says.
                     focus: $focus, tracker: tracker, play: { section == .resume ? play($0) : open($0) },
                     menu: { firstRowMenu($0, section: section, model: model) },
                     login: account.requireLogin)
        case .none:
            EmptyView()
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

    /// Focus moved on the page: the hero follows the first row, and the light and Back change as focus
    /// crosses into or out of it. The page scrolls by focus alone: scrolling it again here ran a second
    /// animation over the system's, and the page lurched at its start.
    private func focusMoved(from old: HomeFocus?, to new: HomeFocus?) {
        // A video resumed in a later part needs a prewarm of its own: the lockup warms the first part.
        if let request = old.flatMap(laterPartRequest) { player.cancelPrewarm(request) }
        if let request = new.flatMap(laterPartRequest) { player.prewarm(request) }
        guard let new else { return }
        if case let .first(id) = new, let item = model?.leadItems.first(where: { $0.id == id }) {
            hero.follow(item)
        } else {
            hero.stop()
        }
        let first = new.isInFirstRow
        if first { model?.revealLate() }
        if first != hero.inFirstRow {
            withAnimation(.easeInOut(duration: 0.6)) { hero.inFirstRow = first }
        }
    }

    private var firstRowIDs: [String] { model?.leadItems.map(\.id) ?? [] }

    /// A video of 继续观看 the history left in a later part. The lockup prewarms the first part of every video.
    private func laterPartRequest(_ focus: HomeFocus) -> PlayRequest? {
        let id: String
        switch focus {
        case let .first(item), let .shelf(.resume, item): id = item
        default: return nil
        }
        guard let card = model?.resume.first(where: { $0.id == id })?.card, (card.page ?? 1) > 1 else { return nil }
        return .video(card)
    }

    /// Resumes a 继续观看 item, or plays any other from the start.
    private func play(_ item: HomeStageItem, fromStart: Bool = false) {
        var request: PlayRequest
        switch item.target {
        case let .video(card):
            request = .video(card)
        case let .episode(epID):
            request = .episode(epID: epID, title: item.title, cover: item.coverURL(width: 1344, height: 756))
            request.startPosition = item.progress.map(Double.init)
            // What the lockup shows, in memory already: the player's curtain draws it at once.
            request.thumbnail = item.coverURL(width: 672, height: 378)
            request.sourceID = item.id
        }
        if fromStart { request.startPosition = nil }
        player.play(request)
    }

    /// A video of the first row that is not 继续观看: played or opened as 设置 › 播放 says.
    private func open(_ item: HomeStageItem) {
        if let card = item.card { player.open(.video(card)) } else { play(item) }
    }

    private func firstRowMenu(_ item: HomeStageItem, section: HomeSection, model: HomeModel) -> [MenuAction] {
        switch section {
        case .resume:
            return [restart(item)]
        case .recommended:
            guard let card = item.card else { return [] }
            return [notInterested(card, model: model, in: .firstRow)]
        case .following, .watchLater, .live:
            return []
        }
    }

    private func restart(_ item: HomeStageItem) -> MenuAction {
        MenuAction(id: "restart", title: "从头播放", systemImage: "arrow.counterclockwise") { play(item, fromStart: true) }
    }

    /// Puts focus on `target` once it is there to take it: the first row is lazy, and a card of a new
    /// batch is built a moment after the batch arrives. Setting focus before that does nothing.
    private func place(_ target: HomeFocus) {
        Task {
            for _ in 0..<20 {
                focus = target
                try? await Task.sleep(for: .milliseconds(50))
                if tracker.current == target { return }
            }
        }
    }

    /// Back below the first row (SPEC 4), and ⏯ there: focus goes back to the item the hero shows, and
    /// the page scrolls back up with it.
    private func backToFirstRow() {
        guard let id = hero.shown ?? firstRowIDs.first else { return }
        focus = .first(id)
    }

    // MARK: - Rows

    @ViewBuilder private func row(_ section: HomeSection, model: HomeModel) -> some View {
        switch section {
        case .resume:
            Shelf("继续观看", name: "resume", items: HomeShelfSlot.slots(model.resume), prefetch: { $0.item?.lockup(isFollowed: false).coverURL }) { slot in
                if let item = slot.item {
                    VideoLockup(model: item.lockup(isFollowed: item.card.map { follows.isFollowed($0.ownerMID) } ?? false)) { play(item) }
                        .stageItemMenu(item, extra: [restart(item)])
                        .focused($focus, equals: .shelf(.resume, item.id))
                        .tracksFocus(.shelf(.resume, item.id), in: tracker)
                } else {
                    HomeShowAllCard(title: "历史记录") { navigator?.tab = .history }
                        .focused($focus, equals: .shelf(.resume, "all"))
                        .tracksFocus(.shelf(.resume, "all"), in: tracker)
                        .accessibilityIdentifier("home.resumeAll")
                }
            }
        case .following:
            Shelf("关注更新", name: "following", items: HomeShelfSlot.slots(model.following), prefetch: Self.cover) { slot in
                if let card = slot.item {
                    VideoLockup(model: LockupModel(card, meta: HomeFormat.ago(card.published))) { player.open(.video(card)) }
                        .videoContextMenu(card)
                        .focused($focus, equals: .shelf(.following, card.bvid))
                        .tracksFocus(.shelf(.following, card.bvid), in: tracker)
                } else {
                    HomeShowAllCard(title: "全部") { navigator?.push(HomeDestination.following) }
                        .focused($focus, equals: .shelf(.following, "all"))
                        .tracksFocus(.shelf(.following, "all"), in: tracker)
                        .accessibilityIdentifier("home.followingAll")
                }
            }
        case .watchLater:
            Shelf("稍后再看", name: "watchLater", items: HomeShelfSlot.slots(model.watchLater), prefetch: Self.cover) { slot in
                if let card = slot.item {
                    VideoLockup(model: LockupModel(card, isFollowed: follows.isFollowed(card.ownerMID))) { player.open(.video(card)) }
                        .videoContextMenu(card)
                        .focused($focus, equals: .shelf(.watchLater, card.bvid))
                        .tracksFocus(.shelf(.watchLater, card.bvid), in: tracker)
                } else {
                    HomeShowAllCard(title: "全部 \(model.watchLaterTotal) 个") { navigator?.push(HomeDestination.watchLater) }
                        .focused($focus, equals: .shelf(.watchLater, "all"))
                        .tracksFocus(.shelf(.watchLater, "all"), in: tracker)
                        .accessibilityIdentifier("home.watchLaterAll")
                }
            }
        case .live:
            Shelf("正在直播", name: "live", note: "\(model.live.count) 位关注的主播", items: HomeShelfSlot.slots(model.live),
                  prefetch: { $0.item?.streamerFace.flatMap(Self.avatar) }, prefetchPixels: 320) { slot in
                if let room = slot.item {
                    AvatarLockup(model: AvatarModel(id: "\(room.roomID)", name: room.streamerName,
                                                    avatarURL: room.streamerFace.flatMap(Self.avatar), subtitle: room.areaName,
                                                    isLive: true)) {
                        player.play(.live(roomID: room.roomID, title: room.title, cover: room.coverURL(width: 1280, height: 720)))
                    }
                    .focused($focus, equals: .shelf(.live, "\(room.roomID)"))
                    .tracksFocus(.shelf(.live, "\(room.roomID)"), in: tracker)
                } else {
                    HomeShowAllCard(title: "全部", round: true) { navigator?.push(HomeDestination.live) }
                        .focused($focus, equals: .shelf(.live, "all"))
                        .tracksFocus(.shelf(.live, "all"), in: tracker)
                        .accessibilityIdentifier("home.liveAll")
                }
            }
        case .recommended:
            // Not last: a row, ending in 换一批.
            Shelf("为你推荐", name: "recommended", items: HomeShelfSlot.slots(model.rowRecommendations), prefetch: Self.cover) { slot in
                if let card = slot.item {
                    VideoLockup(model: LockupModel(card, isFollowed: follows.isFollowed(card.ownerMID))) { player.open(.video(card)) }
                        .videoContextMenu(card, extra: [notInterested(card, model: model, in: .row)])
                        .focused($focus, equals: .shelf(.recommended, card.bvid))
                        .tracksFocus(.shelf(.recommended, card.bvid), in: tracker)
                } else {
                    HomeShowAllCard(title: "换一批", systemImage: "arrow.clockwise") { Task { await model.shuffle() } }
                        .focused($focus, equals: .shelf(.recommended, "all"))
                        .tracksFocus(.shelf(.recommended, "all"), in: tracker)
                        .accessibilityIdentifier("home.recommendedShuffle")
                }
            }
        }
    }

    /// A section still loading, in the shape it will have. Nothing under it shows until it is in.
    @ViewBuilder private func placeholder(for section: HomeSection, isGrid: Bool) -> some View {
        if isGrid {
            VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
                SectionHeader(title: section.title)
                GridSkeleton()
            }
            .padding(.horizontal, Theme.Metrics.safeH)
        } else {
            ShelfSkeleton(title: section.title)
        }
    }

    // MARK: - Recommendations

    private func recommendations(_ model: HomeModel, grid: HomeModel.Plan.Grid) -> some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            HomeGridHeader(title: grid == .rest ? "更多推荐" : "为你推荐", hero: hero)
            HomeGrid(model: model) { card in
                VideoLockup(model: LockupModel(card, isFollowed: follows.isFollowed(card.ownerMID))) { player.open(.video(card)) }
                    .videoContextMenu(card, extra: [notInterested(card, model: model, in: .grid)])
                    .focused($focus, equals: .grid(card.bvid))
                    .tracksFocus(.grid(card.bvid), in: tracker)
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.recommendations")
    }

    /// Where a recommendation is on the page.
    private enum Place {
        case firstRow, row, grid

        func focus(_ id: String) -> HomeFocus {
            switch self {
            case .firstRow: .first(id)
            case .row: .shelf(.recommended, id)
            case .grid: .grid(id)
            }
        }
    }

    /// 不感兴趣: the card folds away, the next one takes its place and focus.
    private func notInterested(_ card: VideoCard, model: HomeModel, in place: Place) -> MenuAction {
        MenuAction(id: "dislike", title: "不感兴趣", systemImage: "hand.thumbsdown") {
            let ids: [String] = switch place {
            case .firstRow: firstRowIDs
            case .row: model.rowRecommendations.map(\.bvid)
            case .grid: model.gridCards.map(\.bvid)
            }
            let next = Self.neighbour(of: card.bvid, in: ids)
            Task {
                // First the menu hands focus back to the card.
                await waitForFocus(place.focus(card.bvid), timeout: .seconds(2))
                // Focus moves on before the card goes, so it never falls back to the top of the page;
                // in the first row the hero shows the next card at once, as its own is gone.
                if let next {
                    if place == .firstRow { hero.show(next) }
                    focus = place.focus(next)
                    await waitForFocus(place.focus(next), timeout: .seconds(1))
                }
                withAnimation(Theme.Motion.glide) { model.dismiss(card) }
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
        while tracker.current != target, clock.now < deadline {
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
        guard hero.inFirstRow else { return backToFirstRow() }
        guard model.sections.contains(.recommended) else { return }
        Task {
            await model.shuffle()
            // With another section in the first row the new batch is further down: say so.
            if model.plan.top != .lead(.recommended) { ToastCenter.shared.show("已换一批推荐", systemImage: "arrow.clockwise") }
        }
    }

    /// The cover a video's lockup shows (`LockupModel`), for loading ahead.
    private static func cover(_ slot: HomeShelfSlot<VideoCard>) -> URL? {
        slot.item?.coverURL(width: 672, height: 378)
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
            // Lazy, though Down flicked from the top can outrun the page's scrolling and stop in the
            // grid's first rows (see `eager`): built whole, the endless feed scrolled worse on the
            // Apple TV and kept more memory (ARCHITECTURE.md, Focus).
            LockupGrid(items: cards, prefetch: { $0.coverURL(width: 672, height: 378) }) { card in
                cell(card).onAppear { Task { await model.feed.loadMore(after: card) } }
            }
            LoadingMoreRow(isLoading: { model.feed.isLoadingMore }) { GridSkeleton(rows: 1) }
        } else if case let .failed(message) = model.feed.phase {
            ErrorStateView(message: message) { Task { await model.feed.reload() } }
        } else if model.feed.phase == .loading {
            GridSkeleton()
        }
    }
}

/// What follows focus crossing into or out of the first row: the light is stronger while focus is in
/// it (SPEC 3.4), and below it Back brings focus back up (SPEC 4) instead of opening the sidebar. Read
/// here, crossing the row rebuilds this modifier and not the page.
private struct FirstRowEffects: ViewModifier {
    let hero: HomeHeroState
    /// Nil when the page has no first row: Back opens the sidebar from anywhere.
    let back: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .ambientBackground(intensity: hero.inFirstRow ? 0.62 : 0.34)
            .onExitCommand(perform: hero.inFirstRow ? nil : back)
    }
}

/// The title over the recommendation grid, with what ⏯ does from where focus is.
private struct HomeGridHeader: View {
    let title: String
    let hero: HomeHeroState

    var body: some View {
        SectionHeader(title: title, note: hero.inFirstRow ? "按播放键换一批" : "按播放键回到顶部")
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

/// The card at the end of a shelf that opens the whole list: "全部 ›", "全部 23 个 ›"; or that does
/// something for the row: "换一批 ⟳".
struct HomeShowAllCard: View {
    let title: String
    var systemImage = "chevron.right"
    /// Round, for a row of avatars.
    var round = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                Image(systemName: systemImage).imageScale(.small)
            }
            .font(.callout)
            .frame(width: round ? 150 : 220, height: round ? 150 : (Theme.Metrics.columnWidth(4) * 9 / 16).rounded())
            .reportsFocus()
        }
        .buttonBorderShape(round ? .circle : .roundedRectangle)
    }
}
