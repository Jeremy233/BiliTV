import SwiftUI
import UIKit
import AVFoundation
import BiliKit

/// Full-screen player: resolves the play URL, asks the proxy for a local HLS URL, then plays.
struct PlayerScreen: View {
    let request: PlayRequest

    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session = PlayerSession()

    private var isPlaying: Bool { if case .playing = session.state { true } else { false } }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch session.state {
            case .resolving(let step):
                VStack(spacing: 24) {
                    ProgressView()
                    Text(step).foregroundStyle(.secondary)
                }
            case .failed(let message):
                VStack(spacing: 24) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 80))
                    Text(message).multilineTextAlignment(.center)
                    Button("关闭") { dismiss() }
                }
                .padding(80)
            case .playing(let player):
                PlayerView(player: player, monitor: session.monitor, danmaku: session.danmaku,
                           subtitles: session.subtitles,
                           menuItems: session.menuItems(), menuRevision: session.menuRevision,
                           // The panels and the end screen cover the video: no stats over them.
                           showStats: session.showStats && session.overlay == nil,
                           controlsHidden: session.overlay != nil,
                           onDown: { session.openPanel() })
                    .ignoresSafeArea()
                switch session.overlay {
                case .panel(let page):
                    PlayerPanelView(session: session, initialPage: page) { session.overlay = nil }
                        .transition(.opacity)
                case .end:
                    PlayerEndView(session: session) { dismiss() }
                        .transition(.opacity)
                case nil:
                    EmptyView()
                }
            }
        }
        .animation(.easeOut(duration: 0.25), value: session.overlay)
        .task {
            session.services = services
            await session.start(request, services: services)
        }
        .onDisappear { session.stop(services: services) }
        // While playing, leave Back to AVPlayerViewController: the first press hides the
        // transport bar if it is showing, the next one closes the player. Elsewhere Back closes.
        .onExitCommand(perform: isPlaying ? nil : { dismiss() })
    }
}

@MainActor
final class PlayerSession: ObservableObject {
    enum State {
        case resolving(String)
        case failed(String)
        case playing(AVPlayer)
    }

    enum Overlay: Equatable {
        enum Page: Equatable { case info, list }
        case panel(Page)
        case end
    }

    @Published private(set) var state: State = .resolving("正在获取播放地址…")
    /// Bumped whenever the transport-bar menu (danmaku / quality / parts) must be rebuilt.
    @Published private(set) var menuRevision = 0
    /// Stats overlay on/off; toggled from the transport bar, remembered in settings.
    @Published private(set) var showStats = SettingsKeys.statsVisible()
    /// The Down panel (简介 · 评论 | 播放列表 · 推荐) or the end screen, over the playing video.
    @Published var overlay: Overlay?
    /// `x/web-interface/view` of the playing video: title, description, parts, 合集.
    @Published private(set) var info: VideoView?
    @Published private(set) var related: [VideoCard] = []
    /// The uploader's latest videos.
    @Published private(set) var recent: [VideoCard] = []
    @Published private(set) var infoLoading = false
    private var infoTask: Task<Void, Never>?
    private(set) var request: PlayRequest?
    private(set) var prepared: PreparedPlayback?
    var services: AppServices?
    private var progressTask: Task<Void, Never>?
    private var endObserver: NSObjectProtocol?
    let monitor = PlaybackStatsMonitor()
    private(set) var danmaku: DanmakuController?
    private(set) var subtitles: SubtitleController?
    private var player: AVPlayer?
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var kickTask: Task<Void, Never>?

    /// Buffer (s) after which we start / resume ourselves instead of waiting for AVPlayer.
    static let startBufferSeconds = 10.0

