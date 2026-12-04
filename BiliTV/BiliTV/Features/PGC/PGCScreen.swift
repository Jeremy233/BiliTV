import SwiftUI
import BiliKit

/// 番剧影视: the six channels (番剧, 国创, 电影, 电视剧, 纪录片, 综艺). Each opens on its featured
/// seasons, over key art that runs edge to edge under the sidebar, then its shelves: 我的追番,
/// 热播榜, 今天更新 (with the timetable), 猜你喜欢, and the way into the full index.
struct PGCScreen: View {
    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(AmbientLight.self) private var ambient
    /// Optional: SwiftUI also builds these views in a pass without the tab's navigator (a page pushed at launch).
    @Environment(Navigator.self) private var navigator: Navigator?

    @State private var channel = PGCLaunch.channel ?? .anime
    @State private var models = Dictionary(uniqueKeysWithValues: PGCChannel.allCases.map { ($0, PGCChannelModel(channel: $0)) })
    @State private var scrolled: CGFloat = 0
    @State private var restingTop: CGFloat?
    @State private var artTint: Color?
    /// False while another tab or a pushed page covers this one: the stage then holds still.
    @State private var isVisible = false
    @FocusState private var heroFocus: PGCHeroFocus?

    private var model: PGCChannelModel { models[channel]! }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 0) {
                GlassSegmented(selection: $channel, choices: PGCChannel.allCases.map { Choice($0, $0.title) })
                    .frame(width: 940)
                    .frame(maxWidth: .infinity)
                    .focusSection()
                    .accessibilityIdentifier("pgc.channels")
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { trackScroll($0) }
                ChannelPage(model: model, heroFocus: $heroFocus, isVisible: isVisible)
            }
            .padding(.bottom, Theme.Metrics.safeV)
        }
        .background(alignment: .top) {
            FeaturedBackdrop(url: model.currentArt, scrolled: scrolled) { artTint = $0 }
        }
        .ambientBackground(intensity: 0.34)
        // Also when the user moves in from the sidebar, not only when focus arrives by itself.
        .defaultFocus($heroFocus, heroDefault, priority: .userInitiated)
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
        .onChange(of: heroFocus != nil) { _, inHero in if inHero { lightRoom() } }
        .onChange(of: model.featured) { if heroFocus != nil { lightRoom() } }
        .onChange(of: artTint) { if heroFocus != nil { lightRoom() } }
    }

    /// 播放, or 追番 when the featured season will not play here.
    private var heroDefault: PGCHeroFocus {
        guard let banner = model.currentBanner, let season = model.details[banner.id] else { return .play }
        return PGCSeasonPlan(season: season, isLoggedIn: account.isLoggedIn).refusal == nil ? .play : .follow
    }

    private struct FollowsKey: Hashable {
        let channel: PGCChannel
        let mid: Int?
    }

    /// The key art casts the room's light while the featured area has focus.
    private func lightRoom() {
        ambient.focus(imageURL: PGCText.image(model.currentBanner?.image, width: 64, height: 36), tint: artTint)
    }

    /// The backdrop scrolls with the content; the topmost row tells how far it has moved.
    private func trackScroll(_ top: CGFloat) {
        let resting = max(restingTop ?? top, top)
        restingTop = resting
        scrolled = max(0, resting - top)
    }
}

// MARK: - Model

/// Everything one channel shows. Loaded when the channel is first shown and kept while the app runs.
@MainActor @Observable
final class PGCChannelModel {
    enum Phase: Equatable { case idle, loading, loaded, failed(String) }

    let channel: PGCChannel
    private(set) var phase: Phase = .idle
    private(set) var banners: [PGCBanner] = []
    private(set) var ranking: [PGCSeasonCard] = []
    private(set) var recommended: [PGCSeasonCard] = []
    private(set) var today: PGCTimelineDay?
    private(set) var follows: [PGCFollowItem] = []
    /// Details of featured seasons, by banner id.
    private(set) var details: [String: PGCSeason] = [:]
    /// Follow state of featured seasons, by banner id.
    var follow: [String: PGCFollowState] = [:]
    /// The featured season on stage.
    var featured = 0

