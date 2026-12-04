import SwiftUI
import AVKit
import MediaPlayer
import BiliKit

/// The tabs of the system info panel (swipe down while playing).
enum PlayerInfoTab: String, CaseIterable {
    case intro, episodes, related, comments, summary

    var title: String {
        switch self {
        case .intro: "简介"
        case .episodes: "选集"
        case .related: "相关推荐"
        case .comments: "评论"
        case .summary: "AI 总结"
        }
    }
}

/// Everything the session puts into the system `AVPlayerViewController`: the views over the picture
/// (danmaku, subtitles, the format tag, statistics), the transport-bar menus, the contextual
/// actions, the info panel's tabs, the title metadata and the chapters. Also its delegate.
@MainActor
final class PlayerChrome: NSObject, AVPlayerViewControllerDelegate {
    private unowned let session: PlaybackSession
    private var controller: AVPlayerViewController { session.controller }
    private var captionBottom: NSLayoutConstraint?
    private var statsView: UIView?
    private let dim = UIView()
    /// How many of the app's info tabs are on screen (one while the panel shows one of them).
    private var visibleTabs = 0
    private var tabs: [PlayerInfoTab: UIViewController] = [:]
    private var tabOrder: [PlayerInfoTab] = []
    private var actionKeys: [String] = []
    private var artworkURL: URL?
    private var artwork: UIImage?

    /// Subtitles sit this far above the bottom edge, and above the title block while the transport
    /// bar shows.
    static let captionInset: CGFloat = 96
    static let captionInsetWithBar: CGFloat = 440
    /// Where the system draws the transport bar's title block on tvOS 26: its left edge, and the top of
    /// its subtitle line (measured from the bottom of the screen).
    static let titleLeading: CGFloat = 86
    static let formatTagBottom: CGFloat = 334

    init(session: PlaybackSession) {
        self.session = session
    }

    func install() {
        controller.player = session.player
        controller.delegate = self
        controller.allowsPictureInPicturePlayback = true
        // Lets tvOS switch the display mode (frame rate + SDR/HDR10/Dolby Vision) to match the
        // asset's `preferredDisplayCriteria` when the user has Match Content enabled.
        controller.appliesPreferredDisplayCriteriaAutomatically = !LaunchOptions.flag("-noMatchContent")
        // The system 倍速 control in the transport bar.
        controller.speeds = [0.5, 0.75, 1, 1.25, 1.5, 2].map { AVPlaybackSpeed(rate: Float($0), localizedName: String(format: "%g×", $0)) }
        guard let overlay = controller.contentOverlayView else { return }

        // Darkens the picture while an info tab is open, as the prototype does.
        dim.backgroundColor = .black
        dim.alpha = 0
        dim.isUserInteractionEnabled = false
        dim.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(dim)
        NSLayoutConstraint.activate([
            dim.leadingAnchor.constraint(equalTo: overlay.leadingAnchor), dim.trailingAnchor.constraint(equalTo: overlay.trailingAnchor),
            dim.topAnchor.constraint(equalTo: overlay.topAnchor), dim.bottomAnchor.constraint(equalTo: overlay.bottomAnchor),
        ])

        let dm = session.danmaku.view
        dm.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(dm)
        NSLayoutConstraint.activate([
            dm.leadingAnchor.constraint(equalTo: overlay.leadingAnchor),
            dm.trailingAnchor.constraint(equalTo: overlay.trailingAnchor),
            dm.topAnchor.constraint(equalTo: overlay.topAnchor, constant: 26),
            dm.bottomAnchor.constraint(equalTo: overlay.bottomAnchor),
        ])

        // Subtitles sit above the danmaku.
        let caption = session.captions.label
        overlay.addSubview(caption)
        let bottom = caption.bottomAnchor.constraint(equalTo: overlay.bottomAnchor, constant: -Self.captionInset)
        captionBottom = bottom
        NSLayoutConstraint.activate([
            caption.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            bottom,
            caption.widthAnchor.constraint(lessThanOrEqualTo: overlay.widthAnchor, multiplier: 0.8),
        ])

        // The format tag sits on the title block of the system transport bar, above its subtitle line.
        let tag = UIHostingController(rootView: PlayerFormatTag(session: session))
        add(tag, to: overlay) { v in
            [v.leadingAnchor.constraint(equalTo: overlay.leadingAnchor, constant: Self.titleLeading),
             v.bottomAnchor.constraint(equalTo: overlay.bottomAnchor, constant: -Self.formatTagBottom)]
        }

        let stats = UIHostingController(rootView: StatsOverlay(monitor: session.monitor))
        statsView = stats.view
        add(stats, to: overlay) { v in
            [v.trailingAnchor.constraint(equalTo: overlay.trailingAnchor, constant: -Theme.Metrics.safeH),
             v.topAnchor.constraint(equalTo: overlay.topAnchor, constant: Theme.Metrics.safeV)]
        }
        refreshStats()
    }

