import SwiftUI
import Observation
import BiliKit

/// 动态 (SPEC 6.2) on the page skeleton (SPEC 3.6): the control bar holds 全部 · 视频 · 追番追剧 on
/// the left and 关注列表 on the right. 全部 starts with who posted something new (最近更新) and who
/// is live (正在直播) as avatar rows, then the feed; 视频 and 追番追剧 are the feed alone, so the
/// segment decides everything under the bar and changing it cross-fades all of it. Focus starts on
/// the first item under the bar; each segment keeps where focus was.
///
/// Launch arguments: `-followingSegment <all|video|pgc>`; `-followingList` opens the following list.
struct FollowingScreen: View {
    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(PlayerCoordinator.self) private var player
    @Environment(Navigator.self) private var navigator: Navigator?
    @State private var store: FollowingFeedStore?
    @State private var segment = Self.launchSegment
    @State private var lastFocus: [DynamicFeedType: String] = [:]
    @State private var entry = DiscoverEntryFocus()
    @FocusState private var focus: String?

    private static let launchSegment = LaunchOptions.value("-followingSegment").flatMap(DynamicFeedType.init) ?? .all
    @MainActor private static var openedLaunchList = false
    private static let segments = [Choice(DynamicFeedType.all, "全部"), Choice(.video, "视频"), Choice(.pgc, "追番追剧")]
    static let segmentsFocus = "following.segments"

