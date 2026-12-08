import SwiftUI
import Observation
import BiliKit

/// The results for one keyword (SPEC 6.5): the control bar (the kinds of result on the left; for 视频
/// the sort and duration menus on the right) over the grid of the chosen kind, which fades into the
/// next when the kind changes. Each kind keeps its pages and the result that last had focus: coming
/// down from the keyboard or from the control bar lands there, or on the first result.
struct SearchResultsView: View {
    let session: SearchSession
    @Binding var segment: SearchSegment
    /// A result is being opened; the keyword goes into the history.
    let onOpen: () -> Void
    /// Search for another word; empty clears the field.
    let onPick: (String) -> Void

    @Environment(PlayerCoordinator.self) private var player
    @Environment(Navigator.self) private var navigator: Navigator?
    @Environment(FollowStore.self) private var follows
    /// Moves focus; never read (see `FocusTracker`): `tracker` says where focus is.
    @FocusState private var focused: String?
    @State private var tracker = FocusTracker<String>()
    /// Whether focus is on a result. Read only by `SearchEntryFocus` and `SearchBackToKinds`, never by
    /// this body.
    @State private var place = SearchResultsPlace()

    /// The focus value of the kinds of result on the control bar.
    private static let kinds = "search.kinds"

    private static let durations: [Choice<VideoSearchDuration>] = [
        Choice(.all, "全部"), Choice(.under10, "10 分钟以下"), Choice(.from10To30, "10 到 30 分钟"),
        Choice(.from30To60, "30 到 60 分钟"), Choice(.over60, "60 分钟以上"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 44) {
            SearchControlBar {
                GlassSegmented(selection: $segment, choices: SearchSegment.allCases.map { Choice($0, $0.title) })
                    .frame(width: SearchControlBarMetrics.segmentedWidth)
                    .focused($focused, equals: Self.kinds)
            } trailing: {
                if segment == .video {
                    FilterMenuButton(title: "排序", selection: Binding(get: { session.order }, set: {
                        session.filterVideos(order: $0, duration: session.duration)
                    }), choices: VideoSearchOrder.allCases.map { Choice($0, $0.title) })
                    FilterMenuButton(title: "时长", selection: Binding(get: { session.duration }, set: {
                        session.filterVideos(order: session.order, duration: $0)
                    }), choices: Self.durations, systemImage: "clock")
                }
            }
            // The menus fade with the videos they sort.
            .animation(Theme.Motion.fade, value: segment)
            ZStack(alignment: .topLeading) {
                content
                    .id(segment)
                    .transition(.opacity)
            }
            .animation(Theme.Motion.fade, value: segment)
            // Down from the control bar lands where this kind was left.
            .modifier(SearchEntryFocus(place: place, focus: $focused, entry: entryPoint))
        }
        // Down from the keyboard skips the control bar and lands on a result.
        .modifier(SearchEntryFocus(place: place, focus: $focused, entry: entryPoint))
        .modifier(SearchBackToKinds(place: place) { focused = Self.kinds })
        // Remembered as focus leaves the results (for the control bar, a menu, the player), not at
        // every move between them, which would rebuild the results each time. Set again for each
        // keyword: the reaction belongs to the session on screen.
        .onChange(of: ObjectIdentifier(session), initial: true) {
            tracker.onMove = { [session, place] old, new in
                if new == nil, let old { session.lastFocused[segment] = old }
                if place.isInResults != (new != nil) { place.isInResults = new != nil }
            }
        }
    }

    // MARK: - Content

    @ViewBuilder private var content: some View {
        switch segment {
        case .all: overview
        case .video: grid(session.videos, prefetch: { $0.coverURL(width: 672, height: 378) }) { videoLockup($0) }
        case .bangumi: grid(session.bangumi, columns: 6, aspect: 1.5, prefetch: Self.posterURL) { poster($0) }
        case .film: grid(session.films, columns: 6, aspect: 1.5, prefetch: Self.posterURL) { poster($0) }
        case .live: grid(session.live, prefetch: { $0.coverURL(width: 672, height: 378) }) { liveLockup($0) }
        case .user: grid(session.users, columns: 6, aspect: 1, pixels: 320, prefetch: Self.avatarURL) { uploaderCard($0) }
        }
    }

