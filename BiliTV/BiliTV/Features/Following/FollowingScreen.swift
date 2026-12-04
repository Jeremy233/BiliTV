import SwiftUI
import Observation
import BiliKit

/// 动态 (SPEC 6.2) on the page skeleton (SPEC 3.6): the control bar holds 全部 · 视频 · 追番追剧 on
/// the left and 关注列表 on the right. 全部 starts with one row of the people the user follows, the
/// way the Bilibili app shows them: who is live first (正在直播, the ring), then who posted something
/// new (最近更新, the dot), then the rest; under it the feed. 视频 and 追番追剧 are the feed alone, so
/// the segment decides everything under the bar and changing it cross-fades all of it. Two avatar
/// rows pushed the feed off the screen; one keeps its first row in view. Focus starts on the first
/// item under the bar; each segment keeps where focus was.
///
/// Launch arguments: `-followingSegment <all|video|pgc>`; `-followingList` opens the following list.
struct FollowingScreen: View {
    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(PlayerCoordinator.self) private var player
    @Environment(Navigator.self) private var navigator: Navigator?
    @State private var store: FollowingFeedStore?
    @State private var segment = Self.launchSegment
    /// Moves focus; never read in a view (see `FocusTracker`): `tracker` says where focus is.
    @FocusState private var focus: String?
    @State private var tracker = FocusTracker<String>()
    @State private var memory = DiscoverFocusMemory()

    private static let launchSegment = LaunchOptions.value("-followingSegment").flatMap(DynamicFeedType.init) ?? .all
    @MainActor private static var openedLaunchList = false
    private static let segments = [Choice(DynamicFeedType.all, "全部"), Choice(.video, "视频"), Choice(.pgc, "追番追剧")]
    static let segmentsFocus = "following.segments"
    /// 关注列表 at the right of the bar.
    static let controlsFocus = "following.controls"

    private static func isOnTheBar(_ id: String) -> Bool { id == segmentsFocus || id == controlsFocus }

    var body: some View {
        ScrollViewReader { proxy in
            page.modifier(DiscoverBackToTop(memory: memory) {
                discoverScrollToTop(proxy) { focus = store.flatMap { firstItem($0) } }
            })
        }
        .onAppear { tracker.onMove = { old, new in moved(from: old, to: new) } }
    }

