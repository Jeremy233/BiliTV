import SwiftUI
import AVKit
import Observation
import BiliKit

/// The session that outlives its cover while picture in picture shows it.
@MainActor
enum PlaybackSessions {
    /// In picture in picture, with the cover closed.
    static var parked: PlaybackSession?
    /// On its way back from picture in picture to the full player.
    static var restoring: PlaybackSession?
}

/// One stay in the player, from the cover opening until it closes (or until picture in picture
/// ends). Owns the `AVPlayer` and the system `AVPlayerViewController`, loads each item into them
/// (the first one, the next one, another part, another quality) and keeps danmaku, subtitles, the
/// transport-bar menus, the info panel and the account's progress in step.
@MainActor @Observable
final class PlaybackSession {
    enum Phase: Equatable {
        case preparing
        case playing
        /// Something broke: the reason with its code; 重试 loads the item again.
        case failed(String)
        /// This episode cannot be played here (region, membership, purchase, DRM, not out yet).
        case unavailable(String)
    }

    let request: PlayRequest
    @ObservationIgnored let services: AppServices
    @ObservationIgnored let account: AccountStore
    @ObservationIgnored let follows: FollowStore
    @ObservationIgnored let coordinator: PlayerCoordinator
    /// The app's navigation, for leaving the player for another page (the uploader's).
    @ObservationIgnored let navigator: Navigator?
    @ObservationIgnored let settings = SettingsStore.shared

    private(set) var phase: Phase = .preparing
    private(set) var target: PlaybackTarget
    /// The first frame of the current item is on screen and playing; until then the poster stays up.
    private(set) var showsPicture = false
    private(set) var detail: VideoDetail?
    private(set) var season: PGCSeason?
    private(set) var info: PlayerInfo?
    private(set) var summary: AISummary?
    /// "1000+ 人正在看".
    private(set) var watching: String?
    private(set) var prepared: PreparedPlayback?
    private(set) var quality: VideoQuality
    /// 倍速, kept from one item to the next.
    private(set) var speed: Float = 1
    /// The "接下来播放" card or the finished state. Danmaku step back meanwhile.
    private(set) var ending: PlayerEnding? {
        didSet { if (ending == nil) != (oldValue == nil) { chrome?.updateDanmakuVisibility() } }
    }
    /// The QR login over the player, for an action that needs an account.
    var showsLogin = false
    var playMode: PlayerPlayMode { didSet { chrome?.refreshMenus() } }
    private(set) var sleepTimer: PlayerSleepTimer?
    /// The rest of a "播放全部" list.
    private(set) var queue: [PlayRequest]
    private(set) var transportBarVisible = false
    /// What the poster shows while an item loads, before its detail arrives.
    private(set) var loading: (title: String, cover: URL?)
    /// 追番 state of the season an episode belongs to.
    private(set) var seasonFollowed = false
    let actions: PlayerVideoActions
    /// The 评论 tab's comments: kept here, so they survive the tab going off screen and reload after
    /// a login.
    let comments = PlayerCommentsModel()

    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored let controller = AVPlayerViewController()
    @ObservationIgnored let danmaku: DanmakuController
    @ObservationIgnored let captions: SubtitleController
    @ObservationIgnored let monitor = PlaybackStatsMonitor()
    @ObservationIgnored let sponsorSkip = SponsorSkipPlayback()
    @ObservationIgnored private(set) var chrome: PlayerChrome!

    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var extrasTask: Task<Void, Never>?
    @ObservationIgnored private var progressTask: Task<Void, Never>?
    @ObservationIgnored private var renewTask: Task<Void, Never>?
    @ObservationIgnored private var kickTask: Task<Void, Never>?
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var itemObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var timeControlObservation: NSKeyValueObservation?
    /// The part whose danmaku are loaded.
    @ObservationIgnored private var danmakuCID = 0
    /// Asks every tenth of a second whether the first frame is ready, until it is (`revealPicture()`).
    @ObservationIgnored private var revealTask: Task<Void, Never>?
    /// When the current item went into the player, for the start's log lines.
    @ObservationIgnored private var itemBegan = ContinuousClock.now
    @ObservationIgnored private var timeObserver: Any?
    /// Where the item started when it resumed from history, for "从头播放".
    @ObservationIgnored private var resumedAt: Double?
    /// When "从头播放" could first be seen: the system shows contextual actions only while its
    /// transport bar is hidden, and it shows the bar for a few seconds when playback starts.
    @ObservationIgnored private var restartShownSince: Date?
    @ObservationIgnored private var sleepDeadline: Date?
    @ObservationIgnored private var lastReported: Int?
    /// Back on the "接下来播放" card: this item ends on 播放结束 instead.
    @ObservationIgnored private var upNextDeclined = false
    /// The item played to its end (and has not been sought back from it).
    @ObservationIgnored private var reachedEnd = false
    @ObservationIgnored private(set) var isClosed = false

    // Picture in picture
    @ObservationIgnored private(set) var isInPictureInPicture = false
    @ObservationIgnored private var restoreCompletion: ((Bool) -> Void)?

    /// Buffer (s) after which playback starts or resumes without waiting for AVPlayer.
    static let startBufferSeconds = 10.0
    /// How long "从头播放" is offered after a resume.
    static let resumeHintSeconds = 8.0
    /// How long before the end "接下来播放" appears, and how long its ring takes (SPEC 6.14).
    static let upNextLead = 5.0
    /// The card shows before the end only with at least this long to go: later than that (after a
    /// jump to the last seconds) it comes as the item ends, with its whole countdown.
    static let upNextLeast = 3.0
    /// How long before the end "下一集" is offered.
    static let nextEpisodeLead = 15.0