    var body: some View {
        ScreenScroll {
            if account.isLoggedIn {
                VStack(alignment: .leading, spacing: DiscoverLayout.belowControlBar) {
                    ControlBar {
                        // Pushed from 首页 the page has no sidebar pill to name it.
                        if isPushed { DiscoverPageTitle(title: "动态").padding(.trailing, 16) }
                        GlassSegmented(selection: $segment, choices: Self.segments)
                            .fixedSize()
                            .focused($focus, equals: Self.segmentsFocus)
                    } trailing: {
                        listButton
                    }
                    DiscoverCrossFade(key: segment) {
                        if let store { content(store) } else { skeleton }
                    }
                    // Down from the bar: where the user left this segment, else its first item.
                    .defaultFocus($focus, entryFocus, priority: .userInitiated)
                }
                .padding(.bottom, Theme.Metrics.safeV)
            } else {
                LoginRequiredView(message: Self.loginMessage)
                    .containerRelativeFrame(.vertical)
            }
        }
        // Into the page (launch, the sidebar): the first item under the bar.
        .defaultFocus($focus, entryFocus, priority: .userInitiated)
        .ambientBackground(intensity: 0.4)
        .screenID("following")
        .onChange(of: segment) { entry.userMoved() }
        .onChange(of: focus) { _, id in
            guard let id, id != Self.segmentsFocus else { return }
            entry.userMoved()
            lastFocus[segment] = id
        }
        .onChange(of: store.flatMap { firstItem($0) }) { _, first in
            // Focus came in before the content did and waited on the bar: it goes to the first item.
            if let first, entry.isWaiting, focus == Self.segmentsFocus { focus = first }
        }
        .task(id: account.isLoggedIn) {
            guard account.isLoggedIn else { store = nil; lastFocus = [:]; return }
            if store == nil { store = FollowingFeedStore(services) }
            guard let store else { return }
            // The feed loads at once, beside the rows, not after the settle delay.
            let feed = store.feed(segment)
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await feed.loadIfNeeded() }
                group.addTask { await store.loadPortal() }
            }
        }
        .task {
            // Once per launch: the root's state does not survive the tab view re-creating it.
            if LaunchOptions.flag("-followingList"), !Self.openedLaunchList {
                Self.openedLaunchList = true
                navigator?.push(ListRoute())
            }
        }
        .navigationDestination(for: ListRoute.self) { _ in FollowingListScreen().environment(navigator) }
    }

    /// On the stack of another tab: 首页's 关注更新 opens this page with "全部".
    private var isPushed: Bool { navigator.map { $0.tab != .following } ?? false }

    private var entryFocus: String? {
        lastFocus[segment] ?? store.flatMap { firstItem($0) }
    }

    /// The first lockup under the bar: in 全部 the first avatar of the rows, otherwise the newest item.
    private func firstItem(_ store: FollowingFeedStore) -> String? {
        if segment == .all, let portal = store.portal {
            if let up = Self.ordered(portal.uploaders).first { return "user.\(up.mid)" }
            if let room = portal.liveNow.first { return "live.\(room.roomID)" }
        }
        if segment == .all, store.isLoadingPortal { return nil }
        return store.feed(segment).items.first?.followingFocusID
    }

    // MARK: - Content

    @ViewBuilder private func content(_ store: FollowingFeedStore) -> some View {
        let list = store.feed(segment)
        if segment == .all {
            VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                rows(store)
                VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
                    // Under the rows the feed needs a name; alone under the bar the segment names it.
                    if store.hasRows { SectionHeader(title: "最新动态").padding(.horizontal, Theme.Metrics.safeH) }
                    feed(list)
                }
            }
        } else {
            feed(list)
        }
    }

    /// Before the account's store exists: the shape of 全部.
    private var skeleton: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
            if segment == .all { FollowingAvatarRowSkeleton(title: "最近更新") }
            GridSkeleton().padding(.horizontal, Theme.Metrics.safeH)
        }
    }

    /// The avatar rows. When they fail to load the page goes on without them; the feed below says
    /// why if it fails too.
    @ViewBuilder private func rows(_ store: FollowingFeedStore) -> some View {
        if let portal = store.portal {
            if !portal.uploaders.isEmpty { uploaders(portal.uploaders) }
            if !portal.liveNow.isEmpty { live(portal.liveNow) }
        } else if store.isLoadingPortal {
            FollowingAvatarRowSkeleton(title: "最近更新")
        }
    }

    /// Those with something new first.
    private static func ordered(_ all: [FollowedUploader]) -> [FollowedUploader] {
        all.filter(\.hasUpdate) + all.filter { !$0.hasUpdate }
    }

    /// Followed uploaders, each with the dot when they posted something new. Select opens the uploader.
    private func uploaders(_ all: [FollowedUploader]) -> some View {
        let updated = all.filter(\.hasUpdate).count
        return Shelf("最近更新", name: "uploaders", note: updated == 0 ? nil : "\(updated) 位有新动态", items: Self.ordered(all)) { up in
            let id = "user.\(up.mid)"
            AvatarLockup(model: AvatarModel(id: String(up.mid), name: up.name, avatarURL: discoverSizedImage(up.face, 300, 300))) {
                navigator?.push(.uploader(mid: up.mid, name: up.name))
            }
            .overlay(alignment: .topLeading) {
                if up.hasUpdate { FollowingUpdateDot(avatarSize: 150, isLifted: focus == id) }
            }
            .focused($focus, equals: id)
        }
    }

    /// Followed streamers who are live now. Select opens the room.
    private func live(_ rooms: [LiveRoomCard]) -> some View {
        Shelf("正在直播", name: "live", note: "\(rooms.count) 位", items: rooms) { room in
            AvatarLockup(model: AvatarModel(id: String(room.roomID), name: room.streamerName,
                                            avatarURL: discoverSizedImage(room.streamerFace, 300, 300),
                                            subtitle: room.title.discoverNonEmpty ?? room.areaName, isLive: true)) {
                player.play(.live(roomID: room.roomID, title: room.title, cover: room.cover))
            }
            .focused($focus, equals: "live.\(room.roomID)")
        }
    }

    private func feed(_ list: DiscoverPagedList<DynamicItem, String>) -> some View {
        DiscoverListState(list: list, emptyTitle: segment == .pgc ? "追的番剧和影视还没有更新" : "关注的 UP 主还没有新动态",
                          emptyMessage: segment == .pgc ? "追番追剧之后，新的一集会出现在这里。" : "关注更多 UP 主，他们的新视频会出现在这里。",
                          loginMessage: Self.loginMessage) {
            LockupGrid(items: list.items, onNearEnd: { Task { await list.loadMore() } }, prefetch: \.followingCoverURL) { item in
                lockup(item, in: list.items)
            }
            .padding(.horizontal, Theme.Metrics.safeH)
        }
        .discoverSettledTask(id: segment) { await list.loadIfNeeded() }
    }

    @ViewBuilder private func lockup(_ item: DynamicItem, in items: [DynamicItem]) -> some View {
        switch item.content {
        case let .video(card):
            // The uploader, then when it was posted (SPEC 6.2).
            VideoLockup(model: LockupModel(card, meta: item.publishedText.discoverNonEmpty?.discoverSpacedNumbers)) { play(card, in: items) }
                .videoContextMenu(card)
                .onPlayPauseCommand { play(card, in: items) }
                .focused($focus, equals: item.followingFocusID)
        case let .episode(episode):
            FollowingEpisodeLockup(item: item, episode: episode) {
                player.play(.episode(epID: episode.episodeID, seasonID: episode.seasonID, title: item.authorName, cover: episode.cover))
            }
            .focused($focus, equals: item.followingFocusID)
        case .live:
            // Filtered out by the store: the 正在直播 row shows who is live.
            EmptyView()
        }
    }

    /// Plays `card`; the videos after it in the feed follow.
    private func play(_ card: VideoCard, in items: [DynamicItem]) {
        let videos = items.compactMap { if case let .video(c) = $0.content { c } else { nil } }
        let next = videos.firstIndex(of: card).map { Array(videos[(videos.index(after: $0))...].prefix(20)) } ?? []
        player.play(.video(card, queue: next))
    }

    // MARK: - The following list

    /// 关注列表, pushed with this tab's navigator handed over. A view pushed for a shared `Route`
    /// does not see the navigator the shell sets on the stack, so from the list nothing could be
    /// opened; a destination registered here passes it on. `Route.followingList` still works for
    /// opening the list (设置 uses it).
    struct ListRoute: Hashable {}

    private var listButton: some View {
        Button { navigator?.push(ListRoute()) } label: {
            Label("关注列表", systemImage: "person.2")
        }
        .accessibilityIdentifier("following.list")
    }

    private static let loginMessage = "登录后，关注的 UP 主发布的新视频、正在直播的主播和追番的更新，都会按时间排在这里。"
}