    private var page: some View {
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
                    .id(DiscoverLayout.topID)
                    DiscoverCrossFade(key: segment) {
                        if let store { content(store) } else { skeleton }
                    }
                    // Down from the bar: where the user left this segment, else its first item.
                    .modifier(DiscoverDefaultFocus(memory: memory, focus: $focus, entry: { entryFocus }))
                }
                .padding(.bottom, Theme.Metrics.safeV)
            } else {
                LoginRequiredView(message: Self.loginMessage)
                    .containerRelativeFrame(.vertical)
            }
        }
        // Into the page (launch, the sidebar): the first item under the bar.
        .modifier(DiscoverDefaultFocus(memory: memory, focus: $focus, entry: { entryFocus }))
        .ambientBackground(intensity: 0.4)
        .screenID("following")
        .onChange(of: segment) { memory.isWaiting = false }
        .onChange(of: store.flatMap { firstItem($0) }) { _, first in
            // Focus came in before the content did and waited on the bar: it goes to the first item.
            // (Focus is read here, in an action, which costs nothing; never in a view.)
            if let first, memory.isWaiting, focus.map(Self.isOnTheBar) == true { focus = first }
        }
        .task(id: account.isLoggedIn) {
            guard account.isLoggedIn else { store = nil; memory = DiscoverFocusMemory(); return }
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
        memory.last[segment.rawValue] ?? store.flatMap { firstItem($0) }
    }

    /// Where focus went, from the lockups and 关注列表 (the picker does not report: focus on it is
    /// "nowhere tracked", `nil`).
    private func moved(from old: String?, to new: String?) {
        guard let new, new != Self.controlsFocus else {
            // Out of the content, up to the bar or out of the page: Down works out where to go again.
            if let old, old != Self.controlsFocus { memory.leftTheContent() }
            memory.setBelowTheTop(false)
            // Into the page on 关注列表, where the system may put focus when the sidebar closes by
            // itself: on to the first item, as when coming in from the sidebar.
            if new == Self.controlsFocus, old == nil, memory.isWaiting, let first = store.flatMap({ firstItem($0) }) { focus = first }
            return
        }
        memory.isWaiting = false
        memory.last[segment.rawValue] = new
        memory.setBelowTheTop(isBelowTheTop(new))
    }

    /// Focus on a lockup past the first row under the bar: the page has scrolled. Pushed from 首页,
    /// Back goes back there instead.
    private func isBelowTheTop(_ id: String) -> Bool {
        guard !isPushed, let store else { return false }
        let firstRow = segment == .all && !store.people.isEmpty ? store.people.map(\.id)
            : store.feed(segment).items.prefix(4).map(\.followingFocusID)
        return !firstRow.contains(id)
    }

    /// The first lockup under the bar: in 全部 the first person of the row, otherwise the newest item.
    private func firstItem(_ store: FollowingFeedStore) -> String? {
        if segment == .all {
            if let person = store.people.first { return person.id }
            if store.isLoadingPortal { return nil }
        }
        return store.feed(segment).items.first?.followingFocusID
    }

    // MARK: - Content

    @ViewBuilder private func content(_ store: FollowingFeedStore) -> some View {
        let list = store.feed(segment)
        if segment == .all {
            VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                rows(store)
                VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
                    // Under the row the feed needs a name; alone under the bar the segment names it.
                    if !store.people.isEmpty { SectionHeader(title: "最新动态").padding(.horizontal, Theme.Metrics.safeH) }
                    // While the row loads, its skeleton is all: a loading page taller than the screen
                    // would scroll when focus lands on the bar.
                    feed(list, skeleton: store.isLoadingPortal ? .none : .videos)
                }
            }
        } else {
            feed(list)
        }
    }

    /// Before the account's store exists: the shape of 全部.
    @ViewBuilder private var skeleton: some View {
        if segment == .all {
            FollowingAvatarRowSkeleton(title: Self.peopleTitle)
        } else {
            GridSkeleton(rows: 1).padding(.horizontal, Theme.Metrics.safeH)
        }
    }

    /// The row of people. When it fails to load the page goes on without it; the feed below says
    /// why if it fails too.
    @ViewBuilder private func rows(_ store: FollowingFeedStore) -> some View {
        if !store.people.isEmpty {
            people(store.people)
        } else if store.isLoadingPortal {
            FollowingAvatarRowSkeleton(title: Self.peopleTitle)
        }
    }

    private static let peopleTitle = "关注的 UP 主"

    /// Select opens a live room, or the uploader's page.
    private func people(_ people: [FollowingPerson]) -> some View {
        let live = people.filter(\.isLive).count
        let updated = people.filter(\.hasUpdate).count
        let note = [live > 0 ? "\(live) 位正在直播" : nil, updated > 0 ? "\(updated) 位有新动态" : nil].compactMap { $0 }
        return Shelf(Self.peopleTitle, name: "people", note: note.isEmpty ? nil : note.joined(separator: " · "), items: people) { person in
            switch person {
            case let .live(room):
                AvatarLockup(model: AvatarModel(id: String(room.roomID), name: room.streamerName,
                                                avatarURL: discoverSizedImage(room.streamerFace, 300, 300),
                                                subtitle: room.title.discoverNonEmpty ?? room.areaName, isLive: true)) {
                    player.play(.live(roomID: room.roomID, title: room.title, cover: room.cover))
                }
                .focused($focus, equals: person.id)
                .tracksFocus(person.id, in: tracker)
            case let .uploader(up):
                FollowingUploaderLockup(uploader: up) { navigator?.push(.uploader(mid: up.mid, name: up.name)) }
                    .focused($focus, equals: person.id)
                    .tracksFocus(person.id, in: tracker)
            }
        }
    }

    private func feed(_ list: DiscoverPagedList<DynamicItem, String>, skeleton: DiscoverLoadingGrid.Shape = .videos) -> some View {
        DiscoverListState(list: list, emptyTitle: segment == .pgc ? "追的番剧和影视还没有更新" : "关注的 UP 主还没有新动态",
                          emptyMessage: segment == .pgc ? "追番追剧之后，新的一集会出现在这里。" : "关注更多 UP 主，他们的新视频会出现在这里。",
                          loginMessage: Self.loginMessage, skeleton: skeleton) {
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
                .tracksFocus(item.followingFocusID, in: tracker)
        case let .episode(episode):
            FollowingEpisodeLockup(item: item, episode: episode) {
                player.play(.episode(epID: episode.episodeID, seasonID: episode.seasonID, title: item.authorName, cover: episode.cover))
            }
            .focused($focus, equals: item.followingFocusID)
            .tracksFocus(item.followingFocusID, in: tracker)
        case .live:
            // Filtered out by the store: the row of people shows who is live.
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
            Label("关注列表", systemImage: "person.2").reportsFocus()
        }
        .accessibilityIdentifier("following.list")
        .focused($focus, equals: Self.controlsFocus)
        .tracksFocus(Self.controlsFocus, in: tracker)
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

    /// The row of 全部: the live first, then those with something new, then the rest. Someone who
    /// is live is not listed again as an uploader.
    var people: [FollowingPerson] {
        guard let portal else { return [] }
        let live = Set(portal.liveNow.map(\.streamerUID))
        let uploaders = portal.uploaders.filter { !live.contains($0.mid) }
        return portal.liveNow.map(FollowingPerson.live)
            + (uploaders.filter(\.hasUpdate) + uploaders.filter { !$0.hasUpdate }).map(FollowingPerson.uploader)
    }

    func loadPortal() async {
        isLoadingPortal = true
        // Without the rows the page still works; the feed reports problems on its own.
        if let loaded = try? await services.following.portal() { portal = loaded }
        isLoadingPortal = false
    }

    /// The list of one segment, made the first time it is asked for. Live items are left out:
    /// the row of people already shows who is live.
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

/// Someone in the row of 动态: a streamer who is live, or an uploader.
enum FollowingPerson: Identifiable {
    case live(LiveRoomCard)
    case uploader(FollowedUploader)

    /// The lockup's accessibility identifier, which focus is bound to as well.
    var id: String {
        switch self {
        case let .live(room): "live.\(room.roomID)"
        case let .uploader(up): "user.\(up.mid)"
        }
    }

    var isLive: Bool { if case .live = self { true } else { false } }

    var hasUpdate: Bool { if case let .uploader(up) = self { up.hasUpdate } else { false } }
}
