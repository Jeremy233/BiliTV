import SwiftUI
import BiliKit

/// 直播 (SPEC 6.13): the followed streamers who are live, the parent areas, and the endless
/// recommended grid. A room opens full screen and surfs through the row or grid it came from.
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
    @FocusState private var focusedCard: String?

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
        ScreenScroll {
            VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                if case let .failed(message) = feed?.phase {
                    ErrorStateView(message: message) { Task { await reloadAll() } }
                        .containerRelativeFrame(.vertical) { height, _ in height * 0.8 }
                } else {
                    followedShelf
                    areaRow
                    recommended
                }
            }
            .padding(.vertical, Theme.Metrics.safeV)
            // Watching first: focus starts on a room, not on the area chips above the grid.
            .defaultFocus($focusedCard, defaultCard)
        }
        .ambientBackground()
        .screenID("live")
        // ⏯ refreshes, as in the rest of the app.
        .onPlayPauseCommand { Task { await reloadAll() } }
        .task {
            openLaunchArea()
            if feed == nil {
                let live = services.live
                feed = LiveRoomFeed { page in try await live.recommended(page: page) }
            }
            await feed?.loadIfNeeded()
            if areas == .loading { await loadAreas() }
        }
        .task(id: account.isLoggedIn) { await loadFollowed() }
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
                        .focused($focusedCard, equals: "followed.\(card.roomID)")
                }
            }
        case let .failed(message):
            // The followed list's shape is unverified: when it fails, say so here and keep the rest.
            VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
                SectionHeader(title: "我关注的")
                HStack(spacing: 30) {
                    Label("关注的直播加载失败：\(message)", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("重试") { Task { await loadFollowed() } }
                        .accessibilityIdentifier("live.followedRetry")
                }
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .focusSection()
        }
    }

    private func loadFollowed() async {
        guard account.isLoggedIn else { followed = .hidden; return }
        if case .loaded = followed {} else { followed = .loading }
        do {
            let page = try await services.live.followed(page: 1)
            LiveDirectory.remember(page.rooms)
            followed = .loaded(page.rooms)
        } catch is CancellationError {
        } catch LiveError.loginRequired {
            followed = .hidden
        } catch {
            followed = .failed(liveErrorText(error))
        }
    }

    // MARK: - Areas

    @ViewBuilder private var areaRow: some View {
        switch areas {
        case .loading:
            HStack(spacing: 22) {
                ForEach(0..<7, id: \.self) { _ in Capsule().fill(Theme.Palette.placeholder).frame(width: 170, height: 66) }
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .accessibilityHidden(true)
        case let .loaded(list):
            if !list.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 22) {
                        ForEach(list) { area in
                            Button {
                                navigator?.push(.liveArea(parentID: area.id, areaID: 0, name: area.name))
                            } label: {
                                Label(area.name, systemImage: liveAreaSymbol(area.name))
                            }
                            .buttonStyle(LiveChipStyle())
                            .accessibilityIdentifier("live.area.\(area.id)")
                        }
                    }
                    .padding(.horizontal, Theme.Metrics.safeH)
                    // Room for the focused chip to grow.
                    .padding(.vertical, 24)
                }
                .scrollClipDisabled()
                .padding(.vertical, -24)
                .focusSection()
            }
        case let .failed(message):
            HStack(spacing: 30) {
                Label("分区加载失败：\(message)", systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.secondary)
                Button("重试") { Task { areas = .loading; await loadAreas() } }
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .focusSection()
        }
    }

    private func loadAreas() async {
        do {
            areas = .loaded(try await services.live.areas())
        } catch is CancellationError {
        } catch {
            areas = .failed(liveErrorText(error))
        }
    }

    // MARK: - Recommended

    private var recommended: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            SectionHeader(title: "推荐", note: "按播放键刷新")
            if let feed, !feed.rooms.isEmpty {
                LockupGrid(items: feed.rooms, onNearEnd: { Task { await feed.loadMore() } }) { card in
                    LiveRoomLockup(card: card, section: "recommended") { open(card, in: feed.rooms, section: "recommended") }
                        .focused($focusedCard, equals: "recommended.\(card.roomID)")
                }
                if feed.isLoadingMore { ProgressView().frame(maxWidth: .infinity).padding(40) }
                if feed.needsLoginForMore {
                    HStack(spacing: 30) {
                        Text("扫码登录后可以看到更多直播").font(.callout).foregroundStyle(.secondary)
                        Button("扫码登录") { account.requireLogin() }.primaryAction()
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 24)
                    .focusSection()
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
    }

    /// The first followed room, or else the first recommended one.
    private var defaultCard: String? {
        if case let .loaded(rooms) = followed, let first = rooms.first { return "followed.\(first.roomID)" }
        return feed?.rooms.first.map { "recommended.\($0.roomID)" }
    }

    // MARK: - Actions

    private func open(_ card: LiveRoomCard, in list: [LiveRoomCard], section: String) {
        player.play(LiveDirectory.playRequest(for: card, in: list, sourceID: "\(section).\(card.roomID)"))
    }

    private func reloadAll() async {
        await feed?.reload()
        if case .failed = areas { areas = .loading; await loadAreas() }
        await loadFollowed()
    }

    private func openLaunchArea() {
        guard !openedLaunchArea, let spec = LaunchOptions.value("-liveArea") else { return }
        openedLaunchArea = true
        let ids = spec.split(separator: ":").compactMap { Int($0) }
        guard let parent = ids.first else { return }
        navigator?.push(.liveArea(parentID: parent, areaID: ids.count > 1 ? ids[1] : 0, name: ""))
    }
}
