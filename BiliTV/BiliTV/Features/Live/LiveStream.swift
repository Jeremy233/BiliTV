import SwiftUI
import AVFoundation
import Observation
import BiliKit

/// Plays a live room's stream with `AVPlayer` and keeps it playing.
///
/// Every start (the first one, another quality or line, a recovery, another room) begins on a fresh
/// player behind the picture. The picture changes over with a short cross-fade once the new player
/// is actually playing, so the screen never goes black between two streams.
///
/// When the stream in front fails or stalls it moves on in this order: the next line (CDN) of the same
/// rendition, then the next rendition, then fresh addresses from `refresh`. Addresses whose `expires`
/// has passed are skipped. A line that refuses the request (HTTP 401 or 403) is tried once more with
/// the CDN headers. Live streams never go through the local proxy.
///
/// Addresses expire after about an hour, so shortly before that the stream fetches fresh ones and
/// changes over to them behind the picture; the recovery above is the safety net.
@MainActor @Observable
final class LiveStream {
    /// One player on screen; later layers are drawn on top.
    struct Layer: Identifiable {
        let id: Int
        let player: AVPlayer
        var isVisible: Bool
    }

    /// Which address of a ``LivePlayInfo`` plays: a rendition and one of its lines.
    struct Source: Equatable {
        var variant: Int
        var line: Int
        var withHeaders = false
    }

    enum Status: Equatable {
        case idle
        /// Waiting for the first picture of a new stream.
        case starting
        case playing
        /// The picture in front stopped, or a start failed; the text says what happens next.
        case recovering(String)
    }

    private(set) var layers: [Layer] = []
    private(set) var status: Status = .idle
    /// What plays in front: its qualities, the current quality and the lines.
    private(set) var info: LivePlayInfo?
    private(set) var source: Source?
    /// A quality or line the viewer asked for that is starting behind the picture.
    private(set) var pendingChange: (info: LivePlayInfo, source: Source)?
    private(set) var isPaused = false
    /// What went wrong with the last address that failed, with its code when there is one.
    private(set) var lastProblem: String?

    /// A new stream has replaced the picture.
    @ObservationIgnored var onPlaying: () -> Void = {}
    /// Nothing more to try: `refresh` failed (the streamer may have stopped) or every address failed.
    @ObservationIgnored var onUnavailable: (Error) -> Void = { _ in }
    /// A quality or line the viewer picked could not play; the stream in front carries on.
    @ObservationIgnored var onChangeFailed: () -> Void = {}

    /// How long a new stream may go without receiving anything before its first picture, and how long
    /// a playing one may. A stream that still receives data is slow, not stalled, and is left to load.
    static let startLimit: Duration = .seconds(15)
    static let stallLimit: Duration = .seconds(8)
    /// Live starts once this much is buffered: AVPlayer would otherwise wait for a long buffer on a slow line.
    static let startBuffer: Double = 3
    /// How long before the playing addresses expire fresh ones are fetched.
    static let renewAhead: TimeInterval = 90

    /// `change` is the viewer's quality or line; `renew` swaps in fresh addresses before the old expire.
    /// Both leave the picture in front alone when they fail.
    private enum Purpose { case start, recover, change, renew }

    /// One player and the addresses still to try after it.
    @MainActor private final class Attempt {
        let id: Int
        let player: AVPlayer
        let info: LivePlayInfo
        let source: Source
        let purpose: Purpose
        var remaining: [Source]
        var refreshed: Bool
        var hasPlayed = false
        /// Bytes and seconds of media received so far: it grows while the stream loads.
        var progress: Double = 0
        /// Failed, or held while another room starts: its last picture stays until the next stream plays.
        var isDone = false
        var waitingSince: ContinuousClock.Instant?
        var observations: [NSKeyValueObservation] = []
        var notifications: [NSObjectProtocol] = []

        init(id: Int, player: AVPlayer, info: LivePlayInfo, source: Source, purpose: Purpose, remaining: [Source], refreshed: Bool) {
            self.id = id; self.player = player; self.info = info; self.source = source; self.purpose = purpose
            self.remaining = remaining; self.refreshed = refreshed
        }
    }

