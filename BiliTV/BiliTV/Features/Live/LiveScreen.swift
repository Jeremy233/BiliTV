import SwiftUI
import BiliKit

/// 直播 (SPEC 6.13) on the page skeleton of SPEC 3.6: the followed streamers who are live, the parent
/// areas, and the endless recommended grid. A room opens in the player and surfs through the row or
/// grid it came from.
///
/// Back walks up one level at a time (SPEC 4): scrolled down, it brings focus back to the first room
/// at the top; at the top, the system opens the sidebar. ⏯ refreshes at the top and, further down,
/// goes back to the top first.
///
/// `-liveArea <parentID>[:<areaID>]` opens an area page on launch (with `-tab live`).
struct LiveScreen: View {
    @Environment(\.services) private var services
    @Environment(PlayerCoordinator.self) private var player
    @Environment(AccountStore.self) private var account
    // Optional: SwiftUI evaluates this screen while it resolves navigation destinations, in a pass
    // where the tab's navigator is not in the environment yet.
    @Environment(Navigator.self) private var navigator: Navigator?
    @State private var feed: LiveRoomFeed?
    @State private var followed: Followed = .hidden
    @State private var areas: Areas = .loading
    @State private var openedLaunchArea = false
    /// The top of the page is on screen.
    @State private var isAtTop = true
    /// Moves focus; never read (see `FocusTracker`): `tracker` says where focus is.
    @FocusState private var focus: String?
    @State private var tracker = FocusTracker<String>()

    private enum Followed: Equatable {
        case hidden, loading
        case loaded([LiveRoomCard])
        case failed(String)
    }