    @ObservationIgnored private var followsMID: Int?
    @ObservationIgnored private var followsLoaded = false

    init(channel: PGCChannel) { self.channel = channel }

    var currentBanner: PGCBanner? { banners.indices.contains(featured) ? banners[featured] : nil }
    var currentArt: URL? { currentBanner.flatMap { PGCText.image($0.image, width: 1920, height: 1080) } }
    var hasContent: Bool { !banners.isEmpty || !ranking.isEmpty || !recommended.isEmpty || !follows.isEmpty }

    /// Loads the channel the first time it is shown (and again after a load was interrupted).
    func loadIfNeeded(_ services: AppServices) async {
        if phase == .idle { await load(services) }
    }

    /// Brings 我的追番 in line with the account: loads it for the signed-in user, hides it otherwise.
    func syncFollows(_ services: AppServices, mid: Int?) async {
        guard followsMID != mid || !followsLoaded else { return }
        if followsLoaded {
            // Another account (or none): the featured details carry the old one's follow state and progress.
            details = [:]
            follow = [:]
        }
        await loadFollows(services, mid: mid)
    }

    func reload(_ services: AppServices, mid: Int?) async {
        phase = .idle
        followsLoaded = false
        await loadIfNeeded(services)
        await syncFollows(services, mid: mid)
    }

    private func load(_ services: AppServices) async {
        phase = .loading
        let pgc = services.pgc, channel = channel
        async let banners = attempt { try await pgc.banners(channel) }
        async let ranking = attempt { try await pgc.ranking(channel) }
        async let feed = attempt { try await pgc.recommended(channel, cursor: 0) }
        async let timeline = attempt { () async throws -> [PGCTimelineDay] in
            guard channel.hasTimeline else { return [] }
            return try await pgc.timeline(channel)
        }
        let (b, r, f, t) = await (banners, ranking, feed, timeline)
        guard !Task.isCancelled else { phase = .idle; return }
        self.banners = (try? b.get()) ?? []
        self.ranking = (try? r.get()) ?? []
        self.recommended = (try? f.get())?.cards ?? []
        self.today = (try? t.get())?.first(where: \.isToday)
        featured = 0
        let failures = [b.failure, r.failure, f.failure].compactMap { $0 }
        phase = failures.count == 3 ? .failed(actionErrorText(failures[0])) : .loaded
    }

    private func loadFollows(_ services: AppServices, mid: Int?) async {
        followsMID = mid
        followsLoaded = false
        guard let mid else {
            follows = []
            followsLoaded = true
            return
        }
        let kind: PGCFollowKind = channel == .anime || channel == .guochuang ? .anime : .drama
        // On failure the shelf stays hidden and the next visit tries again.
        guard let page = try? await services.pgc.followList(mid: mid, kind: kind, status: nil, page: 1) else { return }
        followsLoaded = true
        // Seasons being watched or saved for later, of this channel; finished ones stay in 追番追剧.
        follows = page.items.filter { $0.status != .watched && ($0.card.seasonType ?? channel.rawValue) == channel.rawValue }
    }

    /// The featured season's details: its rating, year and genres, whether it plays, and the follow state.
    @discardableResult
    func details(for banner: PGCBanner, _ services: AppServices) async -> PGCSeason? {
        if let cached = details[banner.id] { return cached }
        let ref: SeasonRef = banner.seasonID.map(SeasonRef.season) ?? .episode(banner.episodeID ?? 0)
        guard let season = try? await services.pgc.season(ref) else { return nil }
        details[banner.id] = season
        if follow[banner.id] == nil { follow[banner.id] = PGCFollowState(season.user) }
        return season
    }

    /// Moves the stage by `delta` featured seasons, wrapping around.
    func advance(_ delta: Int) {
        guard !banners.isEmpty else { return }
        featured = (featured + delta + banners.count) % banners.count
    }
}

