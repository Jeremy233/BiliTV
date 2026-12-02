import SwiftUI
import AVFoundation

/// Full-screen player: resolves the play URL, asks the proxy for a local HLS URL, then plays.
struct PlayerScreen: View {
    let request: PlayRequest

    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session = PlayerSession()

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
                    Button("Close") { dismiss() }
                }
                .padding(80)
            case .playing(let player):
                PlayerView(player: player, monitor: session.monitor)
                    .ignoresSafeArea()
            }
        }
        .task { await session.start(request, services: services) }
        .onDisappear { session.stop(services: services) }
        .onExitCommand { dismiss() }
    }
}

@MainActor
final class PlayerSession: ObservableObject {
    enum State {
        case resolving(String)
        case failed(String)
        case playing(AVPlayer)
    }

    @Published private(set) var state: State = .resolving("Resolving play URL…")
    let monitor = PlaybackStatsMonitor()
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
                    player.playImmediately(atRate: 1)
                }
            }
        }
    }

    func start(_ request: PlayRequest, services: AppServices) async {
        do {
            state = .resolving("Resolving \(request.bvid) @ \(request.quality.label)…")
            let info = try await services.playURL.playInfo(bvid: request.bvid, quality: request.quality)
            state = .resolving("Starting local proxy…")
            let url = try await services.proxy.prepare(info, configuration: SettingsKeys.proxyConfiguration())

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
            state = .playing(player)
            player.play()
            startKicker(player)
        } catch is CancellationError {
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func stop(services: AppServices) {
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