    private func add(_ host: UIHostingController<some View>, to overlay: UIView, constraints: (UIView) -> [NSLayoutConstraint]) {
        host.sizingOptions = .intrinsicContentSize
        // Placed by its constraints alone: the overlay's safe area would pad it.
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.isUserInteractionEnabled = false
        host.view.translatesAutoresizingMaskIntoConstraints = false
        controller.addChild(host)
        overlay.addSubview(host.view)
        NSLayoutConstraint.activate(constraints(host.view))
        host.didMove(toParent: controller)
    }

    func refreshStats() {
        statsView?.isHidden = !session.settings.showStats
    }

    /// The menus, actions and tabs capture the session that owns the controller: let go of them when
    /// the session ends, so it and its player are freed.
    func tearDown() {
        controller.transportBarCustomMenuItems = []
        controller.contextualActions = []
        controller.customInfoViewControllers = []
        controller.player = nil
        tabs = [:]
        tabOrder = []
    }

    // MARK: - Title, artwork and chapters

    /// The title and subtitle of the transport bar, which the system also publishes to Now Playing.
    /// The artwork is not part of it: with artwork the system adds an info tab of its own, a second
    /// 简介 next to the player's. It goes to Now Playing directly instead.
    func refreshMetadata() {
        guard let item = session.player.currentItem else { return }
        var items = [Self.metadata(.commonIdentifierTitle, session.title)]
        if let subtitle = session.subtitle { items.append(Self.metadata(.iTunesMetadataTrackSubTitle, subtitle)) }
        item.externalMetadata = items
        loadArtwork()
    }

    private func loadArtwork() {
        guard let url = session.cover else { return }
        if url == artworkURL { publishArtwork(); return }
        artworkURL = url
        artwork = nil
        Task {
            guard let loaded = await ImagePipeline.shared.image(for: url, maxPixel: 1280), artworkURL == url else { return }
            artwork = loaded.image
            publishArtwork()
        }
    }

    /// Adds the cover to what the system player published to Now Playing. Called again when playback
    /// starts or resumes, in case the system republished its own entry without it.
    func publishArtwork() {
        guard let image = artwork else { return }
        let center = MPNowPlayingInfoCenter.default()
        var info = center.nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        center.nowPlayingInfo = info
    }

    /// 章节 first (the system lists them), then the 高能 moments as a group of their own.
    func refreshChapters() {
        guard let item = session.player.currentItem else { return }
        var groups: [AVNavigationMarkersGroup] = []
        if let chapters = session.info?.chapters, !chapters.isEmpty {
            groups.append(AVNavigationMarkersGroup(title: nil, timedNavigationMarkers: chapters.map(Self.marker)))
        }
        if let highlights = session.info?.highlights, !highlights.isEmpty {
            groups.append(AVNavigationMarkersGroup(title: "高能", timedNavigationMarkers: highlights.map(Self.marker)))
        }
        item.navigationMarkerGroups = groups
    }

    private static func marker(_ chapter: VideoChapter) -> AVTimedMetadataGroup {
        let range = CMTimeRange(start: CMTime(seconds: Double(chapter.start), preferredTimescale: 600),
                                duration: CMTime(seconds: Double(max(0, chapter.end - chapter.start)), preferredTimescale: 600))
        return AVTimedMetadataGroup(items: [metadata(.commonIdentifierTitle, chapter.title)], timeRange: range)
    }

    private static func metadata(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = value as NSString
        item.extendedLanguageTag = "und"
        return item
    }

    // MARK: - Contextual actions

    /// "从头播放" after a resume, and 跳过片头 / 跳过片尾 inside an episode's marked intro and outro.
    func refreshContextualActions(at time: Double) {
        var keys: [String] = []
        if session.offersRestart { keys.append("restart") }
        if let episode = session.currentEpisode {
            if let opening = episode.opening, opening.contains(time), opening.upperBound - time > 2 { keys.append("opening") }
            if let ending = episode.ending, ending.contains(time), ending.upperBound - time > 2 { keys.append("ending") }
        }
        keys += session.sponsorSkip.actionKeys(at: time)
        guard keys != actionKeys else { return }
        actionKeys = keys
        controller.contextualActions = keys.map { key in
            switch key {
            case "restart":
                UIAction(title: "从头播放", image: UIImage(systemName: "arrow.counterclockwise")) { [weak self] _ in
                    self?.session.restartFromBeginning()
                }
            case "opening":
                UIAction(title: "跳过片头", image: UIImage(systemName: "forward.end")) { [weak self] _ in
                    guard let end = self?.session.currentEpisode?.opening?.upperBound else { return }
                    self?.session.seek(to: end)
                }
            case _ where SponsorSkipPlayback.owns(key):
                session.sponsorSkip.action(for: key, in: session)
            default:
                UIAction(title: "跳过片尾", image: UIImage(systemName: "forward.end")) { [weak self] _ in
                    guard let end = self?.session.currentEpisode?.ending?.upperBound else { return }
                    self?.session.seek(to: end)
                }
            }
        }
    }