    /// 综合: matching uploaders, then a row of seasons, then the videos.
    @ViewBuilder private var overview: some View {
        let list = session.overview, extras = session.overviewExtras
        Group {
            switch list.phase {
            case .idle, .loading:
                GridSkeleton().padding(.horizontal, Theme.Metrics.safeH)
            case .failed(let message):
                ErrorStateView(message: message) { Task { await list.reload() } }
            case .loaded where list.items.isEmpty && extras.users.isEmpty && extras.seasons.isEmpty:
                noResults
            case .loaded:
                VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                    if !extras.users.isEmpty {
                        Shelf("UP 主", name: "users", items: extras.users) { uploaderCard($0) }
                    }
                    if !extras.seasons.isEmpty {
                        Shelf("番剧影视", name: "seasons", items: extras.seasons) { poster($0) }
                    }
                    if !list.items.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
                            if !extras.users.isEmpty || !extras.seasons.isEmpty { SectionHeader(title: "视频") }
                            // Built with the page, under the shelves: Down pressed quickly from the
                            // top found no row built below the grid's first one (see `eager`).
                            LockupGrid(items: list.items, onNearEnd: { Task { await list.loadMore() } },
                                       prefetch: { $0.coverURL(width: 672, height: 378) }, eager: true) { videoLockup($0) }
                        }
                        .padding(.horizontal, Theme.Metrics.safeH)
                    }
                }
            }
        }
        .animation(Theme.Motion.fade, value: list.phase)
        .task(id: ObjectIdentifier(list)) { await list.loadIfNeeded() }
    }

    private func grid<Item: Identifiable & Sendable, Cell: View>(
        _ list: SearchPagedList<Item, Int>, columns: Int = 4, aspect: CGFloat = 9 / 16, pixels: Int? = nil,
        prefetch: @escaping (Item) -> URL?,
        @ViewBuilder cell: @escaping (Item) -> Cell
    ) -> some View {
        Group {
            switch list.phase {
            case .idle, .loading:
                GridSkeleton(columns: columns, aspect: aspect).padding(.horizontal, Theme.Metrics.safeH)
            case .failed(let message):
                ErrorStateView(message: message) { Task { await list.reload() } }
            case .loaded where list.items.isEmpty:
                noResults
            case .loaded:
                // Built with the page: Back from deep in a lazy grid scrolled the focused result away
                // as the system took the page to its top, focus went with it, and nothing had focus.
                LockupGrid(items: list.items, columns: columns, onNearEnd: { Task { await list.loadMore() } }, prefetch: prefetch,
                           // The size the cell's own picture is decoded to, or the prefetch is of no use to it.
                           prefetchPixels: pixels ?? (columns == 4 ? 840 : 780), eager: true, content: cell)
                    .padding(.horizontal, Theme.Metrics.safeH)
            }
        }
        .animation(Theme.Motion.fade, value: list.phase)
        // A new sort order or filter replaces the list, which then loads itself.
        .task(id: ObjectIdentifier(list)) { await list.loadIfNeeded() }
    }

    /// Nothing found: say so, and offer to start over with another word.
    private var noResults: some View {
        ContentUnavailableView {
            Label("没有找到「\(session.keyword)」", systemImage: "magnifyingglass")
        } description: {
            Text("换个关键词试试。")
        } actions: {
            Button("重新输入") { onPick("") }
                .accessibilityIdentifier("search.retype")
        }
        .frame(maxWidth: .infinity, minHeight: 420)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search.noResults")
    }

    // MARK: - Cards

    private func videoLockup(_ card: VideoCard) -> some View {
        VideoLockup(model: LockupModel(card, isFollowed: follows.isFollowed(card.ownerMID))) { play(card) }
            .onPlayPauseCommand { play(card) }
            .videoContextMenu(card)
            .focused($focused, equals: "video.\(card.bvid)")
            .tracksFocus("video.\(card.bvid)", in: tracker)
    }

    private func poster(_ season: SeasonResult) -> some View {
        PosterLockup(model: Self.posterModel(season)) {
            onOpen()
            navigator?.push(.season(.season(season.seasonID)))
        }
        .focused($focused, equals: "season.\(season.seasonID)")
        .tracksFocus("season.\(season.seasonID)", in: tracker)
    }

    private func liveLockup(_ room: LiveRoomCard) -> some View {
        VideoLockup(model: Self.liveModel(room)) { play(room) }
            .onPlayPauseCommand { play(room) }
            .focused($focused, equals: "live.\(room.roomID)")
            .tracksFocus("live.\(room.roomID)", in: tracker)
    }

    private func uploaderCard(_ user: SearchUser) -> some View {
        SearchUploaderCard(user: user, focus: $focused, tracker: tracker) {
            onOpen()
            navigator?.push(.uploader(mid: user.mid, name: user.name))
        }
    }

    private static func posterURL(_ season: SeasonResult) -> URL? { searchImageURL(season.cover, width: 520, height: 780) }

    private static func avatarURL(_ user: SearchUser) -> URL? { searchImageURL(user.face, width: 240, height: 240) }

    /// A season: its score on the poster; area and episodes under the title.
    private static func posterModel(_ season: SeasonResult) -> PosterModel {
        let detail = season.episodesText.isEmpty ? season.typeName : season.episodesText
        let subtitle = [season.areas, detail].filter { !$0.isEmpty }.joined(separator: " · ")
        return PosterModel(id: "\(season.seasonID)", title: season.title, posterURL: posterURL(season),
                           subtitle: subtitle.isEmpty ? nil : subtitle,
                           badge: season.score.map { String(format: "%.1f", $0) } ?? season.badge)
    }

    /// A live room: "直播中" in the accent colour (search mixes rooms with videos, SPEC 6.13), the
    /// streamer, audience and area under the title (the area last: on a long line it is the one cut).
    private static func liveModel(_ room: LiveRoomCard) -> LockupModel {
        let meta = [room.viewersText, room.area].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return LockupModel(id: "\(room.roomID)", title: room.title, coverURL: room.coverURL(width: 672, height: 378),
                           ownerName: room.streamerName.isEmpty ? nil : room.streamerName,
                           ownerFace: searchImageURL(room.streamerFace, width: 96, height: 96), meta: meta.isEmpty ? nil : meta,
                           badge: room.isLive ? "直播中" : "未开播", badgeIsLive: room.isLive, identifier: "live.\(room.roomID)")
    }

    // MARK: - Actions

    private func play(_ card: VideoCard) {
        onOpen()
        player.open(.video(card))
    }

    /// Plays a room with the other live rooms of the list as its neighbours, for channel surfing.
    private func play(_ room: LiveRoomCard) {
        onOpen()
        func request(_ room: LiveRoomCard) -> PlayRequest {
            .live(roomID: room.roomID, title: room.title, cover: room.coverURL(width: 1344, height: 756))
        }
        var current = request(room)
        current.queue = session.live.items.filter { $0.isLive || $0.roomID == room.roomID }.map(request)
        current.sourceID = "\(room.roomID)"
        player.play(current)
    }

    /// Where focus lands when it comes into the results: the result this kind last had focus on, or
    /// the first one.
    private var entryPoint: String? { session.lastFocused[segment] ?? firstResult }

    private var firstResult: String? {
        switch segment {
        case .all:
            session.overviewExtras.users.first.map { "user.\($0.mid)" }
                ?? session.overviewExtras.seasons.first.map { "season.\($0.seasonID)" }
                ?? session.overview.items.first.map { "video.\($0.bvid)" }
        case .video: session.videos.items.first.map { "video.\($0.bvid)" }
        case .bangumi: session.bangumi.items.first.map { "season.\($0.seasonID)" }
        case .film: session.films.items.first.map { "season.\($0.seasonID)" }
        case .live: session.live.items.first.map { "live.\($0.roomID)" }
        case .user: session.users.items.first.map { "user.\($0.mid)" }
        }
    }
}