    /// Bilibili's 4K streams are bursty (BV19u8BzREBk @126: 12.9 Mbps average, single 5 s
    /// segments up to 32.5 Mbps), and the playlist's BANDWIDTH honestly states that peak. On a
    /// ~20 Mbps link (the Apple TV measured 2.5–3 MB/s) AVPlayer's "minimize stalls" logic then
    /// waits ~50 s before the first frame, although the proxy keeps prefetching 45 s ahead faster
    /// than real time. So once `startBufferSeconds` are buffered, start (or resume after a stall)
    /// right away; AVPlayer still handles a real underrun.
    private func startKicker(_ player: AVPlayer) {
        kickTask?.cancel()
        kickTask = Task { [weak player] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let player, let item = player.currentItem,
                      player.timeControlStatus == .waitingToPlayAtSpecifiedRate,
                      player.reasonForWaitingToPlay == .toMinimizeStalls else { continue }
                let now = CMTimeGetSeconds(item.currentTime())
                let ahead = item.loadedTimeRanges.map(\.timeRangeValue)
                    .map { CMTimeGetSeconds(CMTimeRangeGetEnd($0)) - max(now, CMTimeGetSeconds($0.start)) }
                    .max() ?? 0
                // (The item stays `.unknown` during this initial wait, so don't gate on readyToPlay.)
                if ahead >= Self.startBufferSeconds && item.status != .failed {
                    print(String(format: "[Player] buffer %.1f s ≥ %.0f s (item status %d): playImmediately", ahead, Self.startBufferSeconds, item.status.rawValue))
                    // Keep the speed picked in the 倍速 menu (it sets defaultRate).
                    // Debug `-rate 8`: start in fast-forward (trick play), to check the I-frame
                    // thumbnails path without a remote.
                    let debugRate = ProcessInfo.processInfo.arguments.firstIndex(of: "-rate").flatMap { i in
                        ProcessInfo.processInfo.arguments.dropFirst(i + 1).first.flatMap(Float.init) }
                    player.playImmediately(atRate: debugRate ?? (player.defaultRate > 0 ? player.defaultRate : 1))
                }
            }
        }
    }

    func start(_ request: PlayRequest, services: AppServices) async {
        do {
            self.request = request
            overlay = nil
            loadInfo(for: request.bvid, services: services)
            state = .resolving("正在获取播放地址（\(request.quality.label)\(request.page > 1 ? " · P\(request.page)" : "")）…")
            var info = try await services.playURL.playInfo(bvid: request.bvid, quality: request.quality)
            info.page = request.page
            state = .resolving("正在启动本地代理…")
            let prepared = try await services.proxy.prepare(info, configuration: SettingsKeys.proxyConfiguration())
            self.prepared = prepared
            let url = prepared.url

            let item = AVPlayerItem(url: url)
            statusObservation = item.observe(\.status) { item, _ in
                guard item.status == .failed else { return }
                let e = item.error as NSError?
                print("[Player] item failed: \(e?.domain ?? "?") \(e?.code ?? 0) \(e?.localizedDescription ?? "?")")
                if let u = e?.userInfo[NSUnderlyingErrorKey] as? NSError { print("[Player]   underlying: \(u.domain) \(u.code) \(u.userInfo)") }
                for ev in item.errorLog()?.events ?? [] {
                    print("[Player]   errorLog: \(ev.errorStatusCode) \(ev.errorDomain) \(ev.errorComment ?? "") uri=\(ev.uri?.split(separator: "?").first ?? "")")
                }
            }
            let player = AVPlayer(playerItem: item)
            self.player = player
            monitor.attach(to: player, requested: request.quality, sourceURL: url,
                           btrEnabled: SettingsKeys.proxyConfiguration().btrEnabled)
            let proxy = services.proxy
            timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 600), queue: .main) { [weak player] time in
                let rate = Double(player?.rate ?? 0)
                Task { await proxy.updatePlayback(position: time.seconds, rate: rate) }
            }
            danmaku = makeDanmaku(request, services: services, player: player)
            subtitles = makeSubtitles(prepared, services: services, player: player)
            if let start = request.startPosition, start > 5 {
                await player.seek(to: CMTime(seconds: start, preferredTimescale: 600))
            }
            startProgressReporting(player, services: services)
            endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                                 object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.playbackEnded() }
            }
            menuRevision += 1
            applyTitleMetadata()
            state = .playing(player)
            player.play()
            startKicker(player)
            #if DEBUG
            debugOpenOverlay()
            #endif
        } catch is CancellationError {
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Loads the part's subtitle tracks in the background; the 字幕 menu appears once there are any.
    private func makeSubtitles(_ p: PreparedPlayback, services: AppServices, player: AVPlayer) -> SubtitleController? {
        guard p.aid > 0, p.cid > 0 else { return nil }
        let interact = services.interact
        let sc = SubtitleController { try await interact.subtitleLines($0) }
        sc.attach(to: player)
        Task { [weak self, weak sc] in
            let tracks = (try? await interact.subtitleTracks(aid: p.aid, cid: p.cid)) ?? []
            await sc?.setTracks(tracks)
            if !tracks.isEmpty { self?.menuRevision += 1 }
        }
        return sc
    }

    /// The cid is resolved once, lazily, by the first segment load.
    private func makeDanmaku(_ request: PlayRequest, services: AppServices, player: AVPlayer) -> DanmakuController {
        let service = services.danmaku
        let cid = Task { try await service.cid(bvid: request.bvid, page: request.page) }
        let dm = DanmakuController(settings: .forPlayback()) { index in
            try await service.segment(cid: try await cid.value, index: index)
        }
        dm.attach(to: player)
        dm.syncAccountRules(using: service)
        return dm
    }

    // MARK: Progress → Bilibili watch history

    /// Every 15 s while playing, and once when playback stops.
    private func startProgressReporting(_ player: AVPlayer, services: AppServices) {
        progressTask?.cancel()
        guard let p = prepared, p.aid > 0, p.cid > 0 else { return }
        progressTask = Task { [weak player] in
            var last = -1
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let player, player.rate > 0 else { continue }
                let s = Int(player.currentTime().seconds)
                if s != last { last = s; try? await services.interact.reportProgress(aid: p.aid, cid: p.cid, seconds: s) }
            }
        }
    }

    private func reportFinalProgress(services: AppServices) {
        guard let p = prepared, p.aid > 0, p.cid > 0, let t = player?.currentTime().seconds, t.isFinite, t > 1 else { return }
        let s = Int(t)
        Task.detached { try? await services.interact.reportProgress(aid: p.aid, cid: p.cid, seconds: s) }
    }

    // MARK: Transport bar menu

    func menuItems() -> [UIMenuElement] {
        var items: [UIMenuElement] = []
        if let danmaku {
            items.append(danmaku.transportMenu { [weak self] in self?.menuRevision += 1 })
        }
        items.append(UIAction(title: "统计", image: UIImage(systemName: "chart.bar.xaxis"),
                              state: showStats ? .on : .off) { [weak self] _ in
            guard let self else { return }
            showStats.toggle()
            UserDefaults.standard.set(showStats, forKey: SettingsKeys.showStats)
            menuRevision += 1
        })
        if let sc = subtitles, !sc.tracks.isEmpty {
            let off = UIAction(title: "关闭", state: sc.current == nil ? .on : .off) { [weak self, weak sc] _ in
                Task { await sc?.select(nil); self?.menuRevision += 1 }
            }
            let options = sc.tracks.map { t in
                UIAction(title: t.name, state: sc.current == t ? .on : .off) { [weak self, weak sc] _ in
                    Task { await sc?.select(t); self?.menuRevision += 1 }
                }
            }
            items.append(UIMenu(title: "字幕", image: UIImage(systemName: "captions.bubble"), children: [off] + options))
        }
        if let p = prepared {
            let options = p.availableQualities.compactMap(VideoQuality.init(rawValue:))
            if options.count > 1 {
                let current = p.quality
                items.append(UIMenu(title: "画质", image: UIImage(systemName: "sparkles.tv"), children: options.map { q in
                    UIAction(title: q.label, state: q.rawValue == current ? .on : .off) { [weak self] _ in
                        self?.restart(quality: q, page: nil, keepPosition: true)
                    }
                }))
            }
            if let r = request, p.pageCount > 1 {
                items.append(UIMenu(title: "分集", image: UIImage(systemName: "list.number"), children: (1...p.pageCount).map { n in
                    UIAction(title: "P\(n)", state: n == r.page ? .on : .off) { [weak self] _ in
                        self?.restart(quality: nil, page: n, keepPosition: false)
                    }
                }))
            }
        }
        return items
    }

    // MARK: Restart (quality / part change, autoplay)

    private func restart(quality: VideoQuality?, page: Int?, keepPosition: Bool) {
        guard let services, let old = request else { return }
        let position = keepPosition ? player?.currentTime().seconds : nil
        var next = PlayRequest(bvid: old.bvid, quality: quality ?? old.quality, page: page ?? old.page,
                               startPosition: position.flatMap { $0.isFinite ? $0 : nil })
        if !keepPosition { next.startPosition = nil }
        stop(services: services)
        Task { await self.start(next, services: services) }
    }

    /// 循环播放 → from the start again; else the next part (自动播放下一集); else the end screen.
    private func playbackEnded() {
        if SettingsKeys.loopPlayback(), let player {
            print("[Player] ended → loop")
            player.seek(to: .zero) { [weak player] _ in
                Task { @MainActor in player?.playImmediately(atRate: player?.defaultRate ?? 1) }
            }
            return
        }
        if let r = request, let p = prepared, r.page < p.pageCount, SettingsKeys.autoplayNext() {
            print("[Player] ended → next part P\(r.page + 1)")
            restart(quality: nil, page: r.page + 1, keepPosition: false)
            return
        }
        print("[Player] ended → end screen")
        overlay = .end
    }

    /// ⏯ while our panel is up (AVKit's controls are hidden then).
    func togglePause() {
        guard let player else { return }
        if player.rate > 0 { player.pause() } else { player.playImmediately(atRate: player.defaultRate > 0 ? player.defaultRate : 1) }
    }

    func replay() {
        overlay = nil
        guard let player else { return }
        player.seek(to: .zero) { [weak player] _ in
            Task { @MainActor in player?.playImmediately(atRate: player?.defaultRate ?? 1) }
        }
    }

    // MARK: Video info, playlist, related

    /// Down while the transport bar shows.
    func openPanel() {
        guard overlay == nil, case .playing = state else { return }
        overlay = .panel(.info)
    }

    private func loadInfo(for bvid: String, services: AppServices) {
        guard info?.bvid != bvid else { return }
        info = nil
        related = []
        recent = []
        infoLoading = true
        infoTask?.cancel()
        let browse = services.browse, interact = services.interact
        infoTask = Task { [weak self] in
            async let detail = try? browse.detail(bvid: bvid)
            async let rel = try? browse.related(bvid: bvid)
            let d = await detail
            guard let self, !Task.isCancelled, self.request?.bvid == bvid else { return }
            self.info = d
            self.applyTitleMetadata()
            let ups = await VideoRowsLoader.recent(mid: d?.owner?.mid, interact: interact)
            let r = await rel
            guard !Task.isCancelled, self.request?.bvid == bvid else { return }
            self.recent = ups
            self.related = r ?? []
            self.infoLoading = false
        }
    }

    /// Title (and part / uploader) shown by AVPlayerViewController above the progress bar.
    private func applyTitleMetadata() {
        guard let item = player?.currentItem, let info, let r = request, info.bvid == r.bvid else { return }
        func meta(_ id: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let m = AVMutableMetadataItem()
            m.identifier = id
            m.value = value as NSString
            m.extendedLanguageTag = "und"
            return m.copy() as! AVMetadataItem
        }
        var items = [meta(.commonIdentifierTitle, info.title)]
        if let pages = info.pages, pages.count > 1, let p = pages.first(where: { $0.page == r.page }) {
            items.append(meta(.iTunesMetadataTrackSubTitle, "P\(p.page) · \(p.part)"))
        } else if let owner = info.owner?.name, !owner.isEmpty {
            items.append(meta(.iTunesMetadataTrackSubTitle, owner))
        }
        item.externalMetadata = items
    }

    /// The parts of a multi-part video, else the episodes of its 合集; empty if neither.
    var playlist: [PlaylistItem] {
        guard let info, let r = request, info.bvid == r.bvid else { return [] }
        return info.playlistItems(currentPage: r.page)
    }

    /// 播放列表 / UP主最近投稿 / 相关推荐 for the Down panel and the end screen.
    var rowsContent: VideoRowsContent {
        VideoRowsContent(info: info?.bvid == request?.bvid ? info : nil, currentPage: request?.page,
                         recent: recent, related: related, isLoading: infoLoading)
    }

    /// Plays a playlist entry or related video in place of the current one.
    func play(_ target: PlaylistItem.Target) {
        guard let services, let r = request else { return }
        overlay = nil
        switch target {
        case .page(let n):
            restart(quality: nil, page: n, keepPosition: false)
        case .video(let bvid) where bvid == r.bvid:
            restart(quality: nil, page: 1, keepPosition: false)
        case .video(let bvid):
            let q = VideoQuality(rawValue: UserDefaults.standard.integer(forKey: SettingsKeys.preferredQuality)) ?? r.quality
            stop(services: services)
            Task { await self.start(PlayRequest(bvid: bvid, quality: q), services: services) }
        }
    }

    #if DEBUG
    /// `-panel info|list [-pick p1|u0|r0] [-walk]` opens the Down panel 3 s after playback starts (screenshots without a remote).
    private static var debugPanelShown = false
    private func debugOpenOverlay() {
        let args = ProcessInfo.processInfo.arguments
        guard !Self.debugPanelShown, let i = args.firstIndex(of: "-panel"), i + 1 < args.count else { return }
        Self.debugPanelShown = true
        let page: Overlay.Page = args[i + 1] == "list" ? .list : .info
        // `-pick p1|r0`: 3 s later, play that playlist / related entry (0-based) as if its card was pressed.
        let pick = args.firstIndex(of: "-pick").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if self?.overlay == nil { self?.overlay = .panel(page) }
            guard let pick, let self, let n = Int(pick.dropFirst()) else { return }
            try? await Task.sleep(for: .seconds(3))
            if pick.hasPrefix("p"), n < playlist.count {
                print("[Panel] debug pick playlist \(n): \(playlist[n].card.title)")
                play(playlist[n].target)
            } else if pick.hasPrefix("u"), n < recent.count {
                print("[Panel] debug pick recent \(n): \(recent[n].bvid)")
                play(.video(recent[n].bvid))
            } else if pick.hasPrefix("r"), n < related.count {
                print("[Panel] debug pick related \(n): \(related[n].bvid)")
                play(.video(related[n].bvid))
            }
        }
    }
    #endif

    func stop(services: AppServices) {
        reportFinalProgress(services: services)
        progressTask?.cancel()
        progressTask = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        danmaku?.detach()
        subtitles?.detach()
        kickTask?.cancel()
        kickTask = nil
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        monitor.detach()
        Task { await services.proxy.stop() }
    }
}