private func attempt<T>(_ work: () async throws -> T) async -> Result<T, Error> {
    do { return .success(try await work()) } catch { return .failure(error) }
}

private extension Result {
    var failure: Failure? { if case let .failure(error) = self { error } else { nil } }
}

// MARK: - Page

/// One channel below the picker: the featured area and the shelves, or the page's state.
private struct ChannelPage: View {
    let model: PGCChannelModel
    var heroFocus: FocusState<PGCHeroFocus?>.Binding
    let isVisible: Bool

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account

    var body: some View {
        if model.hasContent {
            VStack(alignment: .leading, spacing: 0) {
                if model.currentBanner != nil {
                    PGCFeaturedHero(model: model, focus: heroFocus, isVisible: isVisible)
                        .frame(height: PGCFeaturedHero.height)
                }
                ChannelShelves(model: model)
                    .padding(.top, model.currentBanner == nil ? 40 : 56)
            }
        } else {
            switch model.phase {
            case .idle, .loading:
                loading
            case let .failed(message):
                ErrorStateView(message: message) { Task { await model.reload(services, mid: account.profile?.mid) } }
                    .padding(.top, 160)
            case .loaded:
                VStack(spacing: 10) {
                    EmptyStateView(title: "这里还没有内容", message: "\(model.channel.title)频道暂时没有可以显示的内容。",
                                   systemImage: "sparkles.tv")
                    Button("重新加载") { Task { await model.reload(services, mid: account.profile?.mid) } }
                        .accessibilityIdentifier("pgc.reload")
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 160)
            }
        }
    }

    private var loading: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 22) {
                PGCSkeletonBar(width: 620, height: 76)
                PGCSkeletonBar(width: 420, height: 36)
                PGCSkeletonBar(width: 300, height: 30)
                HStack(spacing: 24) {
                    PGCSkeletonBar(width: 220, height: 78, radius: 39)
                    PGCSkeletonBar(width: 180, height: 78, radius: 39)
                }
                .padding(.top, 18)
            }
            .padding(.horizontal, Theme.Metrics.safeH)
            .frame(height: PGCFeaturedHero.height, alignment: .bottomLeading)
            VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
                PGCPosterShelfSkeleton(title: "热播榜")
                PGCPosterShelfSkeleton(title: "猜你喜欢")
            }
            .padding(.top, 56)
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
    /// The poster with focus in 我的追番 and 今天更新, whose long-press menu opens the season.
    @FocusState private var poster: String?

    private var channel: PGCChannel { model.channel }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
            if !model.follows.isEmpty {
                Shelf(PGCText.follow(channel) == "追番" ? "我的追番" : "我的追剧", name: "following",
                      note: "确认继续播放", items: model.follows) { item in
                    PosterLockup(model: posterModel(for: item)) { Task { await continueWatching(item.card.seasonID) } }
                    .focused($poster, equals: "follow\(item.id)")
                    .contextMenu { detailItem(item.card.seasonID, poster: "follow\(item.id)") }
                }
            }
            if !model.ranking.isEmpty {
                Shelf("热播榜", name: "ranking", note: "近三日", items: Array(model.ranking.prefix(10))) { card in
                    PGCRankedPosterLockup(rank: card.rank ?? 0, model: PosterModel.pgc(card)) { open(card.seasonID) }
                }
            }
            if channel.hasTimeline {
                todayShelf
            }
            if !model.recommended.isEmpty {
                Shelf("猜你喜欢", name: "recommended", items: model.recommended) { card in
                    PosterLockup(model: PosterModel.pgc(card)) { open(card.seasonID) }
                }
            }
            PGCEntryTile(title: "全部\(channel.title)", subtitle: "按类型、地区、年份筛选", systemImage: "square.grid.3x3",
                      width: 860, height: 150, identifier: "pgc.index") {
                navigator?.push(PGCIndexRoute(channel: channel))
            }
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
                .focused($poster, equals: "today\(episode.id)")
                .contextMenu { detailItem(episode.seasonID, poster: "today\(episode.id)") }
            case .timetable:
                PGCEntryTile(title: "时间表", subtitle: "一周新番", systemImage: "calendar", width: Theme.Metrics.columnWidth(6),
                          height: (Theme.Metrics.columnWidth(6) * 1.5).rounded(), identifier: "pgc.timetable") {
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
            PGCMenu.afterClosing(until: { poster == key }) { open(seasonID) }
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
    /// "已更新", "即将更新", or "停更".
    var pgcStatusText: String { isDelayed ? "本周停更" : (isPublished ? "已更新" : "即将更新") }
}