    private enum Areas: Equatable {
        case loading
        case loaded([LiveArea])
        case failed(String)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScreenScroll {
                VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                    if case let .failed(message) = feed?.phase {
                        ErrorStateView(message: message) { Task { await reloadAll() } }
                            .containerRelativeFrame(.vertical) { height, _ in height * 0.7 }
                    } else {
                        followedShelf
                        areaRow
                        recommended
                    }
                }
                // The first row starts where a page's control bar sits (SPEC 3.6): this page has none.
                .padding(.top, Theme.Metrics.controlBarTop)
                .padding(.bottom, Theme.Metrics.safeV)
                .background(alignment: .top) {
                    Color.clear.frame(height: 1).id(Self.top)
                        .onScrollVisibilityChange(threshold: 0.5) { isAtTop = $0 }
                }
                // Watching first: focus starts on a room, not on the areas.
                .defaultFocus($focus, defaultCard)
            }
            // Focus is read when a key is pressed, never while the page is drawn: a move of focus
            // does not rebuild the page.
            .onExitCommand(perform: isAtTop ? nil : { backToTop(proxy) })
            .onPlayPauseCommand {
                if isAtTop { Task { await refresh() } } else { backToTop(proxy) }
            }
        }
        .ambientBackground(intensity: 0.38)
        .task {
            openLaunchArea()
            let feed = self.feed ?? LiveRoomFeed { [live = services.live] page in try await live.recommended(page: page) }
            self.feed = feed
            async let rooms: Void = feed.loadIfNeeded()
            async let list: Void = loadAreasIfNeeded()
            _ = await (rooms, list)
        }
        .task(id: account.isLoggedIn) { await loadFollowed() }
        .screenID("live")
    }

    private static let top = "live.top"

    /// Scrolled down, Back and ⏯ first bring focus to the first room, and the focus engine scrolls
    /// the page up to it. When the first room has focus already but sits too low for the top to show,
    /// the page itself goes up, so the next Back reaches the sidebar.
    private func backToTop(_ proxy: ScrollViewProxy) {
        if let first = defaultCard, tracker.current != first {
            focus = first
        } else {
            withAnimation(Theme.Motion.glide) { proxy.scrollTo(Self.top, anchor: .top) }
        }
    }

    // MARK: - Followed

    @ViewBuilder private var followedShelf: some View {
        switch followed {
        case .hidden:
            EmptyView()
        case .loading:
            ShelfSkeleton(title: "我关注的")
        case let .loaded(rooms):
            if !rooms.isEmpty {
                Shelf("我关注的", name: "liveFollowed", note: "\(rooms.count) 位主播正在直播", items: rooms) { card in
                    LiveRoomLockup(card: card, section: "followed") { open(card, in: rooms, section: "followed") }
                        .focused($focus, equals: "followed.\(card.roomID)")
                        .tracksFocus("followed.\(card.roomID)", in: tracker)
                }
            }
        case let .failed(message):
            // The followed list's shape is unverified: when it fails, say so here and keep the rest.
            inlineProblem(title: "我关注的", message: "关注的直播没有加载出来：\(message)", retryID: "live.followedRetry") {
                Task { await loadFollowed() }
            }
        }
    }

    private func loadFollowed() async {
        guard account.isLoggedIn else { followed = .hidden; return }
        if case .loaded = followed {} else { followed = .loading }
        do {
            let page = try await services.live.followed(page: 1)
            LiveDirectory.remember(page.rooms)
            withAnimation(Theme.Motion.fade) { followed = .loaded(page.rooms) }
        } catch is CancellationError {
        } catch LiveError.loginRequired {
            followed = .hidden
        } catch {
            followed = .failed(liveErrorText(error))
        }
    }

    // MARK: - Areas

    /// The parent areas, each opening its area page. Entries, not a filter: they go to a page of their
    /// own, so they sit in the page as a titled row, with the system's button style.
    @ViewBuilder private var areaRow: some View {
        switch areas {
        case .loading:
            VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
                SectionHeader(title: "分区")
                HStack(spacing: Self.areaSpacing) {
                    ForEach(0..<7, id: \.self) { _ in
                        Capsule().fill(Theme.Palette.placeholder).frame(width: 190, height: Self.areaHeight)
                    }
                }
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .accessibilityHidden(true)
        case let .loaded(list):
            if !list.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
                    SectionHeader(title: "分区")
                        .padding(.horizontal, Theme.Metrics.safeH)
                    ScrollView(.horizontal) {
                        HStack(spacing: Self.areaSpacing) {
                            ForEach(list) { area in
                                Button {
                                    navigator?.push(.liveArea(parentID: area.id, areaID: 0, name: area.name))
                                } label: {
                                    Label(area.name, systemImage: liveAreaSymbol(area.name))
                                        .font(Theme.Typography.button)
                                }
                                .accessibilityIdentifier("live.area.\(area.id)")
                            }
                        }
                        .padding(.horizontal, Theme.Metrics.safeH)
                        // Room for the system's lift of the focused button.
                        .padding(.vertical, 30)
                    }
                    .scrollClipDisabled()
                    .padding(.vertical, -30)
                }
                .focusSection()
            }
        case let .failed(message):
            inlineProblem(title: "分区", message: "分区没有加载出来：\(message)", retryID: "live.areasRetry") {
                Task { areas = .loading; await loadAreasIfNeeded() }
            }
        }
    }

    private static let areaSpacing: CGFloat = 24
    /// The height of a system button, so the placeholders are the shape of what is coming.
    private static let areaHeight: CGFloat = 68

    private func loadAreasIfNeeded() async {
        guard areas == .loading else { return }
        do {
            let list = try await services.live.areas()
            LiveDirectory.areas = list
            withAnimation(Theme.Motion.fade) { areas = .loaded(list) }
        } catch is CancellationError {
        } catch {
            areas = .failed(liveErrorText(error))
        }
    }

    // MARK: - Recommended

    private var recommended: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            SectionHeader(title: "推荐", note: "按播放键换一批")
            if let feed, !feed.rooms.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                    // Built with the page: Back sends focus to the first room, which a lazy grid had
                    // let go of six rows down, and then nothing happened (see `LockupGrid.eager`).
                    LockupGrid(items: feed.rooms, onNearEnd: { Task { await feed.loadMore() } },
                               prefetch: { $0.lockupCover }, eager: true) { card in
                        LiveRoomLockup(card: card, section: "recommended") { open(card, in: feed.rooms, section: "recommended") }
                            .focused($focus, equals: "recommended.\(card.roomID)")
                            .tracksFocus("recommended.\(card.roomID)", in: tracker)
                    }
                    LoadingMoreRow(isLoading: { feed.isLoadingMore }) { GridSkeleton(rows: 1) }
                    if feed.needsLoginForMore { loginInvitation }
                }
            } else if feed?.phase == .loaded {
                LiveStateView(title: "现在没有推荐的直播", message: "过一会儿再来看看。", actionTitle: "刷新") {
                    Task { await reloadAll() }
                }
            } else {
                GridSkeleton()
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        // The rooms fade in over the placeholders when they arrive (SPEC 3.5).
        .animation(Theme.Motion.fade, value: feed?.rooms.isEmpty)
    }

    /// A logged-out viewer sees two pages; the service keeps the rest for signed-in viewers.
    private var loginInvitation: some View {
        HStack(spacing: 32) {
            Text("扫码登录后可以看到更多直播")
                .font(.body)
                .foregroundStyle(Theme.Palette.secondaryText)
            Button("扫码登录") { account.requireLogin() }
                .primaryAction()
                .accessibilityIdentifier("live.login")
        }
        .frame(maxWidth: .infinity)
        .focusSection()
    }

    /// The first followed room, or else the first recommended one.
    private var defaultCard: String? {
        if case let .loaded(rooms) = followed, let first = rooms.first { return "followed.\(first.roomID)" }
        return feed?.rooms.first.map { "recommended.\($0.roomID)" }
    }

    // MARK: - Parts

    /// A row that could not load, in place of its content: what failed, with its code, and 重试.
    private func inlineProblem(title: String, message: String, retryID: String, retry: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            SectionHeader(title: title)
            HStack(spacing: 32) {
                Text(message)
                    .font(.body)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .lineLimit(2)
                Button("重试", action: retry)
                    .accessibilityIdentifier(retryID)
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .focusSection()
    }

    // MARK: - Actions

    private func open(_ card: LiveRoomCard, in list: [LiveRoomCard], section: String) {
        player.play(LiveDirectory.playRequest(for: card, in: list, sourceID: "\(section).\(card.roomID)"))
    }

    /// ⏯ at the top: a new batch of recommendations, and the followed rooms again.
    private func refresh() async {
        await reloadAll()
        focus = defaultCard
    }

    private func reloadAll() async {
        if case .failed = areas { areas = .loading }
        async let following: Void = loadFollowed()
        async let list: Void = loadAreasIfNeeded()
        await feed?.reload()
        _ = await (following, list)
    }

    private func openLaunchArea() {
        guard !openedLaunchArea, let spec = LaunchOptions.value("-liveArea") else { return }
        openedLaunchArea = true
        let ids = spec.split(separator: ":").compactMap { Int($0) }
        guard let parent = ids.first else { return }
        navigator?.push(.liveArea(parentID: parent, areaID: ids.count > 1 ? ids[1] : 0, name: ""))
    }
}
