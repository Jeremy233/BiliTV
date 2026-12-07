import SwiftUI
import BiliKit

/// 番剧影视 (SPEC 6.12): the six channels (番剧, 国创, 电影, 电视剧, 纪录片, 综艺) in the control bar.
/// Each opens on its featured seasons, whose key art fills the top right of the page and fades into
/// the room, then its shelves: 我的追番, 热播榜, 今天更新 (ending with the timetable), 猜你喜欢, and
/// the way into the full index.
struct PGCScreen: View {
    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(AmbientLight.self) private var ambient
    /// Optional: SwiftUI also builds these views in a pass without the tab's navigator (a page pushed at launch).
    @Environment(Navigator.self) private var navigator: Navigator?

    @State private var channel = PGCLaunch.channel ?? .anime
    @State private var models = Dictionary(uniqueKeysWithValues: PGCChannel.allCases.map { ($0, PGCChannelModel(channel: $0)) })
    /// False while another tab or a pushed page covers this one: the stage then holds still.
    @State private var isVisible = false
    /// The safe area above the content, which the key art reaches into.
    @State private var topInset: CGFloat = 0
    /// Moves focus; never read (see `FocusTracker`): `place` says where focus is.
    @FocusState private var focus: PGCFocus?
    /// Where focus is, for the few views that change with it and for actions.
    @State private var place = PGCChannelPlace()

    private var model: PGCChannelModel { models[channel]! }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 0) {
                ControlBar(leading: {
                    GlassSegmented(selection: $channel, choices: PGCChannel.allCases.map { Choice($0, $0.title) })
                        // Its own width, not the bar's.
                        .fixedSize()
                        .focused($focus, equals: .channels)
                        .focusedValue(\.pgcChannelFocus, .channels)
                        .accessibilityIdentifier("pgc.channels")
                })
                // Switching channel fades the page below the picker; nothing slides. The old and the
                // new page overlap while they cross.
                ZStack(alignment: .topLeading) {
                    ChannelPage(model: model, focus: $focus, place: place, isVisible: isVisible) { backToTop() }
                        .id(channel)
                        .transition(.pgcSwap)
                }
                .animation(Theme.Motion.fade, value: channel)
            }
            .padding(.bottom, Theme.Metrics.safeV)
            // The key art scrolls with the page, from the top edge of the screen.
            .background(alignment: .topTrailing) {
                HeroBackdrop(url: model.currentArt)
                    .opacity(showsArt ? 1 : 0)
                    .animation(Theme.Motion.fade, value: showsArt)
                    .offset(y: -topInset)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topInset = $0 }
        .modifier(PGCChannelLight(place: place))
        .background { PGCFocusObserver(\.pgcChannelFocus) { focusMoved(to: $0) } }
        // Also when the user moves in from the sidebar, not only when focus arrives by itself.
        .defaultFocus($focus, heroDefault, priority: .userInitiated)
        .screenID("pgc")
        .pgcDestinations()
        .onAppear {
            isVisible = true
            if let navigator, let page = PGCLaunch.takeInitialPage() { navigator.push(page) }
        }
        .onDisappear { isVisible = false }
        .task(id: channel) {
            // Moving focus along the channel picker selects every channel on the way: a channel
            // switched to loads once focus rests on it.
            if model.phase == .idle, models.values.contains(where: { $0.phase != .idle }) {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
            }
            await model.loadIfNeeded(services)
        }
        // The user's own shelf follows the account, separately from the rest of the channel.
        .task(id: FollowsKey(channel: channel, mid: account.profile?.mid)) {
            await model.syncFollows(services, mid: account.profile?.mid)
        }
        .onChange(of: model.currentArt) { if place.current != .shelves { lightRoom() } }
    }

    /// Focus moved on the page. Arriving on one of the featured area's invisible stops, it goes on
    /// (see `PGCFocus`): from the picker to the primary button; beyond the first or last button, to the
    /// neighbouring season's buttons, the first one going forward, the last one going back. The light
    /// follows the part of the page focus is in.
    private func focusMoved(to new: PGCFocus?) {
        place.current = new
        if place.region != new?.region { place.region = new?.region }
        switch new {
        case .entry?:
            focus = heroDefault
        case .next?:
            withAnimation(Theme.Motion.fade) { model.advance(1) }
            // Once the next season's buttons are drawn: its 播放 may be one that could not take focus
            // a moment ago, when the season before would not play here.
            Task { focus = heroDefault }
        case .previous?:
            withAnimation(Theme.Motion.fade) { model.advance(-1) }
            focus = .info
        default:
            break
        }
        // Nil while the sidebar has focus: the room stays as it is.
        guard let new else { return }
        let lit = new != .shelves
        if lit != place.lit { withAnimation(.easeInOut(duration: 0.6)) { place.lit = lit } }
        if lit { lightRoom() }
    }

    /// 播放, or 追番 when the featured season will not play here; the state's button when the channel
    /// is empty or failed (SPEC 4); the picker while it loads.
    private var heroDefault: PGCFocus {
        guard let banner = model.currentBanner else {
            switch model.phase {
            case .loaded, .failed: return model.hasContent ? .channels : .state
            case .idle, .loading: return .channels
            }
        }
        guard let season = model.details[banner.id] else { return .play }
        return PGCSeasonPlan(season: season, isLoggedIn: account.isLoggedIn).refusal == nil ? .play : .follow
    }

    /// The featured art shows while the channel has a stage. While another channel loads, the art
    /// on screen stays until the new art fades in over it.
    private var showsArt: Bool {
        switch model.phase {
        case .idle, .loading: true
        case .loaded: model.currentBanner != nil
        case .failed: false
        }
    }

    private struct FollowsKey: Hashable {
        let channel: PGCChannel
        let mid: Int?
    }

    /// The key art lights the room while the featured area or the picker has focus.
    private func lightRoom() {
        guard isVisible, let art = model.currentArt else { return }
        ambient.focus(imageURL: art, tint: nil)
    }

    /// Back from anywhere below the featured area (SPEC 4): focus goes to the featured season's first
    /// button and the focus engine scrolls the page up to it, in one movement; a scroll of our own on
    /// top of the system's made the page lurch at the end. Back from there opens the sidebar, as the
    /// system does.
    private func backToTop() {
        focus = heroDefault
    }
}

