import SwiftUI
import Observation
import BiliKit

/// 动态 (SPEC 6.2), for a signed-in user: who posted something new (最近更新) and who is live
/// (正在直播) as avatar rows, then 全部 · 视频 · 追番追剧 over the endless feed. Focus starts on the
/// newest item, so it is one press from playing; the rows are a few presses up. Each segment keeps
/// its items and where focus was. The 关注列表 button sits at the top right.
///
/// Launch arguments: `-followingSegment <all|video|pgc>`; `-followingList` opens the following list.
struct FollowingScreen: View {
    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(PlayerCoordinator.self) private var player
    @Environment(Navigator.self) private var navigator: Navigator?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var store: DynamicsStore?
    @State private var segment = Self.launchSegment
    /// The segment on screen; follows `segment` with the animation.
    @State private var shown = Self.launchSegment
    @State private var direction: CGFloat = 1
    @State private var lastFocus: [DynamicFeedType: String] = [:]
    @State private var openedLaunchList = false
    @State private var scrolled = false
    @FocusState private var focus: String?

    private static let launchSegment = LaunchOptions.value("-followingSegment").flatMap(DynamicFeedType.init) ?? .all
    private static let segments = [Choice(DynamicFeedType.all, "全部"), Choice(.video, "视频"), Choice(.pgc, "追番追剧")]