/// The feed's lists and rows for one signed-in session.
@MainActor @Observable
final class FollowingFeedStore {
    private(set) var portal: DynamicPortal?
    private(set) var isLoadingPortal = true
    @ObservationIgnored private let services: AppServices
    @ObservationIgnored private var feeds: [DynamicFeedType: DiscoverPagedList<DynamicItem, String>] = [:]

    init(_ services: AppServices) { self.services = services }

    /// Whether 全部 shows avatar rows above the feed (or their skeleton).
    var hasRows: Bool {
        if let portal { return !portal.uploaders.isEmpty || !portal.liveNow.isEmpty }
        return isLoadingPortal
    }

    func loadPortal() async {
        isLoadingPortal = true
        // Without the rows the page still works; the feed reports problems on its own.
        if let loaded = try? await services.following.portal() { portal = loaded }
        isLoadingPortal = false
    }

    /// The list of one segment, made the first time it is asked for. Live items are left out:
    /// the 正在直播 row already shows who is live.
    func feed(_ type: DynamicFeedType) -> DiscoverPagedList<DynamicItem, String> {
        if let list = feeds[type] { return list }
        let services = services
        let list = DiscoverPagedList<DynamicItem, String> { offset in
            let page = try await services.following.feed(type, offset: offset)
            if offset == nil, type == .all, let baseline = page.updateBaseline {
                FollowingBadge.shared.markSeen(baseline)
            }
            return (page.items.filter { if case .live = $0.content { false } else { true } }, page.nextOffset)
        }
        feeds[type] = list
        return list
    }
}