// MARK: - Page

/// One channel below the picker: the featured area and the shelves, or the page's state.
private struct ChannelPage: View {
    let model: PGCChannelModel
    var focus: FocusState<PGCFocus?>.Binding
    let place: PGCChannelPlace
    let isVisible: Bool
    let backToTop: () -> Void

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account

    var body: some View {
        ZStack(alignment: .topLeading) {
            if isReady, model.hasContent {
                VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                    if model.currentBanner != nil {
                        PGCFeaturedHero(model: model, focus: focus, place: place, isVisible: isVisible)
                            .frame(height: PGCFeaturedHero.height)
                    }
                    ChannelShelves(model: model)
                        .focused(focus, equals: .shelves)
                        .focusedValue(\.pgcChannelFocus, .shelves)
                        .onExitCommand(perform: backToTop)
                }
                .transition(.pgcSwap)
            } else {
                switch model.phase {
                case .idle, .loading:
                    PGCChannelSkeleton().transition(.pgcSwap)
                case .loaded where !isReady:
                    PGCChannelSkeleton().transition(.pgcSwap)
                case let .failed(message):
                    ErrorStateView(message: message) { Task { await model.reload(services, mid: account.profile?.mid) } }
                        .focused(focus, equals: .state)
                        .focusedValue(\.pgcChannelFocus, .state)
                        .frame(height: PGCMetrics.stateHeight)
                case .loaded:
                    ContentUnavailableView {
                        Label("这里还没有内容", systemImage: "sparkles.tv")
                    } description: {
                        Text("\(model.channel.title)频道暂时没有可以显示的内容。")
                    } actions: {
                        Button("重新加载", systemImage: "arrow.clockwise") {
                            Task { await model.reload(services, mid: account.profile?.mid) }
                        }
                        .accessibilityIdentifier("pgc.reload")
                        .focused(focus, equals: .state)
                        .focusedValue(\.pgcChannelFocus, .state)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: PGCMetrics.stateHeight)
                }
            }
        }
        // The content fades in over its skeleton (SPEC 3.5).
        .animation(Theme.Motion.fade, value: isReady && model.hasContent)
    }

    /// The channel and the user's own shelf are both in: the page appears whole.
    private var isReady: Bool { model.phase == .loaded && model.followsSettled }
}

/// The page while a channel loads: still shapes where the featured text and the first shelves go.
private struct PGCChannelSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 18) {
                PGCSkeletonBar(width: 560, height: 64)
                PGCSkeletonBar(width: 420, height: 32)
                PGCSkeletonBar(width: 300, height: 26)
                HStack(spacing: 24) {
                    PGCSkeletonBar(width: 200, height: PGCMetrics.buttonHeight, radius: PGCMetrics.buttonHeight / 2)
                    PGCSkeletonBar(width: 170, height: PGCMetrics.buttonHeight, radius: PGCMetrics.buttonHeight / 2)
                    PGCSkeletonBar(width: 170, height: PGCMetrics.buttonHeight, radius: PGCMetrics.buttonHeight / 2)
                }
                .padding(.top, 22)
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .frame(height: PGCFeaturedHero.height, alignment: .bottomLeading)
            PGCPosterShelfSkeleton(title: "热播榜")
        }
    }
}

// MARK: - Shelves

private struct ChannelShelves: View {
    let model: PGCChannelModel

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(PlayerCoordinator.self) private var player
    /// Optional: SwiftUI also builds these views in a pass without the tab's navigator (a page pushed at launch).
    @Environment(Navigator.self) private var navigator: Navigator?
    /// The poster with focus in 我的追番 and 今天更新, whose long-press menu opens the season once
    /// focus is back on it.
    @State private var posters = FocusTracker<String>()

