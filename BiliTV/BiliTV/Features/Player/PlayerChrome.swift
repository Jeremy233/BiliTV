import SwiftUI
import AVKit
import MediaPlayer
import BiliKit

/// The app's tabs of the system info panel (swipe down while playing). Chapters are the system's
/// own tab, from the item's navigation markers.
enum PlayerInfoTab: String, CaseIterable {
    case intro, episodes, related, comments

    var title: String {
        switch self {
        case .intro: "简介"
        case .episodes: "选集"
        case .related: "推荐"
        case .comments: "评论"
        }
    }
}

/// Everything the session puts into the system `AVPlayerViewController`: the views over the picture
/// (danmaku, subtitles, statistics), the three transport-bar items, the contextual buttons, the info
/// panel's tabs, the title metadata and the chapters. Also its delegate.
@MainActor
final class PlayerChrome: NSObject, AVPlayerViewControllerDelegate {
    private unowned let session: PlaybackSession
    private var controller: AVPlayerViewController { session.controller }
    private var captionBottom: NSLayoutConstraint?
    private var statsView: UIView?
    private let dim = UIView()
    /// The app's info tabs on screen: one while the panel shows one of them.
    private var tabsOnScreen: Set<PlayerInfoTab> = []
    private var tabs: [PlayerInfoTab: UIViewController] = [:]
    private var tabOrder: [PlayerInfoTab] = []
    private var actionKeys: [String] = []
    private var artworkURL: URL?
    private var artwork: UIImage?

    /// Subtitles sit this far above the bottom edge, and above the title block while the transport
    /// bar shows.
    static let captionInset: CGFloat = 96
    static let captionInsetWithBar: CGFloat = 440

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
        // 倍速 and 字幕 are in 更多: no controls of the system's own for them beside the three items.
        // (The app draws Bilibili's subtitles itself; a track inside the stream stays off.)
        controller.speeds = []
        controller.allowedSubtitleOptionLanguages = []
        guard let overlay = controller.contentOverlayView else { return }

        // Darkens the picture while one of the app's info tabs is open.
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
        #if DEBUG
        overlay.addSubview(PlayerOverlayProbe { [weak self] in self?.overlayState ?? "" })
        #endif

