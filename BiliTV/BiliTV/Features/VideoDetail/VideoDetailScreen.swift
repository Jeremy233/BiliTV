import SwiftUI
import Observation
import BiliKit

/// Where focus is on the detail page: the controls of the hero and the items of the rows below. The
/// page moves focus with it and learns where focus is from its `FocusTracker`, never by reading its
/// focus state, so a move of focus does not rebuild the page.
enum VideoDetailFocus: Hashable {
    case play, restart, like, coin, favorite, watchLater, uploader, follow, description
    case summary(Int), episode(String), related(String), comment(Int)

    var isInHero: Bool {
        switch self {
        case .summary, .episode, .related, .comment: false
        default: true
        }
    }
}

/// The page of one video (SPEC 6.15), opened from "查看详情" in a long-press menu, and by selecting a
/// video when 设置 › 播放 › 选择视频后 says so. The video loads while the page is open (`preload()`).
///
/// The top is the player's poster with the 简介 over it (`VideoDetailHero`): the cover over the
/// whole screen, and at its lower left the title, the numbers, the description, the uploader and a
/// row of actions led by 播放, which has focus when the page opens. Below come the
/// AI summary, the parts or the 合集, related videos and the comments. Back from anywhere below the
/// hero returns to 播放 before it leaves the page (SPEC 4).
struct VideoDetailScreen: View {
    let bvid: String

    @Environment(\.services) private var services
    @Environment(AccountStore.self) private var account
    @Environment(FollowStore.self) private var follows
    @Environment(PlayerCoordinator.self) private var player
    @Environment(AmbientLight.self) private var ambient
    // Everything the page shows lives in these two objects, made with the page. A state value
    // assigned at the start of `.task` could be lost when the page was pushed: the page then had
    // its detail but no actions, and showed nothing.
    @State private var model = VideoDetailModel()
    @State private var comments = PlayerCommentsModel()
    @State private var openedComment: CommentEntry?
    /// Loading the video again after the player closed, cancelled if the page goes first.
    @State private var reloading: Task<Void, Never>?
    /// Whether focus is in the hero: read only by `DetailTopEffects`, never by this body.
    @State private var top = DetailTopState()
    /// Moves focus; never read (see `FocusTracker`): `tracker` says where focus is.
    @FocusState private var focus: VideoDetailFocus?
    @State private var tracker = FocusTracker<VideoDetailFocus>()