    init(request: PlayRequest, target: PlaybackTarget, services: AppServices, account: AccountStore, follows: FollowStore,
         coordinator: PlayerCoordinator, navigator: Navigator? = nil) {
        self.request = request
        self.target = target
        self.services = services
        self.account = account
        self.follows = follows
        self.coordinator = coordinator
        self.navigator = navigator
        quality = SettingsStore.shared.startQuality
        playMode = SettingsStore.shared.autoplayNext ? .autoNext : .pauseAtEnd
        queue = request.queue.isEmpty ? PlaybackSession.launchQueue() : request.queue
        loading = (request.title, request.cover)
        // The real segment loader is set for each item (`reload`), once its cid is known.
        danmaku = DanmakuController(settings: SettingsStore.shared.danmaku) { _ in [] }
        let interact = services.interact
        captions = SubtitleController { try await interact.captions($0) }
        actions = PlayerVideoActions(bvid: target.bvid ?? "", services: services, account: account, follows: follows, requireLogin: {})
        actions.requireLogin = { [weak self] in self?.showsLogin = true }
        danmaku.attach(to: player)
        captions.attach(to: player)
        captions.onSwitch = { [weak self] on in self?.danmaku.subtitlesOn = on }
        // A film's audio session: plays with the silent switch and allows picture in picture.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        chrome = PlayerChrome(session: self)
        chrome.install()
    }

    // MARK: - What is playing

    var currentEpisode: PGCEpisode? { target.episodeID.flatMap { season?.episode(id: $0) } }

    var currentPart: VideoPart? {
        guard case let .video(_, page) = target else { return nil }
        return detail?.parts.first { $0.page == page }
    }

    var title: String {
        switch target {
        case .video: detail?.title ?? loading.title
        case .episode: season?.title ?? loading.title
        }
    }

    /// "合集名 · 第 N 集", "UP 主 · P2 标题", the UP 主, or the episode.
    var subtitle: String? {
        if let episode = currentEpisode { return episode.displayTitle }
        guard let detail, case let .video(bvid, page) = target else { return nil }
        if let collection = detail.collection, let index = collection.episodes.firstIndex(where: { $0.bvid == bvid }) {
            return "\(collection.title) · 第 \(index + 1) 集"
        }
        if detail.parts.count > 1, let part = currentPart { return "\(detail.owner.name) · P\(page) \(part.title)" }
        return detail.owner.name.isEmpty ? nil : detail.owner.name
    }