    private var channel: PGCChannel { model.channel }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
            if !model.follows.isEmpty {
                Shelf(PGCText.follow(channel) == "追番" ? "我的追番" : "我的追剧", name: "following",
                      note: "确认继续播放", items: model.follows) { item in
                    PosterLockup(model: posterModel(for: item)) { Task { await continueWatching(item.card.seasonID) } }
                        .tracksFocus("follow\(item.id)", in: posters)
                        .contextMenu { detailItem(item.card.seasonID, poster: "follow\(item.id)") }
                }
            }
            if !model.ranking.isEmpty {
                Shelf("热播榜", name: "ranking", note: "近三日", items: Array(model.ranking.prefix(10)),
                      prefetch: PGCText.posterURL, prefetchPixels: 780) { card in
                    PGCRankedPosterLockup(rank: card.rank ?? 0, model: PosterModel.pgc(card)) { open(card.seasonID) }
                }
            }
            if channel.hasTimeline {
                todayShelf
            }
            if !model.recommended.isEmpty {
                Shelf("猜你喜欢", name: "recommended", items: model.recommended, prefetch: PGCText.posterURL, prefetchPixels: 780) { card in
                    PosterLockup(model: PosterModel.pgc(card)) { open(card.seasonID) }
                }
            }
            Button { navigator?.push(PGCIndexRoute(channel: channel)) } label: {
                Label("全部\(channel.title)", systemImage: "square.grid.2x2").font(Theme.Typography.button)
            }
            .accessibilityIdentifier("pgc.index")
            .padding(.horizontal, Theme.Metrics.safeH)
            // As wide as the screen, so Down reaches it from a poster anywhere in the row above.
            .frame(maxWidth: .infinity, alignment: .leading)
            .focusSection()
        }
    }

    private enum TodayItem: Identifiable {
        case episode(PGCTimelineEpisode)
        case timetable

        var id: String {
            switch self {
            case let .episode(episode): episode.id
            case .timetable: "timetable"
            }
        }
    }

    @ViewBuilder private var todayShelf: some View {
        let episodes = model.today?.episodes ?? []
        let items = episodes.map(TodayItem.episode) + [.timetable]
        let note: String? = model.today == nil ? nil : (episodes.isEmpty ? "今天没有新剧集" : "\(episodes.count) 部更新")
        Shelf("今天更新", name: "today", note: note, items: items) { item in
            switch item {
            case let .episode(episode):
                PosterLockup(model: PosterModel(id: String(episode.seasonID), title: episode.title,
                                                posterURL: PGCText.image(episode.cover, width: 390, height: 585),
                                                subtitle: "\(PGCText.spaced(episode.episodeTitle)) · \(episode.pgcStatusText)",
                                                badge: episode.time)) {
                    play(episode)
                }
                .tracksFocus("today\(episode.id)", in: posters)
                .contextMenu { detailItem(episode.seasonID, poster: "today\(episode.id)") }
            case .timetable:
                PGCRowEndButton(title: "时间表", height: PGCMetrics.posterHeight, identifier: "pgc.timetable") {
                    navigator?.push(PGCTimetableRoute(channel: channel))
                }
            }
        }
    }

    /// 我的追番 shows how far the user is instead of the score.
    private func posterModel(for item: PGCFollowItem) -> PosterModel {
        var model = PosterModel.pgc(item.card, subtitle: item.pgcProgressLine)
        model.badge = nil
        model.progress = item.pgcWatchedFraction
        return model
    }

    private func detailItem(_ seasonID: Int, poster key: String) -> some View {
        Button("查看详情", systemImage: "info.circle") {
            PGCMenu.afterClosing(until: { posters.current == key }) { open(seasonID) }
        }
        .accessibilityIdentifier("menu.seasonDetail")
    }

    private func open(_ seasonID: Int) {
        navigator?.push(.season(.season(seasonID)))
    }

    /// A published episode plays at once; one that is not out yet opens its season.
    private func play(_ episode: PGCTimelineEpisode) {
        guard episode.isPublished, let id = episode.episodeID else { return open(episode.seasonID) }
        player.play(.episode(epID: id, seasonID: episode.seasonID, title: "\(episode.title) \(episode.episodeTitle)",
                             cover: PGCText.image(episode.episodeCover, width: 1280, height: 720)))
    }

    /// 我的追番: picks up where the user left off. When that episode will not play here, the
    /// season page opens instead and says why.
    private func continueWatching(_ seasonID: Int) async {
        guard let season = try? await services.pgc.season(.season(seasonID)) else { return open(seasonID) }
        let plan = PGCSeasonPlan(season: season, isLoggedIn: account.isLoggedIn)
        guard plan.refusal == nil, let request = plan.request(in: season) else { return open(seasonID) }
        player.play(request)
    }
}

extension PGCTimelineEpisode {
    /// "已更新", "即将更新", or "本周停更".
    var pgcStatusText: String { isDelayed ? "本周停更" : (isPublished ? "已更新" : "即将更新") }
}

/// The room's light on the channel page: at the hero's strength while focus is on the featured area or
/// the picker, quieter on the shelves. A modifier of its own, so that only it follows where focus is.
private struct PGCChannelLight: ViewModifier {
    let place: PGCChannelPlace

    func body(content: Content) -> some View {
        content.ambientBackground(intensity: place.lit ? 0.62 : 0.36)
    }
}