// MARK: - Backdrop

/// The featured key art: the full width of the screen, under the sidebar, the picker and the
/// text, fading into the room below. It scrolls with the page, a little slower than the content.
private struct FeaturedBackdrop: View {
    let url: URL?
    let scrolled: CGFloat
    let onTint: (Color) -> Void

    static let height: CGFloat = 860

    var body: some View {
        PGCCrossfadeImage(url: url, maxPixel: 1920, showsWideArtWhole: true, onLoad: onTint)
            .frame(width: Theme.Metrics.screenWidth, height: Self.height)
            .overlay {
                // Text sits on the lower left; the sidebar's pill and the picker on the top.
                LinearGradient(stops: [.init(color: .black.opacity(0.78), location: 0), .init(color: .black.opacity(0.42), location: 0.38),
                                       .init(color: .black.opacity(0), location: 0.72)],
                               startPoint: .leading, endPoint: .trailing)
                LinearGradient(stops: [.init(color: .black.opacity(0.5), location: 0), .init(color: .black.opacity(0), location: 0.22),
                                       .init(color: .black.opacity(0), location: 0.45), .init(color: .black.opacity(0.55), location: 0.8)],
                               startPoint: .top, endPoint: .bottom)
            }
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.66), .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .offset(y: -scrolled * 0.7)
            .opacity(1 - min(1, scrolled / 760))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Artwork that cross-fades to the next picture once it has loaded, instead of flashing an empty frame.
struct PGCCrossfadeImage: View {
    let url: URL?
    var maxPixel = 1920
    /// Banners of 电影, 电视剧, 纪录片 and 综艺 are about 4:1 and often carry their title on one side:
    /// rather than cropping them, show them whole across the top over a blurred fill of themselves.
    var showsWideArtWhole = false
    var onLoad: ((Color) -> Void)? = nil

    private struct Layer: Identifiable {
        let id: URL
        let image: UIImage
    }

    @State private var layers: [Layer] = []

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                ForEach(layers) { layer in
                    picture(layer.image, in: proxy.size).transition(.opacity)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
        .clipped()
        .task(id: url) {
            guard let url else {
                withAnimation(Theme.Motion.ambient) { layers = [] }
                return
            }
            guard layers.last?.id != url,
                  let loaded = await ImagePipeline.shared.image(for: url, maxPixel: maxPixel), !Task.isCancelled else { return }
            onLoad?(loaded.tint)
            let layer = Layer(id: url, image: loaded.image)
            layers.removeAll { $0.id == url }
            withAnimation(Theme.Motion.ambient) {
                layers.append(layer)
            } completion: {
                // Once the new picture covers it, the old one goes (unless another has arrived since).
                guard layers.last?.id == layer.id else { return }
                layers.removeAll { $0.id != layer.id }
            }
        }
    }

    @ViewBuilder private func picture(_ image: UIImage, in size: CGSize) -> some View {
        let aspect = image.size.width / max(1, image.size.height)
        if showsWideArtWhole, size.height > 0, aspect > size.width / size.height * 1.3 {
            ZStack(alignment: .top) {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .blur(radius: 60, opaque: true)
                    .overlay(Color.black.opacity(0.3))
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(width: size.width)
                    .mask {
                        LinearGradient(stops: [.init(color: .black, location: 0.7), .init(color: .clear, location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    }
            }
        } else {
            Image(uiImage: image).resizable().scaledToFill().frame(width: size.width, height: size.height)
        }
    }
}