    /// The subtitle of the system title area: the subtitle, then the picture ("1080P 60 · 杜比视界").
    var titleAreaSubtitle: String? {
        let parts = [subtitle, prepared?.pictureText].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var cover: URL? {
        if let episode = currentEpisode, let cover = episode.cover { return cover }
        return detail?.cover ?? loading.cover ?? season?.horizontalCover
    }

    /// Whether the 选集 tab has something to list: parts, a 合集, or a season's episodes.
    var hasEpisodeList: Bool {
        switch target {
        case .video: (detail?.collection?.episodes.count ?? 0) > 1 || (detail?.parts.count ?? 0) > 1
        case .episode: (season?.episodes.count ?? 0) > 1
        }
    }

    var aid: Int? { prepared.map(\.aid).flatMap { $0 > 0 ? $0 : nil } ?? detail?.aid ?? currentEpisode?.aid }
    var cid: Int? { prepared.map(\.cid).flatMap { $0 > 0 ? $0 : nil } ?? currentPart?.cid ?? currentEpisode?.cid }

    var currentTime: Double {
        let t = player.currentTime().seconds
        return t.isFinite ? t : 0
    }

    // MARK: - Loading items

    func start() {
        // `-playerStart <s>` resumes the first item there, as watch progress would (tests, screenshots).
        play(target, startAt: LaunchOptions.value("-playerStart").flatMap(Double.init) ?? request.startPosition)
        loadBlocklist()
    }

    /// `-playerDelay <s>` keeps the first stream that long in coming, as a slow network would, so the
    /// poster can be seen (tests, screenshots). The details that title the poster come as usual.
    @ObservationIgnored private var streamHold = LaunchOptions.value("-playerDelay").flatMap(Double.init)

    private func holdStreamIfAsked() async throws {
        guard let hold = streamHold else { return }
        streamHold = nil
        try await Task.sleep(for: .seconds(hold))
    }

    /// 同步账号屏蔽词: the account's keywords and patterns hide matching danmaku.
    private func loadBlocklist() {
        guard settings.danmaku.syncBlocklist, account.isLoggedIn else { return }
        let interact = services.interact
        Task {
            guard let list = try? await interact.danmakuBlocklist(), !list.isEmpty else { return }
            let patterns = list.patterns.compactMap { try? NSRegularExpression(pattern: $0) }
            let keywords = list.keywords
            danmaku.isBlocked = { d in
                if keywords.contains(where: { d.content.contains($0) }) { return true }
                let range = NSRange(d.content.startIndex..., in: d.content)
                return patterns.contains { $0.firstMatch(in: d.content, range: range) != nil }
            }
        }
    }

    /// Loads another item into the player: the next one, a part, an episode, a related video.
    /// `title` and `cover` show while it loads.
    func play(_ next: PlaybackTarget, title: String? = nil, cover: URL? = nil, startAt: Double? = nil) {
        if title != nil || cover != nil { loading = (title ?? "", cover) }
        countdownTask?.cancel()
        ending = nil
        loadTask?.cancel()
        loadTask = Task { await load(next, startAt: startAt, inPlace: false) }
    }

    /// The same item again (another quality, a retry, new stream addresses), from `position`.
    private func reload(at position: Double?) {
        loadTask?.cancel()
        let target = self.target
        loadTask = Task { await load(target, startAt: position, inPlace: phase == .playing) }
    }

    func retry() { reload(at: currentTime > 1 ? currentTime : request.startPosition) }

    func switchQuality(_ q: VideoQuality) {
        guard q != quality || prepared?.quality != q.rawValue else { return }
        quality = q
        reload(at: currentTime)
    }

    private func load(_ next: PlaybackTarget, startAt: Double?, inPlace: Bool) async {
        finishItem()
        target = next
        phase = .preparing
        // Another item: its poster fades in over the picture of the last one.
        revealTask?.cancel()
        revealTask = nil
        if !inPlace, showsPicture { withAnimation(Theme.Motion.fade) { showsPicture = false } }
        // Where `begin` will put the playhead, as far as is known before the duration is: the engine
        // fetches that part first.
        let startPosition = startAt.map { $0 > 5 ? $0 : 0 } ?? 0
        do {
            let p: PreparedPlayback
            switch next {
            case let .video(bvid, page):
                if detail?.bvid != bvid { detail = nil; summary = nil; loadDetail(bvid) }
                try await holdStreamIfAsked()
                var playInfo = try await services.playURL.playInfo(bvid: bvid, quality: quality)
                playInfo.page = page
                try Task.checkCancellation()
                p = try await services.proxy.prepare(playInfo, startPosition: startPosition, configuration: settings.proxy)
            case let .episode(epID):
                if season?.episode(id: epID) == nil {
                    // The streams are asked for now, next to the season, not after it.
                    await services.proxy.prewarmEpisode(epID: epID)
                    let loaded = try await services.browse.season(episodeID: epID)
                    season = loaded
                    seasonFollowed = loaded.user.isFollowing
                }
                if let season, let reason = season.unavailableReason { throw reason }
                if currentEpisode?.isRegionLimited == true { throw PGCPlaybackError.regionLocked }
                Task { await loadActions() }
                try await holdStreamIfAsked()
                try Task.checkCancellation()
                p = try await services.proxy.prepareEpisode(epID: epID, season: season, quality: quality,
                                                            startPosition: startPosition, configuration: settings.proxy)
            }
            try Task.checkCancellation()
            await begin(p, startAt: startAt)
        } catch let reason as PGCPlaybackError {
            guard !Task.isCancelled else { return }
            phase = .unavailable(reason.message)
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            print("[Player] prepare failed: \(error)")
            // A video that is gone or hidden cannot be tried again: said plainly, with no 重试.
            phase = playbackUnavailableReason(error).map(Phase.unavailable) ?? .failed(playbackErrorText(error))
        }
    }

    private func loadDetail(_ bvid: String) {
        Task {
            guard let d = try? await services.browse.videoDetail(bvid: bvid), target.bvid == bvid else { return }
            detail = d
            chrome.refreshMetadata()
            chrome.refreshTabs()
            await loadActions()
        }
    }

    /// Points 点赞, 投币, 收藏 and 关注 at what is playing and reads the account's state for it.
    private func loadActions() async {
        if let episode = currentEpisode {
            await actions.load(bvid: episode.bvid, aid: episode.aid, likes: nil, uploader: nil)
        } else if let detail, detail.bvid == target.bvid {
            await actions.load(bvid: detail.bvid, aid: detail.aid, likes: detail.stats.likes, uploader: detail.owner)
        }
    }

    /// Someone signed in (the QR login over the player) or out: what depends on the account loads
    /// again, so 点赞 shows the account's own state and the comments and the AI summary are complete.
    func accountChanged() {
        Task { await loadActions() }
        loadExtras()
        loadBlocklist()
        if let aid { Task { await comments.load(aid: aid, services: services, force: true) } }
    }

    private func begin(_ p: PreparedPlayback, startAt: Double?) async {
        prepared = p
        sponsorSkip.itemStarted(in: self)
        captions.reset()
        let item = AVPlayerItem(url: p.url)
        itemBegan = .now
        logStart("\(target.bvid ?? target.episodeID.map { "ep\($0)" } ?? "?") P\(currentPart?.page ?? 1), "
                 + "\(p.pictureText ?? "?") \(p.frameRate.map { String(format: "%.2f fps", $0) } ?? "? fps"), "
                 + "from \(startAt.map { String(format: "%.1f s", $0) } ?? "the start"), Match Content "
                 + "\(displayManager.map { $0.isDisplayCriteriaMatchingEnabled ? "on" : "off" } ?? "?")")
        observe(item)
        player.replaceCurrentItem(with: item)
        chrome.refreshMetadata()
        monitor.attach(to: player, requested: quality, sourceURL: p.url, btrEnabled: settings.proxy.btrEnabled)
        let danmakuService = services.danmaku
        let cid = p.cid
        let bvid = target.bvid
        let page = currentPart?.page ?? 1
        // Another quality, a lower one after a failure or renewed addresses of the same part keep
        // the comments on screen: reloading them took every comment off at each of those.
        if cid <= 0 || cid != danmakuCID {
            danmaku.reload { index in
                let resolved = cid > 0 ? cid : try await danmakuService.cid(bvid: bvid ?? "", page: page)
                return try await danmakuService.segment(cid: resolved, index: index)
            }
            danmakuCID = cid
        }
        DanmakuMaskView.begin(on: danmaku.view, player: player, aid: aid, cid: self.cid)
        resumedAt = nil
        // Resume only between 5 s and 95 % of the item (SPEC 6.14); later than that starts over.
        if let startAt, startAt > 5, let duration = try? await item.asset.load(.duration).seconds, duration.isFinite,
           startAt < duration * 0.95 {
            logStart(String(format: "seeking to %.2f s", startAt))
            let finished = await player.seek(to: CMTime(seconds: startAt, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            logStart(finished ? "sought" : "seek not finished")
            resumedAt = startAt
        }
        await waitForDisplayModeSwitch()
        guard !Task.isCancelled else { return }
        phase = .playing
        ending = nil
        upNextDeclined = false
        reachedEnd = false
        restartShownSince = nil
        player.play()
        startKicker()
        startProgressReporting()
        scheduleRenewal(p.expires)
        loadExtras()
        chrome.refreshMenus()
        chrome.refreshTabs()
        applyLaunchOptions()
    }

    /// Chapters, subtitles, the 正在看 count, the AI summary and the account's state for the item.
    private func loadExtras() {
        extrasTask?.cancel()
        info = nil
        watching = nil
        guard let aid, let cid else { return }
        let target = self.target
        let services = self.services
        extrasTask = Task {
            async let infoResult = try? services.browse.playerInfo(aid: aid, cid: cid)
            async let watchingResult = target.bvid != nil ? try? services.browse.watchingNow(bvid: target.bvid!, cid: cid) : nil
            let loaded = await infoResult
            guard !Task.isCancelled, self.target == target else { return }
            info = loaded
            // Before the subtitles, which may be downloaded here: the jump to where the account
            // stopped last time should not wait for them (and is not made at all once 15 s have played).
            applyResumeFromHistory(loaded)
            chrome.refreshChapters()
            await captions.setTracks(loaded?.subtitles ?? [], turnOn: settings.subtitlesOn, language: settings.subtitleLanguage)
            guard !Task.isCancelled, self.target == target else { return }
            chrome.refreshMenus()
            watching = await watchingResult ?? nil
            if let bvid = target.bvid, account.isLoggedIn, let mid = detail?.owner.mid {
                let loadedSummary = try? await services.interact.aiSummary(bvid: bvid, cid: cid, uploaderMID: mid)
                guard !Task.isCancelled, self.target == target else { return }
                summary = loadedSummary
                chrome.refreshTabs()
            }
        }
    }

    /// No position came with the request, but the account stopped here last time: go there.
    private func applyResumeFromHistory(_ info: PlayerInfo?) {
        guard request.startPosition == nil, LaunchOptions.value("-playerStart") == nil, resumedAt == nil,
              target == PlaybackTarget(request.kind),
              let info, let seconds = info.resumeSeconds, info.resumeCID == cid, currentTime < 15,
              let duration = player.currentItem?.duration.seconds, duration.isFinite,
              Double(seconds) > 5, Double(seconds) < duration * 0.95 else { return }
        player.seek(to: CMTime(seconds: Double(seconds), preferredTimescale: 600))
        resumedAt = Double(seconds)
        restartShownSince = nil
        ToastCenter.shared.show("从上次看到的 \(BiliFormat.duration(seconds)) 继续", systemImage: "clock.arrow.circlepath")
    }

    // MARK: - Item observation

    private func observe(_ item: AVPlayerItem) {
        statusObservation = item.observe(\.status) { [weak self] item, _ in
            switch item.status {
            case .failed: DispatchQueue.main.async { self?.itemFailed(item) }
            case .readyToPlay: DispatchQueue.main.async { self?.turnOffStreamSubtitles(item) }
            default: break
            }
        }
        itemObservers.append(NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                                    object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.itemEnded() }
        })
        // The engine opens more connections after a stall.
        let stallProxy = services.proxy
        itemObservers.append(NotificationCenter.default.addObserver(forName: AVPlayerItem.playbackStalledNotification,
                                                                    object: item, queue: .main) { _ in
            Task { await stallProxy.reportStall() }
        })
        // Match Content: the TV changes its frame rate or dynamic range for the video.
        itemObservers.append(NotificationCenter.default.addObserver(forName: .AVDisplayManagerModeSwitchStart, object: nil,
                                                                    queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.logStart("display mode switch starts") }
        })
        itemObservers.append(NotificationCenter.default.addObserver(forName: .AVDisplayManagerModeSwitchEnd, object: nil,
                                                                    queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.logStart("display mode switch ends") }
        })
        watchForFirstFrame()
        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if !self.showsPicture {
                    let status = switch player.timeControlStatus {
                    case .paused: "paused"
                    case .playing: "playing"
                    default: "waiting (\(player.reasonForWaitingToPlay?.rawValue ?? "?"))"
                    }
                    self.logStart(status)
                }
                guard player.timeControlStatus == .playing else { return }
                self.revealPicture()
                self.chrome.publishArtwork()
            }
        }
        let proxy = services.proxy
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                let rate = Double(self.player.rate)
                let ahead = self.player.currentItem.map(Self.bufferedAhead) ?? 0
                Task { await proxy.updatePlayback(position: time.seconds, rate: rate, bufferedAhead: ahead) }
                if self.restartShownSince == nil, rate > 0, !self.transportBarVisible { self.restartShownSince = Date() }
                self.sponsorSkip.observe(time.seconds, in: self)
                self.offerUpNext(at: time.seconds)
                self.chrome.refreshContextualActions(at: time.seconds)
                if let deadline = self.sleepDeadline, Date() >= deadline { self.sleepTimerFired() }
            }
        }
    }

    /// Asks the system player ten times a second, until the picture shows, whether its first frame
    /// is ready. Not key-value observing its `isReadyForDisplay`, which follows the player layer
    /// inside the system player (`keyPathsForValuesAffectingValue(forKey: "readyForDisplay")` is
    /// `playerLayerView.readyForDisplay`), so the observation reached that layer; it was never
    /// removed. Three crashes on the Apple TV (2026-12-07) were a layer freed while still key-value
    /// observed, during playback of real videos.
    private func watchForFirstFrame() {
        revealTask?.cancel()
        revealTask = Task { [weak self] in
            while let self, !Task.isCancelled, !self.isClosed, !self.showsPicture {
                self.revealPicture()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    /// The first frame is on screen and playback is under way: the poster gives way to the picture.
    private func revealPicture() {
        guard !showsPicture, !isClosed, phase == .playing, controller.isReadyForDisplay, player.timeControlStatus == .playing else { return }
        logStart("first frame")
        withAnimation(Theme.Motion.fade) { showsPicture = true }
    }

    /// One line about the start of an item: how long since it went into the player, where the
    /// playhead is, and whether the item and a frame are ready. Debug builds also keep the lines in
    /// `Library/Caches/player-start.log`, to be read from the Apple TV afterwards.
    private func logStart(_ what: String) {
        let since = ContinuousClock.now - itemBegan
        let item = switch player.currentItem?.status {
        case .readyToPlay: "ready"
        case .failed: "failed"
        default: "unknown"
        }
        let line = String(format: "[Player] start +%.2f s: %@ at %.2f s, item %@, frame %@", Double(since.components.seconds)
                          + Double(since.components.attoseconds) / 1e18, what, currentTime, item,
                          controller.isReadyForDisplay ? "ready" : "not ready")
        PlayerStartLog.write(line)
    }

    /// The display manager of the window the player is in: with Match Content on, the TV changes
    /// its frame rate or dynamic range for the video.
    private var displayManager: AVDisplayManager? {
        let window = controller.viewIfLoaded?.window
            ?? UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        return window?.avDisplayManager
    }

    private var displayModeSwitching: Bool { displayManager?.isDisplayModeSwitchInProgress ?? false }

    /// While the TV changes its display mode, the picture cannot show yet: started then, the sound
    /// would play alone and the picture join it later, past what was heard. Waits for the change,
    /// 8 s at most.
    private func waitForDisplayModeSwitch() async {
        guard displayModeSwitching else { return }
        logStart("waiting for the display mode switch")
        let deadline = ContinuousClock.now + .seconds(8)
        while displayModeSwitching, ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Seconds left in the item, when its duration is known.
    func remaining(at time: Double) -> Double? {
        guard let duration = player.currentItem?.duration.seconds, duration.isFinite, duration > 0 else { return nil }
        return duration - time
    }

    /// The app draws Bilibili's captions itself, so a subtitle track inside the stream (the mock
    /// sample has one) stays off rather than stacking on top of them.
    private func turnOffStreamSubtitles(_ item: AVPlayerItem) {
        Task {
            guard let legible = try? await item.asset.loadMediaSelectionGroup(for: .legible) else { return }
            item.select(nil, in: legible)
        }
    }

    /// Stops watching the current item and reports where it stopped.
    private func finishItem() {
        reportProgress()
        countdownTask?.cancel()
        extrasTask?.cancel()
        progressTask?.cancel()
        renewTask?.cancel()
        kickTask?.cancel()
        itemObservers.forEach(NotificationCenter.default.removeObserver)
        itemObservers = []
        statusObservation = nil
        timeControlObservation = nil
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player.pause()
        lastReported = nil
    }

    /// The item stopped playing: try one quality lower, or show the error.
    private func itemFailed(_ item: AVPlayerItem) {
        guard item === player.currentItem else { return }
        let error = item.error as NSError?
        print("[Player] item failed: \(error?.domain ?? "?") \(error?.code ?? 0) \(error?.localizedDescription ?? "?")")
        let lower = prepared?.availableQualities.compactMap(VideoQuality.init(rawValue:))
            .filter { $0.rawValue < (prepared?.quality ?? quality.rawValue) }.max { $0.rawValue < $1.rawValue }
        if let lower {
            let from = VideoQuality(rawValue: prepared?.quality ?? quality.rawValue)?.label ?? quality.label
            ToastCenter.shared.show("\(from)无法播放，已切换到\(lower.label)", systemImage: "exclamationmark.triangle")
            quality = lower
            reload(at: currentTime)
        } else {
            phase = .failed(error.map(playbackErrorText) ?? "视频无法播放")
        }
    }

    /// Bilibili's 4K streams are bursty (BV19u8BzREBk @126: 12.9 Mbps average, single 5 s
    /// segments up to 32.5 Mbps), and the playlist's BANDWIDTH honestly states that peak. On a
    /// ~20 Mbps link (the Apple TV measured 2.5–3 MB/s) AVPlayer's "minimize stalls" logic then
    /// waits ~50 s before the first frame, although the proxy keeps prefetching 45 s ahead faster
    /// than real time. So once `startBufferSeconds` are buffered, start (or resume after a stall)
    /// right away; AVPlayer still handles a real underrun.
    ///
    /// Not while the TV changes its display mode (see `waitForDisplayModeSwitch`), and not before a
    /// frame is ready, for `frameWaitTicks` at most: forced earlier, the sound plays alone while the
    /// picture is still on its way.
    private func startKicker() {
        kickTask?.cancel()
        kickTask = Task { [weak self] in
            var waitedForFrame = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self else { return }
                let player = self.player
                guard let item = player.currentItem, item.status != .failed,
                      player.timeControlStatus == .waitingToPlayAtSpecifiedRate,
                      player.reasonForWaitingToPlay == .toMinimizeStalls else { waitedForFrame = 0; continue }
                // (The item stays `.unknown` during this initial wait, so don't gate on readyToPlay.)
                let ahead = Self.bufferedAhead(item)
                guard ahead >= Self.startBufferSeconds, !self.displayModeSwitching else { continue }
                if !self.controller.isReadyForDisplay, waitedForFrame < Self.frameWaitTicks {
                    waitedForFrame += 1
                    continue
                }
                if !self.showsPicture { self.logStart(String(format: "kicked with %.1f s loaded", ahead)) }
                // Keep the speed picked in the 倍速 menu (it sets defaultRate).
                player.playImmediately(atRate: player.defaultRate > 0 ? player.defaultRate : 1)
            }
        }
    }

    /// How many of the kicker's half seconds it waits for a frame before starting without one.
    private static let frameWaitTicks = 6

    /// Seconds loaded ahead of the playhead.
    private static func bufferedAhead(_ item: AVPlayerItem) -> Double {
        let now = CMTimeGetSeconds(item.currentTime())
        return item.loadedTimeRanges.map(\.timeRangeValue)
            .map { CMTimeGetSeconds(CMTimeRangeGetEnd($0)) - max(now, CMTimeGetSeconds($0.start)) }
            .max() ?? 0
    }

    // MARK: - Progress → watch history

    /// Every 15 s while playing, and once when the item stops.
    private func startProgressReporting() {
        progressTask?.cancel()
        progressTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled, player.rate > 0 else { continue }
                reportProgress()
            }
        }
    }

    private func reportProgress() {
        guard prepared != nil, let aid, let cid, let item = player.currentItem else { return }
        let t = item.currentTime().seconds
        guard t.isFinite, t > 1 else { return }
        let ended = item.duration.seconds.isFinite && t >= item.duration.seconds - 1
        // Bilibili's history marks a finished video with -1.
        let seconds = ended ? -1 : Int(t)
        guard seconds != lastReported else { return }
        lastReported = seconds
        let interact = services.interact
        if let episode = currentEpisode, let season {
            let progress = PlayerEpisodeProgress(aid: aid, cid: cid, episodeID: episode.id, seasonID: season.seasonID,
                                           seasonType: season.seasonType, seconds: max(seconds, Int(t)))
            Task.detached { try? await interact.reportEpisodeProgress(progress) }
        } else {
            Task.detached { try? await interact.reportProgress(aid: aid, cid: cid, seconds: seconds) }
        }
    }

    // MARK: - Stream renewal

    /// Bilibili's stream addresses expire after a few hours: fetch new ones ten minutes before.
    private func scheduleRenewal(_ expires: Date?) {
        renewTask?.cancel()
        let debugDelay = LaunchOptions.value("-renewAfter").flatMap(Double.init)
        guard let expires = debugDelay.map({ Date().addingTimeInterval($0 + 600) }) ?? expires else { return }
        renewTask = Task {
            var due = expires.addingTimeInterval(-600)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(max(30, due.timeIntervalSinceNow)))
                guard !Task.isCancelled else { return }
                do {
                    guard let next = try await services.proxy.renew() else { return }
                    due = next.addingTimeInterval(-600)
                } catch is CancellationError {
                    return
                } catch {
                    print("[Player] renewing the stream failed: \(error)")
                    // Different streams now, or the addresses are about to lapse: start over in place.
                    if error is BiliPlaybackProxy.RenewError || expires.timeIntervalSinceNow < 120 {
                        reload(at: currentTime)
                        return
                    }
                    due = Date().addingTimeInterval(60)
                }
            }
        }
    }

    // MARK: - The end of an item

    /// From five seconds before the end, "接下来播放" offers what follows (SPEC 6.14), while the item
    /// plays on; the next one starts as it ends.
    private func offerUpNext(at time: Double) {
        guard ending == nil, playMode == .autoNext, !upNextDeclined, sleepTimer != .endOfItem, showsPicture, !showsLogin,
              player.rate > 0, let left = remaining(at: time), left <= Self.upNextLead, left >= Self.upNextLeast, time > Self.upNextLead,
              let next = nextUp() else { return }
        ending = .nextUp(next, countdown: left)
        prewarm(next)
    }

    /// The card is up: the next video's addresses are fetched while the last seconds play, so it
    /// starts without the two requests `prepare` would make first.
    private func prewarm(_ next: PlayerNextUp) {
        guard case let .video(bvid, page) = next.target else { return }
        let proxy = services.proxy
        Task { await proxy.prewarm(bvid: bvid, page: page) }
    }

    private func itemEnded() {
        reportProgress()
        reachedEnd = true
        if sleepTimer == .endOfItem {
            setSleepTimer(nil)
            ending = .finished
            return
        }
        if case .nextUp = ending {
            playUpNext()
            return
        }
        switch playMode {
        case .loopOne:
            reachedEnd = false
            player.seek(to: .zero)
            player.play()
        case .pauseAtEnd:
            ending = .finished
        case .autoNext:
            guard !upNextDeclined, let next = nextUp() else { ending = .finished; return }
            // The end came without the card (a very short item, or a jump to the end): offer it now,
            // with its whole countdown.
            ending = .nextUp(next, countdown: Self.upNextLead)
            prewarm(next)
            countdownTask?.cancel()
            countdownTask = Task {
                try? await Task.sleep(for: .seconds(Self.upNextLead))
                guard !Task.isCancelled, case .nextUp = ending, !showsLogin else { return }
                playUpNext()
            }
        }
    }

    /// What follows this item: the "播放全部" list, then the 合集's next video, the next part, the
    /// first related video; for an episode, the season's next episode. Without `related`, only what
    /// comes next in order: what "下一集" plays.
    func nextUp(includingRelated: Bool = true) -> PlayerNextUp? {
        if let first = queue.first, let next = PlaybackTarget(first.kind) {
            return PlayerNextUp(target: next, title: first.title.isEmpty ? "下一个视频" : first.title, cover: first.cover,
                          startPosition: first.startPosition, queue: Array(queue.dropFirst()))
        }
        switch target {
        case let .video(bvid, page):
            guard let detail else { return nil }
            if let episodes = detail.collection?.episodes, let i = episodes.firstIndex(where: { $0.bvid == bvid }), i + 1 < episodes.count {
                let e = episodes[i + 1]
                return PlayerNextUp(target: .video(bvid: e.bvid, page: 1), title: e.title, cover: e.cover)
            }
            if page < detail.parts.count {
                let part = detail.parts[page]
                return PlayerNextUp(target: .video(bvid: bvid, page: page + 1), title: "P\(part.page) \(part.title)", cover: detail.cover)
            }
            if includingRelated, let r = detail.related.first {
                return PlayerNextUp(target: .video(bvid: r.bvid, page: 1), title: r.title, cover: r.cover)
            }
        case let .episode(epID):
            guard let episodes = season?.episodes, let i = episodes.firstIndex(where: { $0.id == epID }), i + 1 < episodes.count else { return nil }
            let e = episodes[i + 1]
            return PlayerNextUp(target: .episode(epID: e.id), title: e.displayTitle, cover: e.cover)
        }
        return nil
    }

    /// Plays what the card or "下一集" offers, now.
    func play(_ next: PlayerNextUp) {
        if let rest = next.queue { queue = rest }
        play(next.target, title: next.title, cover: next.cover, startAt: next.startPosition)
    }

    func playUpNext() {
        guard case let .nextUp(next, _) = ending else { return }
        play(next)
    }

    /// Back on the "接下来播放" card: the item plays to its end and stops on 播放结束.
    func cancelUpNext() {
        countdownTask?.cancel()
        upNextDeclined = true
        ending = reachedEnd ? .finished : nil
    }

    func replay() {
        countdownTask?.cancel()
        ending = nil
        upNextDeclined = false
        reachedEnd = false
        player.seek(to: .zero)
        player.play()
    }

    /// The end's cover went away without a choice: as Back on what it showed.
    func endingWentAway() {
        if case .nextUp = ending { cancelUpNext() } else { ending = nil }
    }

    /// Why the item does not play, for the poster.
    struct Problem: Equatable {
        let title: String
        let message: String
        /// A failure can be tried again; a restriction cannot.
        let canRetry: Bool
    }

    var problem: Problem? {
        switch phase {
        case let .failed(message): Problem(title: "播放出错", message: message, canRetry: true)
        case let .unavailable(reason): Problem(title: "无法在这里播放", message: reason, canRetry: false)
        case .preparing, .playing: nil
        }
    }

    // MARK: - Settings changed in the player

    func setDanmaku(_ change: (inout DanmakuSettings) -> Void) {
        var s = settings.danmaku
        change(&s)
        settings.danmaku = s
        danmaku.apply(s)
        chrome.refreshMenus()
    }

    func selectCaptions(_ track: PlayerSubtitleOption?) {
        Task {
            await captions.select(track)
            chrome.refreshMenus()
        }
    }

    func setSleepTimer(_ timer: PlayerSleepTimer?) {
        sleepTimer = timer
        if case let .minutes(m)? = timer { sleepDeadline = Date().addingTimeInterval(Double(m) * 60) } else { sleepDeadline = nil }
        chrome.refreshMenus()
        if let timer { ToastCenter.shared.show(timer == .endOfItem ? "将在本集播完后暂停" : "将在 \(timer.label)后暂停", systemImage: "moon.zzz") }
    }

    private func sleepTimerFired() {
        setSleepTimer(nil)
        player.pause()
        ToastCenter.shared.show("睡眠定时已到，已暂停播放", systemImage: "moon.zzz")
    }

    func setShowStats(_ on: Bool) {
        settings.showStats = on
        chrome.refreshStats()
        chrome.refreshMenus()
    }

    /// 倍速. The rate stays for the items that follow.
    func setSpeed(_ rate: Float) {
        speed = rate
        player.defaultRate = rate
        if player.rate > 0 { player.rate = rate }
        chrome.refreshMenus()
    }

    /// 空降助手 from the player's 更多 menu: off, or on in one of its modes. The same setting as in 设置.
    func setSponsorSkip(_ mode: SponsorSkipSettings.Mode?) {
        let s = SponsorSkipSettings.shared
        if let mode { s.mode = mode }
        s.isOn = mode != nil
        // Looks the part up now that it is on, or forgets it.
        sponsorSkip.itemStarted(in: self)
        chrome.refreshMenus()
    }

    func seek(to seconds: Double) {
        if ending != nil { countdownTask?.cancel(); ending = nil }
        reachedEnd = false
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
    }

    /// "从头播放" is offered for its first seconds on screen after a resume.
    var offersRestart: Bool {
        guard settings.resumeHint, resumedAt != nil else { return false }
        guard let since = restartShownSince else { return true }
        return Date().timeIntervalSince(since) < Self.resumeHintSeconds
    }

    func restartFromBeginning() {
        resumedAt = nil
        seek(to: 0)
    }

    func transportBar(visible: Bool) { transportBarVisible = visible }

    func toggleSeasonFollow() {
        guard let season else { return }
        guard account.isLoggedIn else { showsLogin = true; return }
        let on = !seasonFollowed
        Task {
            do {
                try await services.interact.setSeasonFollow(seasonID: season.seasonID, on)
                seasonFollowed = on
                ToastCenter.shared.show(on ? "已追番" : "已取消追番", systemImage: on ? "heart.fill" : "heart")
            } catch {
                ToastCenter.shared.show(actionErrorText(error), systemImage: "exclamationmark.triangle")
            }
        }
    }

    // MARK: - Leaving for another page

    /// 简介's uploader: the player closes over the uploader's page. Opened from that very page, the
    /// player only closes, so Back does not walk through the same page twice.
    func openUploader(_ owner: VideoOwner) {
        guard owner.mid > 0, let navigator else { return }
        if case let .uploader(mid, _)? = navigator.top, mid == owner.mid {} else {
            navigator.push(.uploader(mid: owner.mid, name: owner.name))
        }
        coordinator.stop()
    }

    // MARK: - Picture in picture

    /// The picture went into the corner: close the cover so the user can browse, and keep the
    /// session alive until picture in picture ends.
    func pictureInPictureStarted() {
        isInPictureInPicture = true
        PlaybackSessions.parked = self
        coordinator.stop()
    }

    /// The user asked for the full player back: present it again with this session.
    func restoreFromPictureInPicture(completion: @escaping (Bool) -> Void) {
        PlaybackSessions.parked = nil
        PlaybackSessions.restoring = self
        restoreCompletion = completion
        coordinator.play(request)
    }

    /// The player is on screen again after picture in picture.
    func didRestore() {
        restoreCompletion?(true)
        restoreCompletion = nil
    }

    func pictureInPictureStopped() {
        isInPictureInPicture = false
        // Closed from the corner without coming back: the session ends here.
        if PlaybackSessions.parked === self {
            PlaybackSessions.parked = nil
            Task { await close() }
        }
    }

    // MARK: - Closing

    /// Ends the session: reports progress, stops the streams and lets go of the player.
    func close() async {
        guard !isClosed else { return }
        isClosed = true
        loadTask?.cancel()
        revealTask?.cancel()
        revealTask = nil
        finishItem()
        DanmakuMaskView.end(on: danmaku.view)
        danmaku.detach()
        captions.detach()
        monitor.detach()
        player.replaceCurrentItem(with: nil)
        chrome.tearDown()
        await services.proxy.stop()
    }

    // MARK: - Launch options (screenshots and tests)

    @ObservationIgnored private var appliedLaunchOptions = false

    /// `-playerQueue BV…,BV…` hands in a "播放全部" list of mock videos, as another screen would.
    private static func launchQueue() -> [PlayRequest] {
        guard let list = LaunchOptions.value("-playerQueue") else { return [] }
        return list.split(separator: ",").compactMap { bvid in
            MockCatalog.videos.first { $0.bvid == bvid }.map { PlayRequest.video($0) }
        }
    }

    /// `-playerSeek end` jumps to eight seconds before the end, so "接下来播放" comes in its time;
    /// `-playerSeek <s>` to a position. As soon as the stream knows its duration, which a busy
    /// simulator can take most of a minute to learn.
    private func applyLaunchOptions() {
        guard !appliedLaunchOptions, let value = LaunchOptions.value("-playerSeek") else { return }
        appliedLaunchOptions = true
        Task {
            guard let item = player.currentItem else { return }
            var duration = item.duration.seconds
            for _ in 0..<240 where !duration.isFinite {
                try? await Task.sleep(for: .milliseconds(250))
                duration = item.duration.seconds
            }
            guard duration.isFinite else { return }
            let position = value == "end" ? duration - 8 : min(Double(value) ?? 0, duration - 1)
            await player.seek(to: CMTime(seconds: position, preferredTimescale: 600))
            player.play()
        }
    }
}

/// The lines about how each item starts: printed, and in debug builds also kept in
/// `Library/Caches/player-start.log` (it starts over past 256 KB), to be read from the Apple TV
/// afterwards with `xcrun devicectl device copy from --domain-type appDataContainer`.
enum PlayerStartLog {
    static func write(_ line: String) {
        print(line)
        #if DEBUG
        let stamped = "\(Date().formatted(.iso8601.time(includingFractionalSeconds: true))) \(line)\n"
        queue.async {
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            guard size < 256 << 10, let handle = try? FileHandle(forWritingTo: url) else {
                try? Data(stamped.utf8).write(to: url)
                return
            }
            handle.seekToEndOfFile()
            handle.write(Data(stamped.utf8))
            try? handle.close()
        }
        #endif
    }

    #if DEBUG
    private static let queue = DispatchQueue(label: "player-start.log")
    private static let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("player-start.log")
    #endif
}
