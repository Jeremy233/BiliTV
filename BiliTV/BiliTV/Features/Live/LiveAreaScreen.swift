import SwiftUI
import BiliKit

/// The rooms of one live area (SPEC 6.13) on the page skeleton of SPEC 3.6: the area's name and the
/// sub-area filter in the control bar, then a 4-column grid. Parent areas have up to a hundred
/// sub-areas on the real service, more than a segmented control holds, so the filter is a menu.
///
/// Bilibili's risk control refuses area lists to logged-out viewers (code -352). The page then says
/// so, with the code, instead of showing an empty grid; nothing here tries to get around it.
struct LiveAreaScreen: View {
    let parentID: Int
    let areaID: Int
    let name: String

    @Environment(\.services) private var services
    @Environment(PlayerCoordinator.self) private var player
    @Environment(AccountStore.self) private var account
    @State private var area: LiveArea?
    /// The sub-area on show; 0 is the whole parent area.
    @State private var subArea: Int
    @State private var feed: LiveRoomFeed?
    @FocusState private var focusedRoom: Int?

    init(parentID: Int, areaID: Int, name: String) {
        self.parentID = parentID
        self.areaID = areaID
        self.name = name
        _subArea = State(initialValue: areaID)
        _area = State(initialValue: LiveDirectory.areas?.first { $0.id == parentID })
    }

    private var title: String { area?.name ?? (name.isEmpty ? "直播分区" : name) }

    private var choices: [Choice<Int>] {
        [Choice(0, "全部")] + (area?.subAreas ?? []).map { Choice($0.id, $0.name) }
    }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                ControlBar {
                    Text(title)
                        .font(Theme.Typography.heroTitle)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                } trailing: {
                    // There from the start, with 全部 until the sub-areas are known: while the rooms
                    // load it holds focus, which would otherwise fall into the sidebar (SPEC 4).
                    // A system menu carries no identifier on tvOS: tests find it by its title.
                    FilterMenuButton(title: "子分区", selection: $subArea, choices: choices, systemImage: "square.grid.2x2")
                }
                content
                    .padding(.horizontal, Theme.Metrics.safeH)
                    // So Up from the grid or a state's button reaches the filter, wherever it sits.
                    .focusSection()
            }
            .padding(.bottom, Theme.Metrics.safeV)
            .defaultFocus($focusedRoom, feed?.rooms.first?.roomID)
        }
        .ambientBackground(intensity: 0.38)
        .onChange(of: subArea) { _, id in select(id) }
        .onPlayPauseCommand { Task { await feed?.reload() } }
        .task {
            if feed == nil { select(subArea) }
            if area == nil {
                let list = try? await services.live.areas()
                if let list { LiveDirectory.areas = list }
                area = list?.first { $0.id == parentID }
            }
        }
        .screenID("liveArea")
    }

    /// Shows a sub-area: a new list, which fades in over the old one (SPEC 3.5).
    private func select(_ id: Int) {
        let live = services.live
        let parent = parentID
        let next = LiveRoomFeed { page in try await live.rooms(parentAreaID: parent, areaID: id, page: page) }
        withAnimation(Theme.Motion.fade) { feed = next }
        Task { await next.loadIfNeeded() }
    }

    // MARK: - Rooms

    @ViewBuilder private var content: some View {
        Group {
            if let feed {
                switch feed.phase {
                case let .refused(code):
                    LiveStateView(title: "分区列表暂时无法获取", message: refusalText(code), systemImage: "hand.raised",
                                  actionTitle: "重试") { Task { await feed.reload() } }
                case let .failed(message):
                    ErrorStateView(message: message) { Task { await feed.reload() } }
                case .loaded where feed.rooms.isEmpty:
                    emptyState
                case _ where !feed.rooms.isEmpty:
                    grid(feed)
                default:
                    GridSkeleton()
                }
            } else {
                GridSkeleton()
            }
        }
        // One list replacing another fades; it does not slide.
        .id(feed.map(ObjectIdentifier.init))
        .transition(.opacity)
    }

    private func grid(_ feed: LiveRoomFeed) -> some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
            LockupGrid(items: feed.rooms, onNearEnd: { Task { await feed.loadMore() } }, prefetch: { $0.lockupCover }) { card in
                LiveRoomLockup(card: card, section: "area") {
                    player.play(LiveDirectory.playRequest(for: card, in: feed.rooms, sourceID: "area.\(card.roomID)"))
                }
                .focused($focusedRoom, equals: card.roomID)
            }
            LoadingMoreRow(isLoading: { feed.isLoadingMore }) { GridSkeleton(rows: 1) }
        }
    }

    /// Nothing live here now. In a sub-area the one thing to do is to look at the whole area.
    @ViewBuilder private var emptyState: some View {
        if subArea != 0 {
            LiveStateView(title: "这个分区现在没有直播", message: "换一个子分区看看，或者过一会儿再来。", actionTitle: "看全部") {
                subArea = 0
            }
        } else {
            LiveStateView(title: "这个分区现在没有直播", message: "过一会儿再来看看。", actionTitle: "刷新") {
                Task { await feed?.reload() }
            }
        }
    }

    private func refusalText(_ code: Int) -> String {
        let reason = "B 站的风控拒绝了分区直播列表的请求（错误码 \(code)）。"
        return account.isLoggedIn ? reason + "可以稍后再试。" : reason + "未登录时常会这样，可以稍后再试，或者先回直播首页看看推荐。"
    }
}
