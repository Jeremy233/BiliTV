import SwiftUI
import BiliKit

/// 分区 (SPEC 6.4): 超高清 and 视频播客, then the 30 zones in the site's order, five tiles to a row,
/// starting where a control bar would be. Select opens the zone's feed. The page has no artwork, so
/// it stays dark (SPEC 3.4).
///
/// Launch argument: `-zoneSpecial <hd|video_podcast>` opens a special page; a zone opens with
/// `-route zone:<tid>`.
struct ZonesScreen: View {
    @Environment(Navigator.self) private var navigator: Navigator?
    @Environment(AmbientLight.self) private var ambient: AmbientLight?
    /// Moves focus; never read in a view (see `FocusTracker`): `tracker` says where focus is.
    @FocusState private var focus: String?
    @State private var tracker = FocusTracker<String>()
    @State private var memory = DiscoverFocusMemory()

    private static let columns = 5

    var body: some View {
        ScrollViewReader { proxy in
            page.modifier(DiscoverBackToTop(memory: memory) {
                discoverScrollToTop(proxy) { focus = ZonesEntry.all.first?.id }
            })
        }
        .onAppear {
            // Below the first row of tiles, Back goes to the first tile first.
            tracker.onMove = { [memory] _, new in
                memory.setBelowTheTop(new.map { id in !ZonesEntry.all.prefix(Self.columns).contains { $0.id == id } } ?? false)
            }
        }
    }

    private var page: some View {
        ScreenScroll {
            // Tiles have no captions, so they stand as far apart down as across. All 32 are built with
            // the page: in a lazy grid, Back from a lower row scrolled the focused tile away with its
            // row, focus went with it, and none was left to go to the first tile.
            EagerColumns(columns: Self.columns, width: ZonesTile.size.width, rowSpacing: Theme.Metrics.gutter) {
                ForEach(ZonesEntry.all) { entry in
                    ZonesTile(entry: entry) { navigator?.push(ZoneRoute(entry: entry)) }
                        .focused($focus, equals: entry.id)
                        .tracksFocus(entry.id, in: tracker)
                }
            }
            .focusSection()
            .padding(.horizontal, Theme.Metrics.safeH)
            .padding(.top, Theme.Metrics.controlBarTop)
            .id(DiscoverLayout.topID)
            .padding(.bottom, Theme.Metrics.safeV)
        }
        .ambientBackground(intensity: 0)
        .screenID("zones")
        // The light of the last page goes out here, so a zone opens dark and takes its own colour.
        .onAppear { ambient?.clear() }
        .navigationDestination(for: ZoneRoute.self) { route in
            Group {
                switch route.entry {
                case let .special(special): ZoneScreen(special: special)
                case let .zone(zone): ZoneScreen(id: zone.tid, name: zone.name)
                }
            }
            .environment(navigator)
        }
        .task {
            // Once per launch: the root's state does not survive the tab view re-creating it.
            guard !Self.openedLaunchSpecial, let route = LaunchOptions.value("-zoneSpecial"),
                  let special = ZoneSpecial.all.first(where: { $0.route == route }) else { return }
            Self.openedLaunchSpecial = true
            navigator?.push(ZoneRoute(entry: .special(special)))
        }
    }

    @MainActor private static var openedLaunchSpecial = false

    /// A tile's page, pushed with this tab's navigator handed over: a view pushed for a shared
    /// `Route` does not see the navigator the shell sets on the stack, so its video menu could
    /// not open an uploader or a detail page. `Route.zone` still opens a zone from elsewhere.
    struct ZoneRoute: Hashable {
        let entry: ZonesEntry
    }
}