    // MARK: - Info panel

    func refreshTabs() {
        var order: [PlayerInfoTab] = [.intro]
        if session.hasEpisodeList { order.append(.episodes) }
        if !(session.detail?.related.isEmpty ?? true) { order.append(.related) }
        if session.aid != nil { order.append(.comments) }
        if session.summary != nil { order.append(.summary) }
        // `-playerTab <tab>` puts that tab first, so the panel opens on it.
        if let first = LaunchOptions.value("-playerTab").flatMap(PlayerInfoTab.init(rawValue:)), let i = order.firstIndex(of: first) {
            order.insert(order.remove(at: i), at: 0)
        }
        guard order != tabOrder else { return }
        tabOrder = order
        controller.customInfoViewControllers = order.map(tab)
    }

    private func tab(_ kind: PlayerInfoTab) -> UIViewController {
        if let existing = tabs[kind] { return existing }
        let session = self.session
        let content: AnyView = switch kind {
        case .intro: AnyView(PlayerIntroTab(session: session))
        case .episodes: AnyView(PlayerEpisodesTab(session: session))
        case .related: AnyView(PlayerRelatedTab(session: session))
        case .comments: AnyView(PlayerCommentsTab(session: session))
        case .summary: AnyView(PlayerSummaryTab(session: session))
        }
        let host = PanelTabController(rootView: AnyView(content.playerEnvironment(session)))
        host.onVisibilityChange = { [weak self] visible in self?.tabVisibilityChanged(visible) }
        host.title = kind.title
        host.preferredContentSize = CGSize(width: PlayerPanelMetrics.width, height: PlayerPanelMetrics.areaHeight)
        host.view.backgroundColor = .clear
        tabs[kind] = host
        return host
    }

    /// While one of the app's tabs is open the picture dims and danmaku step back.
    private func tabVisibilityChanged(_ visible: Bool) {
        visibleTabs = max(0, visibleTabs + (visible ? 1 : -1))
        let open = visibleTabs > 0
        UIView.animate(withDuration: 0.35) { [dim, session] in
            dim.alpha = open ? 0.45 : 0
            session.danmaku.view.alpha = open ? 0 : 1
        }
    }

    // MARK: - Transport-bar menus

    /// 弹幕, 字幕, 画质 and 更多 (倍速 is the system's own control).
    func refreshMenus() {
        controller.transportBarCustomMenuItems = [danmakuMenu(), subtitleMenu(), qualityMenu(), moreMenu()].compactMap { $0 }
    }

    private func danmakuMenu() -> UIMenu {
        let d = session.settings.danmaku
        let session = self.session
        func group<V: Equatable>(_ title: String, _ choices: [(V, String)], current: String,
                                 set: @escaping (inout DanmakuSettings, V) -> Void) -> UIMenu {
            UIMenu(title: title, options: .displayInline, children: choices.map { value, label in
                UIAction(title: label, state: label == current ? .on : .off) { _ in session.setDanmaku { set(&$0, value) } }
            })
        }
        let toggle = UIAction(title: "显示弹幕", image: UIImage(systemName: "text.bubble"), state: d.enabled ? .on : .off) { _ in
            session.setDanmaku { $0.enabled.toggle() }
        }
        return UIMenu(title: "弹幕", image: UIImage(systemName: d.enabled ? "text.bubble.fill" : "text.bubble"), children: [
            UIMenu(title: "", options: .displayInline, children: [toggle]),
            DanmakuMaskMenu.section(session),
            group("显示区域", DanmakuSettings.Area.allCases.map { ($0, $0.label) }, current: d.area.label) { $0.area = $1 },
            group("字号", DanmakuSettings.fontScales, current: DanmakuSettings.label(d.fontScale, in: DanmakuSettings.fontScales)) { $0.fontScale = $1 },
            group("不透明度", DanmakuSettings.opacities, current: DanmakuSettings.label(d.opacity, in: DanmakuSettings.opacities)) { $0.opacity = $1 },
            group("速度", DanmakuSettings.speeds, current: DanmakuSettings.label(d.scrollDuration, in: DanmakuSettings.speeds)) { $0.scrollDuration = $1 },
            group("密度", DanmakuSettings.densities, current: DanmakuSettings.label(d.maxOnScreen, in: DanmakuSettings.densities)) { $0.maxOnScreen = $1 },
        ])
    }