    @ObservationIgnored private var front: Attempt?
    @ObservationIgnored private var pending: Attempt?
    @ObservationIgnored private var refresh: (() async throws -> LivePlayInfo)?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var renewal: Task<Void, Never>?
    @ObservationIgnored private var recentRecoveries: [ContinuousClock.Instant] = []
    @ObservationIgnored private var nextID = 0

    // MARK: - Starting and switching

    /// Plays `info`, from its best rendition's first line. Anything in front stays on screen until the
    /// new stream plays. `refresh` fetches fresh addresses when every address has failed.
    func play(_ info: LivePlayInfo, refresh: @escaping () async throws -> LivePlayInfo) {
        self.refresh = refresh
        lastProblem = nil
        refreshTask?.cancel()
        renewal?.cancel()
        cancelPending()
        status = .starting
        let sources = Self.sources(in: info, startingAt: Source(variant: 0, line: 0))
        begin(info, sources, purpose: front == nil || front?.isDone == true ? .start : .recover, refreshed: false)
    }

    /// Another quality (`info` was fetched for it) or another line, starting at `source`. The picture
    /// in front keeps playing until the new stream does; if it cannot play, ``onChangeFailed`` is called.
    func change(to info: LivePlayInfo, startingAt source: Source) {
        guard let front, !front.isDone else { return }
        cancelPending()
        begin(info, Self.sources(in: info, startingAt: source), purpose: .change, refreshed: true)
    }

    /// Freezes and mutes the picture in front while another room starts behind it.
    func hold() {
        cancelPending()
        refreshTask?.cancel()
        renewal?.cancel()
        front?.isDone = true
        front?.player.isMuted = true
        front?.player.pause()
        status = .starting
    }

    func pause() {
        isPaused = true
        front?.player.pause()
    }

    /// Silences everything at once, for a room on its way out.
    func mute() {
        for attempt in [front, pending].compactMap({ $0 }) { attempt.player.isMuted = true }
    }

    /// Plays again from the live edge, as a television would after a pause.
    func resume() {
        isPaused = false
        guard let player = front?.player, let item = player.currentItem else { return }
        if item.duration.isIndefinite, let window = item.seekableTimeRanges.last?.timeRangeValue {
            let edge = CMTimeSubtract(window.end, item.recommendedTimeOffsetFromLive)
            player.seek(to: CMTimeMaximum(window.start, edge))
        }
        player.play()
    }

    /// Stops everything; the screen shows no picture.
    func stop() {
        refreshTask?.cancel()
        renewal?.cancel()
        watchdog?.cancel()
        watchdog = nil
        for attempt in [front, pending].compactMap({ $0 }) { tearDown(attempt) }
        front = nil
        pending = nil
        layers = []
        info = nil
        source = nil
        pendingChange = nil
        status = .idle
        isPaused = false
    }

    // MARK: - Attempts

    /// Every (rendition, line) pair, `first` leading and the rest in the API's order.
    private static func sources(in info: LivePlayInfo, startingAt first: Source) -> [Source] {
        var all: [Source] = []
        for (v, variant) in info.variants.enumerated() {
            for l in variant.urls.indices { all.append(Source(variant: v, line: l)) }
        }
        if let i = all.firstIndex(of: first) { all.insert(all.remove(at: i), at: 0) }
        return all
    }

    private static func url(of source: Source, in info: LivePlayInfo) -> URL? {
        guard info.variants.indices.contains(source.variant) else { return nil }
        let urls = info.variants[source.variant].urls
        return urls.indices.contains(source.line) ? urls[source.line] : nil
    }