/// The shared `ControlBar`, for the results: search has no sidebar pill to clear, so the bar sits
/// under the keyboard instead of 120 pt from the top, with the same layout and spacing.
struct SearchControlBar<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        ControlBar(leading: leading, trailing: trailing)
            // The bar's own top inset clears the sidebar pill; under the keyboard there is none to clear.
            .padding(.top, -Theme.Metrics.controlBarTop)
    }
}

enum SearchControlBarMetrics {
    /// Six kinds of result, each about as wide as the segments of the other pages.
    static let segmentedWidth: CGFloat = 960
}

/// Whether focus is on a result. The results view sets it as focus comes and goes, only when it
/// changes; only `SearchEntryFocus` reads it.
@MainActor @Observable
final class SearchResultsPlace {
    var isInResults = false
}

/// Back on a result (SPEC 4): focus goes up to the kinds of result on the control bar, and the page
/// with it; from there Back goes on to the system. Left to the system, Back from deep in the results
/// sometimes left nothing focused, or the result where it was.
private struct SearchBackToKinds: ViewModifier {
    let place: SearchResultsPlace
    let back: () -> Void

    func body(content: Content) -> some View {
        content.onExitCommand(perform: place.isInResults ? back : nil)
    }
}

/// Where focus lands coming into the results (from the keyboard, from the control bar): on only
/// while focus is outside them. Inside, it would also catch the system's move to the top of the
/// results on Back, which lands on the kinds of result.
private struct SearchEntryFocus: ViewModifier {
    let place: SearchResultsPlace
    var focus: FocusState<String?>.Binding
    let entry: String?

    func body(content: Content) -> some View {
        content.defaultFocus(focus, place.isInResults ? nil : entry, priority: .userInitiated)
    }
}