    private func subtitleMenu() -> UIMenu? {
        let captions = session.captions
        let session = self.session
        if captions.tracks.isEmpty {
            guard session.info?.subtitlesNeedLogin == true else { return nil }
            return UIMenu(title: "字幕", image: UIImage(systemName: "captions.bubble"), children: [
                UIAction(title: "登录后可用", image: UIImage(systemName: "qrcode")) { _ in session.showsLogin = true },
            ])
        }
        let off = UIAction(title: "关闭", state: captions.current == nil ? .on : .off) { _ in session.selectCaptions(nil) }
        let tracks = captions.tracks.map { track in
            UIAction(title: track.name, state: captions.current == track ? .on : .off) { _ in session.selectCaptions(track) }
        }
        return UIMenu(title: "字幕", image: UIImage(systemName: captions.current == nil ? "captions.bubble" : "captions.bubble.fill"),
                      children: [off] + tracks)
    }

    private func qualityMenu() -> UIMenu? {
        guard let p = session.prepared else { return nil }
        let options = p.availableQualities.compactMap(VideoQuality.init(rawValue:))
        guard options.count > 1 else { return nil }
        let session = self.session
        return UIMenu(title: "画质", image: UIImage(systemName: "sparkles.tv"), children: options.map { q in
            UIAction(title: q.label, state: q.rawValue == p.quality ? .on : .off) { _ in session.switchQuality(q) }
        })
    }

    private func moreMenu() -> UIMenu {
        let session = self.session
        let modes = PlayerPlayMode.allCases.map { mode in
            UIAction(title: mode.label, state: session.playMode == mode ? .on : .off) { _ in session.playMode = mode }
        }
        let timers = [UIAction(title: "不开启", state: session.sleepTimer == nil ? .on : .off) { _ in session.setSleepTimer(nil) }]
            + PlayerSleepTimer.choices.map { timer in
                UIAction(title: timer.label, state: session.sleepTimer == timer ? .on : .off) { _ in session.setSleepTimer(timer) }
            }
        let stats = UIAction(title: "统计信息", image: UIImage(systemName: "chart.bar.xaxis"),
                             state: session.settings.showStats ? .on : .off) { _ in session.setShowStats(!session.settings.showStats) }
        return UIMenu(title: "更多", image: UIImage(systemName: "ellipsis"), children: [
            UIMenu(title: "播放方式", options: .displayInline, children: modes),
            UIMenu(title: "睡眠定时", options: .displayInline, children: timers),
            UIMenu(title: "", options: .displayInline, children: [stats]),
        ])
    }

    // MARK: - AVPlayerViewControllerDelegate

    nonisolated func playerViewController(_ playerViewController: AVPlayerViewController,
                                          willTransitionToVisibilityOfTransportBar visible: Bool,
                                          with coordinator: AVPlayerViewControllerAnimationCoordinator) {
        MainActor.assumeIsolated {
            session.transportBar(visible: visible)
            captionBottom?.constant = -(visible ? Self.captionInsetWithBar : Self.captionInset)
            coordinator.addCoordinatedAnimations({ [weak self] in
                self?.controller.contentOverlayView?.layoutIfNeeded()
            }, completion: nil)
        }
    }

    nonisolated func playerViewControllerShouldAutomaticallyDismissAtPictureInPictureStart(_ playerViewController: AVPlayerViewController) -> Bool {
        // The player is a SwiftUI cover: the session closes it itself.
        false
    }

    nonisolated func playerViewControllerDidStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
        MainActor.assumeIsolated { session.pictureInPictureStarted() }
    }

    nonisolated func playerViewController(_ playerViewController: AVPlayerViewController,
                                          restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        MainActor.assumeIsolated { session.restoreFromPictureInPicture(completion: completionHandler) }
    }

    nonisolated func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
        MainActor.assumeIsolated { session.pictureInPictureStopped() }
    }
}

/// An info tab: reports when it is on screen.
private final class PanelTabController: UIHostingController<AnyView> {
    var onVisibilityChange: ((Bool) -> Void)?

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        onVisibilityChange?(true)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        onVisibilityChange?(false)
    }
}

extension View {
    /// What the views inside the player read from the environment. The info panel's tabs are
    /// hosted by the system player, outside the app's view tree, so they get it handed in here.
    func playerEnvironment(_ session: PlaybackSession) -> some View {
        environment(\.services, session.services)
            .environment(session.account)
            .environment(session.follows)
            .environment(session.coordinator)
            .preferredColorScheme(.dark)
    }
}