    var body: some View {
        ScreenScroll {
            Group {
                if !account.isLoggedIn {
                    signedOut
                } else if let store {
                    content(store)
                } else {
                    VStack(alignment: .leading, spacing: 48) {
                        AvatarRowSkeleton(title: "最近更新")
                        GridSkeleton().padding(.horizontal, Theme.Metrics.safeH)
                    }
                }
            }
            .padding(.vertical, Theme.Metrics.safeV)
            .tracksScroll($scrolled)
        }
        // Into the screen (launch, the sidebar): the newest item, or where the user left.
        .defaultFocus($focus, lastFocus[shown] ?? store?.feed(shown).items.first?.focusID, priority: .userInitiated)
        .topEdgeShade(scrolled)
        .ambientBackground(intensity: 0.4)
        .screenID("following")
        .onChange(of: segment) { old, new in
            let order = Self.segments.map(\.value)
            direction = (order.firstIndex(of: new) ?? 0) >= (order.firstIndex(of: old) ?? 0) ? 1 : -1
            withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.6)) { shown = new }
        }
        .onChange(of: focus) { _, id in
            if let id, store?.feed(shown).items.contains(where: { $0.focusID == id }) == true { lastFocus[shown] = id }
        }
        .task(id: account.isLoggedIn) {
            guard account.isLoggedIn else { store = nil; lastFocus = [:]; return }
            if store == nil { store = DynamicsStore(services) }
            await store?.loadPortal()
        }
        .task {
            if LaunchOptions.flag("-followingList"), !openedLaunchList {
                openedLaunchList = true
                navigator?.push(.followingList)
            }
        }
    }

    // MARK: - Signed in

    private func content(_ store: DynamicsStore) -> some View {
        VStack(alignment: .leading, spacing: 48) {
            rows(store)
            GlassSegmented(selection: $segment, choices: Self.segments)
                .fixedSize()
                .padding(.horizontal, Theme.Metrics.safeH)
                .focusSection()
            ZStack(alignment: .topLeading) {
                feed(store.feed(shown))
                    .id(shown)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .offset(x: 46 * direction).combined(with: .opacity), removal: .opacity))
            }
            // Down from the picker: where the user left this segment, else its newest item.
            .defaultFocus($focus, lastFocus[shown] ?? store.feed(shown).items.first?.focusID, priority: .userInitiated)
        }
    }

    @ViewBuilder private func rows(_ store: DynamicsStore) -> some View {
        if let portal = store.portal {
            if portal.uploaders.isEmpty {
                listButton
            } else {
                uploaders(portal.uploaders)
            }
            if !portal.liveNow.isEmpty { live(portal.liveNow) }
        } else if store.isLoadingPortal {
            AvatarRowSkeleton(title: "最近更新")
        } else {
            // The rows failed to load; the feed below says why if it fails too.
            listButton
        }
    }

    /// Followed uploaders, those with something new first, each with the dot when it has.
    private func uploaders(_ all: [FollowedUploader]) -> some View {
        let updated = all.filter(\.hasUpdate)
        let ordered = updated + all.filter { !$0.hasUpdate }
        return Shelf("最近更新", name: "uploaders", note: updated.isEmpty ? nil : "\(updated.count) 位有新动态", items: ordered) { up in
            let id = "user.\(up.mid)"
            AvatarLockup(model: AvatarModel(id: String(up.mid), name: up.name, avatarURL: sizedImage(up.face, 300, 300))) {
                navigator?.push(.uploader(mid: up.mid, name: up.name))
            }
            .overlay(alignment: .topLeading) {
                if up.hasUpdate { UpdateDot(avatarSize: 150, isLifted: focus == id) }
            }
            .focused($focus, equals: id)
        }
        // The button shares the shelf's title line, at the right.
        .overlay(alignment: .topTrailing) { listButton.offset(y: -14) }
    }

    private var listButton: some View {
        Button { navigator?.push(.followingList) } label: {
            Label("关注列表", systemImage: "person.2")
        }
        .accessibilityIdentifier("following.list")
        .padding(.horizontal, Theme.Metrics.safeH)
        // As wide as the screen, so Up reaches it from anywhere in the row below.
        .frame(maxWidth: .infinity, alignment: .trailing)
        .focusSection()
    }

    /// Followed streamers who are live now, with the turning ring. Select opens the room.
    private func live(_ rooms: [LiveRoomCard]) -> some View {
        Shelf("正在直播", name: "live", note: "\(rooms.count) 位", items: rooms) { room in
            AvatarLockup(model: AvatarModel(id: String(room.roomID), name: room.streamerName,
                                            avatarURL: sizedImage(room.streamerFace, 300, 300),
                                            subtitle: room.title.nilIfEmpty ?? room.area, isLive: true)) {
                player.play(.live(roomID: room.roomID, title: room.title, cover: room.cover))
            }
            .focused($focus, equals: "live.\(room.roomID)")
        }
    }

    private func feed(_ list: PagedList<DynamicItem, String>) -> some View {
        ListStateView(list: list, emptyTitle: shown == .pgc ? "追的番剧和影视还没有更新" : "关注的 UP 主还没有新动态",
                      emptyMessage: shown == .pgc ? "追番追剧之后，新的一集会出现在这里。" : "关注更多 UP 主，他们的新视频会出现在这里。",
                      loginMessage: Self.loginMessage) {
            LockupGrid(items: list.items, onNearEnd: { Task { await list.loadMore() } }) { item in
                lockup(item, in: list.items)
            }
            .padding(.horizontal, Theme.Metrics.safeH)
        }
        .settledTask { await list.loadIfNeeded() }
    }

    @ViewBuilder private func lockup(_ item: DynamicItem, in items: [DynamicItem]) -> some View {
        switch item.content {
        case let .video(card):
            VideoLockup(model: LockupModel(card, meta: DynamicTime.spaced(item.publishedText))) { play(card, in: items) }
                .videoContextMenu(card)
                .onPlayPauseCommand { play(card, in: items) }
                .focused($focus, equals: item.focusID)
        case let .episode(episode):
            EpisodeUpdateLockup(item: item, episode: episode) {
                player.play(.episode(epID: episode.episodeID, seasonID: episode.seasonID, title: item.authorName, cover: episode.cover))
            }
            .focused($focus, equals: item.focusID)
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

    // MARK: - Signed out

    private static let loginMessage = "登录后，关注的 UP 主发布的视频、正在直播的主播和追番的更新都会按时间排在这里。"

    private var signedOut: some View {
        LoginRequiredView(message: Self.loginMessage)
            .containerRelativeFrame(.vertical)
    }
}

/// The feed's lists and rows for one signed-in session.
@MainActor @Observable
final class DynamicsStore {
    private(set) var portal: DynamicPortal?
    private(set) var isLoadingPortal = true
    @ObservationIgnored private let services: AppServices
    @ObservationIgnored private var feeds: [DynamicFeedType: PagedList<DynamicItem, String>] = [:]

    init(_ services: AppServices) { self.services = services }

    func loadPortal() async {
        isLoadingPortal = true
        // Without the rows the screen still works; the feed reports problems on its own.
        if let loaded = try? await services.following.portal() { portal = loaded }
        isLoadingPortal = false
    }

    /// The list of one segment, made the first time it is asked for. Live items are left out:
    /// the 正在直播 row already shows who is live.
    func feed(_ type: DynamicFeedType) -> PagedList<DynamicItem, String> {
        if let list = feeds[type] { return list }
        let services = services
        let list = PagedList<DynamicItem, String> { offset in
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

enum DynamicTime {
    /// The feed's time text with a space between digits and Chinese ("8分钟前" → "8 分钟前").
    static func spaced(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return trimmed
            .replacing(#/(\d)(\p{Han})/#) { "\($0.1) \($0.2)" }
            .replacing(#/(\p{Han})(\d)/#) { "\($0.1) \($0.2)" }
    }
}