    /// When the address stops working: its `expires` query, in Unix seconds.
    private static func expiry(of url: URL) -> TimeInterval? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == "expires" }?.value.flatMap(TimeInterval.init)
    }

    /// True when the address carries an `expires` time that has passed: it cannot work any more.
    private static func hasExpired(_ url: URL) -> Bool {
        expiry(of: url).map { $0 < Date().timeIntervalSince1970 } ?? false
    }

    /// Starts the first usable source of `sources`; refreshes the addresses when none is left.
    private func begin(_ info: LivePlayInfo, _ sources: [Source], purpose: Purpose, refreshed: Bool) {
        var remaining = sources
        while let source = remaining.first {
            remaining.removeFirst()
            guard let url = Self.url(of: source, in: info), !Self.hasExpired(url) else { continue }
            start(url, info: info, source: source, purpose: purpose, remaining: remaining, refreshed: refreshed)
            return
        }
        exhausted(info, purpose: purpose, refreshed: refreshed)
    }

    private func start(_ url: URL, info: LivePlayInfo, source: Source, purpose: Purpose, remaining: [Source], refreshed: Bool) {
        nextID += 1
        // The CDN needed no headers in testing; they go along only after a line refused without them.
        let options: [String: Any]? = source.withHeaders ? ["AVURLAssetHTTPHeaderFieldsKey": info.headers] : nil
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: options))
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        let attempt = Attempt(id: nextID, player: player, info: info, source: source, purpose: purpose,
                              remaining: remaining, refreshed: refreshed)
        observe(attempt, item)
        pending = attempt
        if purpose == .change { pendingChange = (info, source) }
        layers.append(Layer(id: attempt.id, player: player, isVisible: false))
        player.play()
        startWatchdog()
        print("[Live] start \(Self.describe(source)) (\(purpose))")
    }

    private func observe(_ attempt: Attempt, _ item: AVPlayerItem) {
        let id = attempt.id
        attempt.observations = [
            item.observe(\.status) { [weak self] item, _ in
                guard item.status == .failed else { return }
                Task { @MainActor in self?.failed(id, stalled: false) }
            },
            attempt.player.observe(\.timeControlStatus) { [weak self] player, _ in
                guard player.timeControlStatus == .playing else { return }
                Task { @MainActor in self?.started(id) }
            },
        ]
        let center = NotificationCenter.default
        attempt.notifications = [
            center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.failed(id, stalled: false) }
            },
            // A live playlist that ends: the broadcast stopped, or (with mocks) the sample ran out.
            center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.ended(id) }
            },
        ]
    }

    private func tearDown(_ attempt: Attempt) {
        attempt.observations.forEach { $0.invalidate() }
        attempt.notifications.forEach { NotificationCenter.default.removeObserver($0) }
        attempt.player.pause()
        attempt.player.replaceCurrentItem(with: nil)
    }

    private func cancelPending() {
        guard let pending else { return }
        tearDown(pending)
        layers.removeAll { $0.id == pending.id }
        self.pending = nil
        pendingChange = nil
    }

    // MARK: - Events

    private func started(_ id: Int) {
        if let front, front.id == id {
            guard !front.isDone else { return }
            front.hasPlayed = true
            front.waitingSince = nil
            if status != .playing, pending == nil { status = .playing }
            return
        }
        guard let attempt = pending, attempt.id == id else { return }
        attempt.hasPlayed = true
        promote(attempt)
    }

    /// The new stream plays: it fades in over the old one, which then goes.
    private func promote(_ attempt: Attempt) {
        let old = front
        front = attempt
        pending = nil
        pendingChange = nil
        info = attempt.info
        source = attempt.source
        status = .playing
        attempt.player.isMuted = false
        if isPaused { attempt.player.pause() }
        if let i = layers.firstIndex(where: { $0.id == attempt.id }) {
            withAnimation(Theme.Motion.fade) { layers[i].isVisible = true }
        }
        print("[Live] playing \(Self.describe(attempt.source))")
        scheduleRenewal(of: attempt)
        onPlaying()
        guard let old else { return }
        old.player.isMuted = true
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            self.tearDown(old)
            self.layers.removeAll { $0.id == old.id }
        }
    }

    private func failed(_ id: Int, stalled: Bool) {
        guard let attempt = [front, pending].compactMap({ $0 }).first(where: { $0.id == id }), !attempt.isDone else { return }
        attempt.isDone = true
        let refused = Self.wasRefused(attempt.player.currentItem)
        print("[Live] \(stalled ? "stalled" : "failed") \(Self.describe(attempt.source))\(refused ? " (refused)" : "")")
        var remaining = attempt.remaining
        // A line that refused the request gets one more try with the CDN headers.
        if refused, !attempt.source.withHeaders, !attempt.info.headers.isEmpty {
            var retry = attempt.source
            retry.withHeaders = true
            remaining.insert(retry, at: 0)
        }
        let next = remaining.first
        let line = "线路 \(attempt.source.line + 1)"
        let what: String
        if stalled {
            what = attempt.progress > 0 ? "画面卡住了" : "\(line) 没有响应"
        } else {
            what = "\(line) 无法播放" + (Self.errorCode(attempt.player.currentItem).map { "（\($0)）" } ?? "")
        }
        if attempt.purpose != .renew { lastProblem = what }

        if attempt === front {
            // The picture in front stopped: its last frame stays while the next address starts behind it.
            attempt.player.pause()
            cancelPending()
            guard noteRecovery() else { return giveUp(LiveError.noPlayableStream) }
            status = .recovering(Self.recoveryText(what, next: next, from: attempt.source))
            begin(attempt.info, remaining, purpose: .recover, refreshed: attempt.refreshed)
        } else {
            tearDown(attempt)
            layers.removeAll { $0.id == attempt.id }
            pending = nil
            if attempt.purpose == .change || attempt.purpose == .renew {
                // A change tries the picked quality's other addresses, never fresh ones.
                guard next != nil else { return exhausted(attempt.info, purpose: attempt.purpose, refreshed: true) }
            } else {
                status = .recovering(Self.recoveryText(what, next: next, from: attempt.source))
            }
            begin(attempt.info, remaining, purpose: attempt.purpose, refreshed: attempt.refreshed)
        }
    }

    /// The playlist ended. For a live room that means the broadcast stopped, so ask again.
    private func ended(_ id: Int) {
        guard let attempt = front, attempt.id == id else { return failed(id, stalled: false) }
        guard !attempt.isDone else { return }
        attempt.isDone = true
        cancelPending()
        status = .recovering("正在重新连接")
        exhausted(attempt.info, purpose: .recover, refreshed: false)
    }

    /// No address is left: fetch fresh ones once, or give up.
    private func exhausted(_ info: LivePlayInfo, purpose: Purpose, refreshed: Bool) {
        switch purpose {
        case .change:
            pendingChange = nil
            return onChangeFailed()
        case .renew:
            // The addresses in front still play; recovery takes over if they do expire.
            return print("[Live] renewal failed")
        case .start, .recover:
            break
        }
        guard !refreshed, let refresh else { return giveUp(LiveError.noPlayableStream) }
        if case .recovering = status { status = .recovering("正在重新获取直播地址") }
        refreshTask?.cancel()
        refreshTask = Task {
            do {
                let fresh = try await refresh()
                try Task.checkCancellation()
                print("[Live] fresh addresses")
                self.begin(fresh, Self.sources(in: fresh, startingAt: Source(variant: 0, line: 0)), purpose: purpose, refreshed: true)
            } catch {
                // A cancelled refresh (another room, another start) is no failure, even when the
                // network layer reports the cancellation as an error of its own.
                guard !Task.isCancelled else { return }
                self.giveUp(error)
            }
        }
    }

    private func giveUp(_ error: Error) {
        print("[Live] giving up: \(error)")
        stop()
        onUnavailable(error)
    }

    /// At most four recoveries in two minutes; a stream that keeps dying is reported instead.
    private func noteRecovery() -> Bool {
        let now = ContinuousClock.now
        recentRecoveries = recentRecoveries.filter { now - $0 < .seconds(120) } + [now]
        return recentRecoveries.count <= 4
    }

    private static func recoveryText(_ what: String, next: Source?, from source: Source) -> String {
        guard let next else { return "\(what)，正在重新获取直播地址" }
        if next.variant == source.variant && next.line != source.line { return "\(what)，正在切换到线路 \(next.line + 1)" }
        if next.variant == source.variant { return "\(what)，正在重试" }
        return "\(what)，正在尝试其他格式"
    }

    /// The last error the item logged: an HTTP status, or the media error's code.
    private static func errorCode(_ item: AVPlayerItem?) -> String? {
        if let event = item?.errorLog()?.events.last { return String(event.errorStatusCode) }
        return (item?.error as NSError?).map { String($0.code) }
    }

    /// HTTP 401 or 403 in the item's error log.
    private static func wasRefused(_ item: AVPlayerItem?) -> Bool {
        guard let events = item?.errorLog()?.events else { return false }
        return events.contains { e in
            [401, 403].contains(e.errorStatusCode) || ["HTTP 401", "HTTP 403"].contains { e.errorComment?.contains($0) == true }
        }
    }

    private static func describe(_ source: Source) -> String {
        "variant \(source.variant + 1) line \(source.line + 1)\(source.withHeaders ? " with headers" : "")"
    }

    // MARK: - Renewal

    /// Fetches fresh addresses shortly before the playing ones expire and changes over behind the picture.
    private func scheduleRenewal(of attempt: Attempt) {
        renewal?.cancel()
        guard let url = Self.url(of: attempt.source, in: attempt.info), let expires = Self.expiry(of: url) else { return }
        let wait = max(5, expires - Self.renewAhead - Date().timeIntervalSince1970)
        renewal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled, let refresh = self.refresh else { return }
            guard let fresh = try? await refresh(), !Task.isCancelled,
                  let front = self.front, front === attempt, !front.isDone, self.pending == nil else { return }
            print("[Live] renewing addresses before they expire")
            self.begin(fresh, Self.sources(in: fresh, startingAt: attempt.source), purpose: .renew, refreshed: true)
        }
    }

    // MARK: - Stalls

    /// Once a second: a stream that waits too long for data counts as failed.
    private func startWatchdog() {
        guard watchdog == nil else { return }
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                self.checkStalls()
            }
        }
    }

    private func checkStalls() {
        let now = ContinuousClock.now
        for attempt in [front, pending].compactMap({ $0 }) where !attempt.isDone {
            let player = attempt.player
            guard player.timeControlStatus == .waitingToPlayAtSpecifiedRate, let item = player.currentItem else {
                attempt.waitingSince = nil
                continue
            }
            let progress = Self.progress(of: item)
            if progress > attempt.progress {
                // Still receiving: slow, not stalled. Start as soon as a few seconds are in.
                attempt.progress = progress
                attempt.waitingSince = now
                if player.reasonForWaitingToPlay == .toMinimizeStalls, Self.bufferedAhead(item) >= Self.startBuffer {
                    player.playImmediately(atRate: 1)
                }
                continue
            }
            let since = attempt.waitingSince ?? now
            attempt.waitingSince = since
            if now - since > (attempt.hasPlayed ? Self.stallLimit : Self.startLimit) {
                attempt.waitingSince = nil
                failed(attempt.id, stalled: true)
            }
        }
    }

    /// Bytes received plus seconds buffered: any growth means data is still arriving.
    private static func progress(of item: AVPlayerItem) -> Double {
        let bytes = item.accessLog()?.events.reduce(0.0) { $0 + Double(max(0, $1.numberOfBytesTransferred)) } ?? 0
        let buffered = item.loadedTimeRanges.reduce(0.0) { $0 + CMTimeGetSeconds($1.timeRangeValue.duration) }
        return bytes + buffered
    }

    /// Seconds buffered ahead of the playhead.
    private static func bufferedAhead(_ item: AVPlayerItem) -> Double {
        let now = CMTimeGetSeconds(item.currentTime())
        return item.loadedTimeRanges.map(\.timeRangeValue)
            .map { CMTimeGetSeconds(CMTimeRangeGetEnd($0)) - max(now, CMTimeGetSeconds($0.start)) }
            .max() ?? 0
    }
}

/// Shows one `AVPlayer` with an `AVPlayerLayer`, aspect fit.
struct LiveVideoLayer: UIViewRepresentable {
    let player: AVPlayer

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.isUserInteractionEnabled = false
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }
}