    var body: some View {
        ScreenScroll {
            content
                .padding(.bottom, Theme.Metrics.safeV)
        }
        // The light is strongest in the hero; Back from below it returns to 播放 first (SPEC 4).
        .modifier(DetailTopEffects(top: top) { focus = .play })
        .defaultFocus($focus, .play)
        .onFocusMove(in: tracker) { old, new in focusMoved(from: old, to: new) }
        // ⏯ plays (or resumes) at once.
        .onPlayPauseCommand { play() }
        .fullScreenCover(item: $openedComment) { entry in
            if let aid = model.detail?.aid { PlayerCommentDetail(entry: entry, aid: aid, seek: nil) }
        }
        .task {
            await load()
            await preload()
        }
        // Back from the player, which stopped the engine: the video loads again for the next 播放.
        .onPlayerClosed {
            reloading?.cancel()
            reloading = Task {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                await preload()
            }
        }
        // Left without playing (popped, or another page pushed over it): what was loaded goes. Not
        // when the player is opening over the page: it takes what was loaded.
        .onDisappear {
            reloading?.cancel()
            guard player.current == nil else { return }
            Task { [services, bvid] in await services.proxy.discardPreload(bvid: bvid) }
        }
        // Signed in from here (an action asked for it): what the account sees, without reloading the page.
        .onChange(of: account.isLoggedIn) { _, isLoggedIn in
            guard isLoggedIn else { return }
            Task {
                await model.refreshForAccount(bvid: bvid, services: services)
                await comments.reload(services: services)
            }
        }
        .screenID("videoDetail")
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            VideoDetailSkeleton()
        case let .failed(message):
            ErrorStateView(message: message) { Task { await load(again: true) } }
                .containerRelativeFrame(.vertical)
        case .loaded:
            if let detail = model.detail, let actions = model.actions { loaded(detail, actions: actions) }
        }
    }

    private func loaded(_ detail: VideoDetail, actions: PlayerVideoActions) -> some View {
        VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
            VideoDetailHero(detail: detail, kicker: kicker(detail), actions: actions, playTitle: playTitle,
                            canRestart: model.resumeSeconds != nil, focus: $focus, tracker: tracker,
                            play: { play() }, restart: { play(from: 0) })
            if let summary = model.summary {
                VideoDetailSummary(summary: summary, focus: $focus, tracker: tracker) { play(from: Double($0)) }
            }
            if let list = VideoDetailEpisodes(detail: detail, showing: bvid) { episodes(list) }
            if !detail.related.isEmpty {
                Shelf("相关推荐", name: "related", items: Array(detail.related.prefix(20)),
                      prefetch: { $0.coverURL(width: 672, height: 378) }) { card in
                    VideoLockup(model: LockupModel(card, isFollowed: follows.isFollowed(card.ownerMID))) { player.open(.video(card)) }
                        .onPlayPauseCommand { player.play(.video(card)) }
                        .videoContextMenu(card)
                        .focused($focus, equals: .related(card.bvid))
                        .tracksFocus(.related(card.bvid), in: tracker)
                }
            }
            VideoDetailComments(model: comments, focus: $focus, tracker: tracker) { openedComment = $0 }
                .task(id: detail.aid) { await comments.load(aid: detail.aid, services: services) }
        }
    }

    private func episodes(_ list: VideoDetailEpisodes) -> some View {
        Shelf(list.title, name: "episodes", note: list.note, items: list.items) { item in
            VideoLockup(model: item.lockup) { play(item) }
                .onPlayPauseCommand { play(item) }
                .focused($focus, equals: .episode(item.id))
                .tracksFocus(.episode(item.id), in: tracker)
        }
        // Coming down from the hero, focus lands on the video on screen rather than the first of the row.
        .defaultFocus($focus, list.showing.map(VideoDetailFocus.episode), priority: .userInitiated)
    }

    /// "去地球的尽头 · 第 3 集", or the honour: "每周必看 第 312 期".
    private func kicker(_ detail: VideoDetail) -> String? {
        if let collection = detail.collection, let index = collection.episodes.firstIndex(where: { $0.bvid == bvid }) {
            return "\(collection.title) · 第 \(index + 1) 集"
        }
        return detail.honours.first?.text
    }

    // MARK: - Focus

    private func focusMoved(from old: VideoDetailFocus?, to new: VideoDetailFocus?) {
        // While focus rests on 播放, the play information is fetched (SPEC 6.18).
        if old == .play, let request = playRequest() { player.cancelPrewarm(request) }
        if new == .play, let request = playRequest() { player.prewarm(request) }
        // Nil while a menu, a dialog or a control that is not tracked has focus: nothing moved on the page.
        guard let new, new.isInHero != top.isAtTop else { return }
        withAnimation(.easeInOut(duration: 0.6)) { top.isAtTop = new.isInHero }
        // Back in the hero, the light is the cover's again.
        if new.isInHero { lightUpHero() }
    }

    private func lightUpHero() {
        guard let detail = model.detail else { return }
        ambient.focus(imageURL: VideoDetailArt.hero(detail.cover), tint: nil)
    }

    // MARK: - Playback

    private var playTitle: String { model.resumeText.map { "继续播放 \($0)" } ?? "播放" }

    /// This video, from where the account stopped, or from `start`.
    private func playRequest(from start: Double? = nil) -> PlayRequest? {
        guard let detail = model.detail else { return nil }
        let art = VideoDetailArt.hero(detail.cover)
        return PlayRequest(kind: .video(bvid: bvid, page: model.resumePage ?? 1), title: detail.title, cover: art,
                           thumbnail: art, startPosition: start ?? model.resumeSeconds)
    }

    /// While the page is open the video loads (SPEC 6.18): its play address, the playlists and its
    /// first seconds from where 播放 will start, so 播放 starts at once. Not while anything plays,
    /// in picture in picture too: the engine plays one video at a time.
    private func preload() async {
        guard model.detail != nil, player.current == nil, PlaybackSessions.parked == nil else { return }
        // A page passed through on the way somewhere else loads nothing.
        try? await Task.sleep(for: .milliseconds(800))
        guard !Task.isCancelled, player.current == nil, PlaybackSessions.parked == nil,
              let request = playRequest() else { return }
        let settings = SettingsStore.shared
        guard var info = try? await services.playURL.playInfo(bvid: bvid, quality: settings.startQuality),
              !Task.isCancelled else { return }
        info.page = model.resumePage ?? 1
        // Where the player will start: what `PlaybackSession` makes of the same request.
        let start = request.startPosition.map { $0 > 5 ? $0 : 0 } ?? 0
        await services.proxy.preload(info, startPosition: start, configuration: settings.proxy)
    }

    private func play(from start: Double? = nil) {
        guard let request = playRequest(from: start) else { return }
        player.play(request)
    }

    private func play(_ item: VideoDetailEpisodes.Item) {
        player.play(PlayRequest(kind: .video(bvid: item.bvid, page: item.page), title: item.lockup.title,
                                cover: VideoDetailArt.hero(item.cover), thumbnail: item.lockup.coverURL))
    }

    // MARK: - Loading

    /// Loads once; coming back to the page (from the player, or from a page pushed over it) keeps what is there.
    private func load(again: Bool = false) async {
        guard again || model.detail == nil else { return }
        await model.load(bvid: bvid, services: services, account: account, follows: follows)
        if model.detail != nil { lightUpHero() }
    }
}

