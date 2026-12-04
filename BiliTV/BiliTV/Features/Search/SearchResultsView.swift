import SwiftUI
import BiliKit

/// The results for one keyword: the segmented control (with the sort and duration menus for 视频)
/// over the grid of the chosen kind. Each kind keeps its pages and remembers the result that last
/// had focus, and coming down from the keyboard lands on a result, not on the segmented control.
struct SearchResultsView: View {
    let session: SearchSession
    @Binding var segment: SearchSegment
    /// Words to offer when nothing was found.
    let alternatives: [SearchTrendingWord]
    /// A result is being opened; the keyword goes into the history.
    let onOpen: () -> Void
    /// Search for another word.
    let onPick: (String) -> Void

    @Environment(PlayerCoordinator.self) private var player
    @Environment(Navigator.self) private var navigator: Navigator?
    @Environment(FollowStore.self) private var follows
    @FocusState private var focused: String?

    private static let durations: [Choice<VideoSearchDuration>] = [
        Choice(.all, "全部"), Choice(.under10, "10 分钟以下"), Choice(.from10To30, "10 到 30 分钟"),
        Choice(.from30To60, "30 到 60 分钟"), Choice(.over60, "60 分钟以上"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 44) {
            filterBar
            content
        }
        .defaultFocus($focused, entryPoint, priority: .userInitiated)
        .onChange(of: focused) { old, new in
            guard let new else { return }
            // Down from the segmented control lands on the result below the selected segment, wherever
            // the user left this kind; send focus on to the result it had last.
            if old == nil, let remembered = session.lastFocused[segment], remembered != new {
                Task {
                    try? await Task.sleep(for: .milliseconds(60))
                    focused = remembered
                }
                return
            }
            session.lastFocused[segment] = new
        }
    }

    // MARK: - Filters

    private var filterBar: some View {
        HStack(spacing: 24) {
            GlassSegmented(selection: $segment, choices: SearchSegment.allCases.map { Choice($0, $0.title) })
                .frame(width: 960)
            Spacer(minLength: 0)
            if segment == .video {
                FilterMenuButton(title: "排序", selection: Binding(get: { session.order }, set: {
                    session.filterVideos(order: $0, duration: session.duration)
                }), choices: VideoSearchOrder.allCases.map { Choice($0, $0.title) })
                FilterMenuButton(title: "时长", selection: Binding(get: { session.duration }, set: {
                    session.filterVideos(order: session.order, duration: $0)
                }), choices: Self.durations, systemImage: "clock")
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
        .focusSection()
    }

    // MARK: - Content

    @ViewBuilder private var content: some View {
        switch segment {
        case .all: overview
        case .video: grid(session.videos, columns: 4) { videoLockup($0) }
        case .bangumi: grid(session.bangumi, columns: 6, aspect: 1.5) { poster($0) }
        case .film: grid(session.films, columns: 6, aspect: 1.5) { poster($0) }
        case .live: grid(session.live, columns: 4) { liveLockup($0) }
        case .user: grid(session.users, columns: 6, aspect: 1) { uploaderCard($0) }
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
                            LockupGrid(items: list.items, onNearEnd: { Task { await list.loadMore() } }) { videoLockup($0) }
                        }
                        .padding(.horizontal, Theme.Metrics.safeH)
                    }
                }
            }
        }
        .task(id: ObjectIdentifier(list)) { await list.loadIfNeeded() }
    }

    private func grid<Item: Identifiable & Sendable, Cell: View>(_ list: SearchPagedList<Item, Int>, columns: Int, aspect: CGFloat = 9 / 16,
                                                                 @ViewBuilder cell: @escaping (Item) -> Cell) -> some View {
        Group {
            switch list.phase {
            case .idle, .loading:
                GridSkeleton(columns: columns, aspect: aspect).padding(.horizontal, Theme.Metrics.safeH)
            case .failed(let message):
                ErrorStateView(message: message) { Task { await list.reload() } }
            case .loaded where list.items.isEmpty:
                noResults
            case .loaded:
                LockupGrid(items: list.items, columns: columns, onNearEnd: { Task { await list.loadMore() } }, content: cell)
                    .padding(.horizontal, Theme.Metrics.safeH)
            }
        }
        // A new sort order or filter replaces the list, which then loads itself.
        .task(id: ObjectIdentifier(list)) { await list.loadIfNeeded() }
    }

    /// Nothing found: say so, and offer trending words to try instead.
    private var noResults: some View {
        VStack(spacing: 30) {
            ContentUnavailableView {
                Label("没有找到「\(session.keyword)」相关的内容", systemImage: "magnifyingglass")
            } description: {
                Text("换个关键词试试")
            }
            HStack(spacing: 20) {
                if alternatives.isEmpty {
                    Button("清除搜索词") { onPick("") }
                } else {
                    ForEach(alternatives.prefix(5)) { word in
                        Button(word.title) { onPick(word.keyword) }
                    }
                }
            }
            .focusSection()
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search.noResults")
    }

    // MARK: - Cards

    private func videoLockup(_ card: VideoCard) -> some View {
        VideoLockup(model: LockupModel(card, isFollowed: follows.isFollowed(card.ownerMID))) { play(card) }
            .focused($focused, equals: "video.\(card.bvid)")
            .onPlayPauseCommand { play(card) }
            .videoContextMenu(card)
    }

    private func poster(_ season: SeasonResult) -> some View {
        PosterLockup(model: Self.posterModel(season)) {
            onOpen()
            navigator?.push(.season(.season(season.seasonID)))
        }
        .focused($focused, equals: "season.\(season.seasonID)")
    }

    private func liveLockup(_ room: LiveRoomCard) -> some View {
        VideoLockup(model: Self.liveModel(room)) { play(room) }
            .focused($focused, equals: "live.\(room.roomID)")
            .onPlayPauseCommand { play(room) }
    }

    private func uploaderCard(_ user: SearchUser) -> some View {
        SearchUploaderCard(user: user, focus: $focused) {
            onOpen()
            navigator?.push(.uploader(mid: user.mid, name: user.name))
        }
    }

    /// A season: its score on the poster, area and episodes under the title.
    private static func posterModel(_ season: SeasonResult) -> PosterModel {
        let detail = season.episodesText.isEmpty ? season.typeName : season.episodesText
        let subtitle = [season.areas, detail].filter { !$0.isEmpty }.joined(separator: " · ")
        return PosterModel(id: "\(season.seasonID)", title: season.title,
                           posterURL: searchImageURL(season.cover, width: 520, height: 780),
                           subtitle: subtitle.isEmpty ? nil : subtitle,
                           badge: season.score.map { String(format: "%.1f", $0) } ?? season.badge)
    }

    /// A live room: "直播中" in the accent colour, the streamer, audience and area under the title
    /// (the area goes last: when the line is too long, it is the one cut).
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
        player.play(.video(card))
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