        let stats = UIHostingController(rootView: StatsOverlay(monitor: session.monitor))
        statsView = stats.view
        stats.sizingOptions = .intrinsicContentSize
        // Placed by its constraints alone: the overlay's safe area would pad it.
        stats.safeAreaRegions = []
        stats.view.backgroundColor = .clear
        stats.view.isUserInteractionEnabled = false
        stats.view.translatesAutoresizingMaskIntoConstraints = false
        controller.addChild(stats)
        overlay.addSubview(stats.view)
        NSLayoutConstraint.activate([
            stats.view.trailingAnchor.constraint(equalTo: overlay.trailingAnchor, constant: -Theme.Metrics.safeH),
            stats.view.topAnchor.constraint(equalTo: overlay.topAnchor, constant: Theme.Metrics.safeV),
        ])
        stats.didMove(toParent: controller)
        refreshStats()
    }

    func refreshStats() {
        statsView?.isHidden = !session.settings.showStats
    }

    #if DEBUG
    /// "danmaku shown 12 · dim off": whether danmaku show (and how many are on screen) and whether the
    /// picture is dimmed, for UI tests.
    private var overlayState: String {
        let view = session.danmaku.view
        let shown = !view.isHidden && view.alpha > 0.01
        return "danmaku \(shown ? "shown" : "hidden") \(view.container.sublayers?.count ?? 0) · dim \(dim.alpha > 0.01 ? "on" : "off")"
    }
    #endif

    /// The menus, actions and tabs capture the session that owns the controller: let go of them when
    /// the session ends, so it and its player are freed.
    func tearDown() {
        controller.transportBarCustomMenuItems = []
        controller.contextualActions = []
        controller.customInfoViewControllers = []
        controller.player = nil
        tabs = [:]
        tabOrder = []
        tabsOnScreen = []
    }

    // MARK: - Title, artwork and chapters

    /// The title and subtitle of the transport bar, which the system also publishes to Now Playing.
    /// The artwork is not part of it: with artwork the system adds an info tab of its own, a second
    /// 简介 next to the player's. It goes to Now Playing directly instead.
    func refreshMetadata() {
        guard let item = session.player.currentItem else { return }
        var items = [Self.metadata(.commonIdentifierTitle, session.title)]
        if let subtitle = session.titleAreaSubtitle { items.append(Self.metadata(.iTunesMetadataTrackSubTitle, subtitle)) }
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

    /// The system lists the chapters in its own 章节 tab and marks them on the progress bar; the 高能
    /// moments follow as a group of their own.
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

    // MARK: - Contextual buttons

    /// 从头播放 for the first seconds after a resume; 跳过 inside an episode's marked intro or outro
    /// or a 空降助手 segment; 下一集 in the last fifteen seconds before what follows in order.
    func refreshContextualActions(at time: Double) {
        var keys: [String] = []
        if session.offersRestart { keys.append("restart") }
        if let episode = session.currentEpisode {
            if let opening = episode.opening, opening.contains(time), opening.upperBound - time > 2 { keys.append("opening") }
            if let ending = episode.ending, ending.contains(time), ending.upperBound - time > 2 { keys.append("ending") }
        }
        keys += session.sponsorSkip.actionKeys(at: time)
        if session.ending == nil, let left = session.remaining(at: time), left <= PlaybackSession.nextEpisodeLead,
           session.nextUp(includingRelated: false) != nil {
            keys.append("next")
        }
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
            case "ending":
                UIAction(title: "跳过片尾", image: UIImage(systemName: "forward.end")) { [weak self] _ in
                    guard let end = self?.session.currentEpisode?.ending?.upperBound else { return }
                    self?.session.seek(to: end)
                }
            case "next":
                UIAction(title: "下一集", image: UIImage(systemName: "forward.fill")) { [weak self] _ in
                    guard let session = self?.session, let next = session.nextUp(includingRelated: false) else { return }
                    session.play(next)
                }
            default:
                session.sponsorSkip.action(for: key, in: session)
            }
        }
    }

    // MARK: - Info panel

    /// 简介, then 选集 when there is a list, 推荐 and 评论: four at most (SPEC 6.14).
    func refreshTabs() {
        var order: [PlayerInfoTab] = [.intro]
        if session.hasEpisodeList { order.append(.episodes) }
        if !(session.detail?.related.isEmpty ?? true) { order.append(.related) }
        if session.aid != nil { order.append(.comments) }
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
        }
        let host = PanelTabController(rootView: AnyView(content.playerEnvironment(session)))
        host.onVisibilityChange = { [weak self] onScreen in self?.tabVisibilityChanged(kind, onScreen: onScreen) }
        host.title = kind.title
        tabs[kind] = host
        return host
    }

    private func tabVisibilityChanged(_ kind: PlayerInfoTab, onScreen: Bool) {
        let wasOpen = !tabsOnScreen.isEmpty
        if onScreen { tabsOnScreen.insert(kind) } else { tabsOnScreen.remove(kind) }
        if tabsOnScreen.isEmpty == wasOpen { refreshOverlay(duration: 0.35) }
    }

    /// While one of the app's tabs is on screen the picture dims; danmaku step back then and while
    /// the end card shows. Called when either changes, so neither undoes the other.
    func refreshOverlay(duration: TimeInterval) {
        let open = !tabsOnScreen.isEmpty
        UIView.animate(withDuration: duration) { [dim, session] in
            dim.alpha = open ? PlayerPanelMetrics.dim : 0
            session.danmaku.view.alpha = open || session.ending != nil ? 0 : 1
        }
    }

    // MARK: - Transport bar: 弹幕, 画质, 更多

    /// The three items (SPEC 6.14). tvOS 26 draws a transport-bar item as a round button that shows
    /// its image and nothing else (an item without one is left out), so each item's name is drawn
    /// as its image: words the user can read, where the system would put a symbol.
    func refreshMenus() {
        controller.transportBarCustomMenuItems = [danmakuToggle(), qualityMenu(), moreMenu()].compactMap { $0 }
    }

    /// 弹幕: one press turns danmaku on or off; struck through while they are off.
    private func danmakuToggle() -> UIAction {
        let on = session.settings.danmaku.enabled
        return UIAction(title: on ? "弹幕：开" : "弹幕：关", image: TransportLabel.image("弹幕", struckThrough: !on),
                        state: on ? .on : .off) { [weak self] _ in
            self?.session.setDanmaku { $0.enabled.toggle() }
        }
    }

    /// 画质: titled with the quality playing, the ones the video has listed with a tick on it.
    private func qualityMenu() -> UIMenu? {
        guard let p = session.prepared else { return nil }
        let options = p.availableQualities.compactMap(VideoQuality.init(rawValue:))
        let current = p.quality.flatMap(VideoQuality.init(rawValue:)) ?? session.quality
        guard !options.isEmpty else { return nil }
        let session = self.session
        return UIMenu(title: "画质：\(current.label)", image: TransportLabel.image("画质"), children: options.map { q in
            UIAction(title: q.label, state: q == current ? .on : .off) { _ in session.switchQuality(q) }
        })
    }

    /// 更多, in the order of SPEC 6.14: 倍速, 字幕, 播放方式, 弹幕设置, 空降助手, 人像防挡, 统计信息.
    private func moreMenu() -> UIMenu {
        let session = self.session
        let stats = UIAction(title: "统计信息", image: UIImage(systemName: "chart.bar.xaxis"),
                             state: session.settings.showStats ? .on : .off) { _ in session.setShowStats(!session.settings.showStats) }
        let items: [UIMenuElement?] = [speedMenu(), subtitleMenu(), playModeMenu(), danmakuSettingsMenu(), sponsorSkipMenu(),
                                       DanmakuMaskMenu.toggle(session), stats]
        return UIMenu(title: "更多", image: TransportLabel.image("更多"), children: items.compactMap { $0 })
    }

    /// A submenu that picks one value; its subtitle says which.
    private func picker<V: Equatable>(_ title: String, image: String, _ choices: [(V, String)], current: V,
                                      set: @escaping (V) -> Void) -> UIMenu {
        UIMenu(title: title, subtitle: choices.first { $0.0 == current }?.1, image: UIImage(systemName: image),
               children: choices.map { value, label in
                   UIAction(title: label, state: value == current ? .on : .off) { _ in set(value) }
               })
    }

    private func speedMenu() -> UIMenu {
        let session = self.session
        let rates: [(Float, String)] = [0.5, 0.75, 1, 1.25, 1.5, 2].map { ($0, String(format: "%g×", $0)) }
        return picker("倍速", image: "gauge.with.dots.needle.67percent", rates, current: session.speed) { session.setSpeed($0) }
    }

    private func subtitleMenu() -> UIMenu? {
        let captions = session.captions
        let session = self.session
        if captions.tracks.isEmpty {
            guard session.info?.subtitlesNeedLogin == true else { return nil }
            return UIMenu(title: "字幕", subtitle: "登录后可用", image: UIImage(systemName: "captions.bubble"), children: [
                UIAction(title: "扫码登录", image: UIImage(systemName: "qrcode")) { _ in session.showsLogin = true },
            ])
        }
        let choices: [(PlayerSubtitleOption?, String)] = [(nil, "关闭")] + captions.tracks.map { ($0, $0.name) }
        return picker("字幕", image: "captions.bubble", choices, current: captions.current) { session.selectCaptions($0) }
    }

    /// 播放方式, with 定时暂停 under it.
    private func playModeMenu() -> UIMenu {
        let session = self.session
        let modes = PlayerPlayMode.allCases.map { mode in
            UIAction(title: mode.label, state: session.playMode == mode ? .on : .off) { _ in session.playMode = mode }
        }
        let timers = [UIAction(title: "不开启", state: session.sleepTimer == nil ? .on : .off) { _ in session.setSleepTimer(nil) }]
            + PlayerSleepTimer.choices.map { timer in
                UIAction(title: timer.label, state: session.sleepTimer == timer ? .on : .off) { _ in session.setSleepTimer(timer) }
            }
        return UIMenu(title: "播放方式", subtitle: session.playMode.label, image: UIImage(systemName: "repeat"), children: [
            UIMenu(title: "", options: .displayInline, children: modes),
            UIMenu(title: "定时暂停", options: .displayInline, children: timers),
        ])
    }

    /// 弹幕设置: area, size, opacity, speed and density, as in 设置.
    private func danmakuSettingsMenu() -> UIMenu {
        let d = session.settings.danmaku
        let session = self.session
        func set<V>(_ apply: @escaping (inout DanmakuSettings, V) -> Void) -> (V) -> Void {
            { value in session.setDanmaku { apply(&$0, value) } }
        }
        return UIMenu(title: "弹幕设置", image: UIImage(systemName: "slider.horizontal.3"), children: [
            picker("显示区域", image: "rectangle.tophalf.filled", DanmakuSettings.Area.allCases.map { ($0, $0.label) }, current: d.area,
                   set: set { $0.area = $1 }),
            picker("字号", image: "textformat.size", DanmakuSettings.fontScales, current: d.fontScale, set: set { $0.fontScale = $1 }),
            picker("不透明度", image: "circle.lefthalf.filled", DanmakuSettings.opacities, current: d.opacity, set: set { $0.opacity = $1 }),
            picker("速度", image: "hare", DanmakuSettings.speeds, current: d.scrollDuration, set: set { $0.scrollDuration = $1 }),
            picker("密度", image: "square.grid.3x3", DanmakuSettings.densities, current: d.maxOnScreen, set: set { $0.maxOnScreen = $1 }),
        ])
    }

    /// 空降助手: off, or on in one of its modes. While it is off, the menu says what turning it on
    /// sends, as 设置 does (SPEC 6.20).
    private func sponsorSkipMenu() -> UIMenu {
        let s = SponsorSkipSettings.shared
        let session = self.session
        let current: SponsorSkipSettings.Mode? = s.isOn ? s.mode : nil
        let choices: [(SponsorSkipSettings.Mode?, String)] = [(nil, "关闭")] + SponsorSkipSettings.Mode.allCases.map { ($0, $0.label) }
        let options = UIMenu(title: s.isOn ? "" : "片段数据来自第三方社区。开启后会把在播视频的编号发送给该服务。",
                             options: .displayInline, children: choices.map { mode, label in
                                 UIAction(title: label, state: mode == current ? .on : .off) { _ in session.setSponsorSkip(mode) }
                             })
        return UIMenu(title: "空降助手", subtitle: current?.label ?? "关闭", image: UIImage(systemName: "forward.end"), children: [options])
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

/// The name of a transport-bar item drawn as its image: two characters in the system font, sized
/// like the symbols of the system's own items. A template, so the system tints it as it tints its
/// symbols, light at rest and dark on the focused button.
private enum TransportLabel {
    static func image(_ text: String, struckThrough: Bool = false) -> UIImage {
        let font = UIFont.systemFont(ofSize: 24, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
        let size = (text as NSString).size(withAttributes: attributes)
        let canvas = CGSize(width: ceil(size.width), height: ceil(size.height))
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        return UIGraphicsImageRenderer(size: canvas, format: format).image { ctx in
            (text as NSString).draw(at: .zero, withAttributes: attributes)
            guard struckThrough else { return }
            // A diagonal line across the word, as a crossed-out symbol says "off".
            let cg = ctx.cgContext
            cg.setStrokeColor(UIColor.white.cgColor)
            cg.setLineWidth(2.5)
            cg.setLineCap(.round)
            cg.move(to: CGPoint(x: 1, y: canvas.height - 2))
            cg.addLine(to: CGPoint(x: canvas.width - 1, y: 2))
            cg.strokePath()
        }
        .withRenderingMode(.alwaysTemplate)
    }
}

#if DEBUG
/// An invisible accessibility element over the picture: UI tests read what `read` says.
private final class PlayerOverlayProbe: UIView {
    private let read: () -> String

    init(read: @escaping () -> String) {
        self.read = read
        super.init(frame: CGRect(x: 0, y: 0, width: 2, height: 2))
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityIdentifier = "player.overlay"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var accessibilityValue: String? {
        get { read() }
        set {}
    }
}
#endif

/// An info tab: the tab's SwiftUI page in a container of a fixed size, which reports when it is on
/// screen.
///
/// The system sizes the panel by the size the tab's view reports. A hosting view reports its
/// content's ideal size, and that changed once the system had laid the tab out in the closed panel
/// (简介 with its description and AI 总结: 1189 pt instead of 817): the next time the panel opened,
/// the system made room for that much and pushed the tab row and the top of the card off the top of
/// the screen. The container always reports the area under the tab row.
private final class PanelTabController: UIViewController {
    var onVisibilityChange: ((Bool) -> Void)?
    private let host: UIHostingController<AnyView>

    init(rootView: AnyView) {
        host = UIHostingController(rootView: rootView)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private final class FixedSizeView: UIView {
        override var intrinsicContentSize: CGSize { PanelTabController.size }
    }

    fileprivate static let size = CGSize(width: PlayerPanelMetrics.width, height: PlayerPanelMetrics.areaHeight)

    override func loadView() {
        view = FixedSizeView(frame: CGRect(origin: .zero, size: Self.size))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        addChild(host)
        host.sizingOptions = []
        host.view.backgroundColor = .clear
        // Frames, not constraints: a constraint to the page would hand its ideal size to whoever
        // measures this view.
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }

    override var preferredContentSize: CGSize {
        get { Self.size }
        set {}
    }

    /// Where focus goes coming in from the tab row: wherever the page says (选集 starts on the video
    /// playing), not the container's first item.
    override var preferredFocusEnvironments: [UIFocusEnvironment] { [host] }

    /// Appearing is not enough to be on screen: as the panel closes, the system moves the tab it
    /// showed into a hidden container under the player and makes it appear there, `viewDidAppear`
    /// and all. Counting appearances kept the picture dim and the danmaku hidden after the panel had
    /// closed.
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        onVisibilityChange?(isOnScreen)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        onVisibilityChange?(false)
    }

    /// In a window, mostly inside it (the closed panel's container sits below the bottom edge), with
    /// nothing above it hidden or transparent.
    private var isOnScreen: Bool {
        guard let window = view.window else { return false }
        let frame = view.convert(view.bounds, to: window)
        guard frame.intersection(window.bounds).height >= frame.height / 2 else { return false }
        var next: UIView? = view
        while let v = next {
            if v.isHidden || v.alpha < 0.01 { return false }
            next = v.superview
        }
        return true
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