/// Whether focus is at the top of a detail page (a video's hero, an uploader's header, a collection's
/// control bar). The page sets it when focus crosses that line, and only then; only
/// `DetailTopEffects` reads it, so the page's body never runs again for a move of focus.
@MainActor @Observable
final class DetailTopState {
    var isAtTop = true
}

/// What changes when focus leaves the top of a detail page: the light dims from the hero's strength
/// to the rows', and Back goes back to the top before it leaves the page (SPEC 4).
struct DetailTopEffects: ViewModifier {
    let top: DetailTopState
    /// The light while focus is at the top, and below it.
    var light: (top: Double, below: Double) = (0.62, 0.34)
    /// Moves focus back to the top.
    let back: () -> Void

    func body(content: Content) -> some View {
        content
            .ambientBackground(intensity: top.isAtTop ? light.top : light.below)
            .onExitCommand(perform: top.isAtTop ? nil : back)
    }
}

/// The detail of one video, where the account stopped in it, and what the account did with it.
@MainActor @Observable
private final class VideoDetailModel {
    enum Phase { case loading, loaded, failed(String) }

    private(set) var phase = Phase.loading
    private(set) var detail: VideoDetail?
    /// Like, coin, favourite, watch later and follow, with the account's state for the video.
    private(set) var actions: PlayerVideoActions?
    private(set) var resumeSeconds: Double?
    private(set) var resumePage: Int?
    private(set) var summary: AISummary?

    var resumeText: String? { resumeSeconds.map { BiliFormat.duration(Int($0)) } }

    /// Shows the page once the detail, the resume point, the account's likes and coins and the AI
    /// summary are in, so nothing on it changes under the viewer's eyes a moment later.
    func load(bvid: String, services: AppServices, account: AccountStore, follows: FollowStore) async {
        if case .failed = phase { withAnimation(Theme.Motion.fade) { phase = .loading } }
        let actions = self.actions ?? PlayerVideoActions(bvid: bvid, services: services, account: account, follows: follows) { [account] in
            account.requireLogin()
        }
        self.actions = actions
        do {
            let detail = try await services.browse.videoDetail(bvid: bvid)
            // Read once the detail is in: opened at launch, the page loads before the account is read.
            let loggedIn = account.isLoggedIn
            async let resume: Void = loadResume(detail, services: services, loggedIn: loggedIn)
            async let relation: Void = actions.load(bvid: bvid, aid: detail.aid, likes: detail.stats.likes, uploader: detail.owner)
            async let summary = loggedIn
                ? try? await services.interact.aiSummary(bvid: bvid, cid: detail.cid, uploaderMID: detail.owner.mid) : nil
            _ = await (resume, relation)
            self.summary = await summary
            self.detail = detail
            withAnimation(Theme.Motion.fade) { phase = .loaded }
            // Signed in while the rest loaded: catch up.
            if account.isLoggedIn, !loggedIn { await refreshForAccount(bvid: bvid, services: services) }
        } catch {
            // A page that went away cancels its load; it starts again when the page comes back.
            guard !Task.isCancelled else { return }
            withAnimation(Theme.Motion.fade) { phase = .failed(actionErrorText(error)) }
        }
    }