/// One zone's feed, or a special page's list: the name in the control bar's place, then four
/// columns of videos that go on as the user scrolls. A zone sorts by 推荐 (its feed, endless) or 最热
/// (its ranking, the hundred hottest videos of the last days): the menu at the right of the bar,
/// and changing it cross-fades the grid. The site has hidden the sub-zones and the feed refuses
/// their ids, so there is no sub-zone choice (SPEC 6.4); nor is there a 最新, which no endpoint
/// answers for the new zone ids. A special page keeps its own order.
///
/// Launch argument: `-zoneOrder hottest` opens a zone sorted by 最热.
struct ZoneScreen: View {
    let id: Int
    let name: String
    private var special: ZoneSpecial?

    enum Order: String, Hashable {
        case recommended, hottest
    }

    @Environment(\.services) private var services
    @Environment(PlayerCoordinator.self) private var player
    @Environment(FollowStore.self) private var follows
    @State private var order = LaunchOptions.value("-zoneOrder").flatMap(Order.init) ?? .recommended
    @State private var lists: [Order: DiscoverPagedList<VideoCard, Int>] = [:]
    @FocusState private var focus: String?

    init(id: Int, name: String) {
        self.id = id
        self.name = name
    }

    init(special: ZoneSpecial) {
        id = 0
        name = special.name
        self.special = special
    }

    private var entry: ZonesEntry? {
        if let special { return .special(special) }
        return Zone.all.first { $0.tid == id }.map(ZonesEntry.zone)
    }

    private var title: String { name.discoverNonEmpty ?? entry?.name ?? "分区" }

    private var note: String? {
        if special == .ultraHD { return "站方精选的 4K 视频" }
        if special == .videoPodcast { return "最新的视频播客在最前" }
        return nil
    }

    private static let orders = [Choice(Order.recommended, "推荐"), Choice(.hottest, "最热")]

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: DiscoverLayout.belowControlBar) {
                ControlBar {
                    DiscoverPageTitle(title: title, note: note)
                } trailing: {
                    if special == nil {
                        FilterMenuButton(title: "排序", selection: $order, choices: Self.orders, systemImage: "arrow.up.arrow.down")
                            .accessibilityIdentifier("zone.order")
                    }
                }
                DiscoverCrossFade(key: order) {
                    if let list = lists[order] {
                        DiscoverListState(list: list, emptyTitle: "这里暂时没有视频", emptyMessage: "过一会儿再来看看，或者换个分区。", holdsFocusWhileLoading: true) {
                            DiscoverVideoGrid(items: list.items, card: { $0 }, focus: $focus, onNearEnd: { Task { await list.loadMore() } },
                                              model: { LockupModel($0, isFollowed: follows.isFollowed($0.ownerMID)) }, play: play)
                        }
                    } else {
                        DiscoverLoadingGrid(holdsFocus: true).padding(.horizontal, Theme.Metrics.safeH)
                    }
                }
            }
            .padding(.bottom, Theme.Metrics.safeV)
        }
        .ambientBackground(intensity: 0.4)
        .screenID("zone")
        .task(id: order) {
            if lists[order] == nil { lists[order] = makeList(order) }
            await lists[order]?.loadIfNeeded()
        }
    }

    private func makeList(_ order: Order) -> DiscoverPagedList<VideoCard, Int> {
        let services = services, special = special, tid = id, ranking = RankingTab(name: title, route: "zone\(id)", kind: .videos(tid: id))
        return DiscoverPagedList { page in
            if let special {
                let result = try await services.zones.videos(special: special, page: page ?? 1)
                return (result.cards, result.nextPage)
            }
            switch order {
            case .recommended:
                let result = try await services.zones.videos(zone: tid, page: page ?? 1)
                return (result.cards, result.nextPage)
            case .hottest:
                // The ranking of the zone (x/web-interface/ranking/v2 answers for every zone id).
                guard case let .videos(cards) = try await services.popular.ranking(ranking) else { return ([], nil) }
                return (cards, nil)
            }
        }
    }

    private func play(_ card: VideoCard, after cards: [VideoCard]) {
        let next = cards.firstIndex(of: card).map { Array(cards[(cards.index(after: $0))...].prefix(20)) } ?? []
        player.open(.video(card, queue: next))
    }
}