    /// After signing in: the account's likes and coins, its place in the video and the AI summary.
    func refreshForAccount(bvid: String, services: AppServices) async {
        guard let detail, let actions else { return }
        async let resume: Void = loadResume(detail, services: services, loggedIn: true)
        async let relation: Void = actions.load(bvid: bvid, aid: detail.aid, likes: detail.stats.likes, uploader: detail.owner)
        async let summary = try? await services.interact.aiSummary(bvid: bvid, cid: detail.cid, uploaderMID: detail.owner.mid)
        _ = await (resume, relation)
        let arrived = await summary
        withAnimation(Theme.Motion.fade) { self.summary = arrived }
    }

    /// The account's last position (signed in only), between 5 s and 95 % of the part.
    private func loadResume(_ detail: VideoDetail, services: AppServices, loggedIn: Bool) async {
        guard loggedIn, let info = try? await services.browse.playerInfo(aid: detail.aid, cid: detail.cid),
              let seconds = info.resumeSeconds else { return }
        let part = detail.parts.first { $0.cid == info.resumeCID } ?? detail.parts.first
        guard let part, Double(seconds) > 5, Double(seconds) < Double(part.durationSeconds) * 0.95 else { return }
        resumeSeconds = Double(seconds)
        resumePage = part.page
    }
}

/// The cover at the sizes the page shows it.
enum VideoDetailArt {
    /// The hero, and the player's curtain, which draws the same picture from memory.
    static func hero(_ cover: URL?) -> URL? { searchImageURL(cover, width: 1600, height: 900) }
    /// A lockup.
    static func card(_ cover: URL?) -> URL? { searchImageURL(cover, width: 672, height: 378) }
}

/// The parts of the video, or the 合集 it belongs to, as one row of lockups.
struct VideoDetailEpisodes {
    struct Item: Identifiable {
        let id: String
        let bvid: String
        let page: Int
        let cover: URL?
        let lockup: LockupModel
    }

    let title: String
    let note: String
    let items: [Item]
    /// The item of the video on this page.
    let showing: String?

    init?(detail: VideoDetail, showing bvid: String) {
        if let collection = detail.collection, collection.episodes.count > 1 {
            title = collection.title
            note = "共 \(collection.episodeCount) 集"
            showing = collection.episodes.contains { $0.bvid == bvid } ? bvid : nil
            items = collection.episodes.enumerated().map { index, episode in
                let lockup = LockupModel(id: episode.bvid, title: episode.title, coverURL: VideoDetailArt.card(episode.cover),
                                         durationText: episode.durationText,
                                         meta: episode.views.map { "\(BiliFormat.count($0)) 播放" },
                                         badge: episode.bvid == bvid ? "当前" : "\(index + 1)",
                                         identifier: "videoDetail.episode.\(episode.bvid)")
                return Item(id: episode.bvid, bvid: episode.bvid, page: 1, cover: episode.cover, lockup: lockup)
            }
        } else if detail.parts.count > 1 {
            title = "分集"
            note = "共 \(detail.parts.count) P"
            showing = nil
            items = detail.parts.map { part in
                let id = "\(detail.bvid)#\(part.page)"
                let lockup = LockupModel(id: id, title: part.title, coverURL: VideoDetailArt.card(detail.cover),
                                         durationText: part.durationText, badge: "P\(part.page)",
                                         identifier: "videoDetail.episode.\(id)")
                return Item(id: id, bvid: detail.bvid, page: part.page, cover: detail.cover, lockup: lockup)
            }
        } else {
            return nil
        }
    }
}
