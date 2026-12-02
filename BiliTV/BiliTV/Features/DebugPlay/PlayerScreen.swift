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

    func start(_ request: PlayRequest, services: AppServices) async {
        do {
            state = .resolving("Resolving \(request.bvid) @ \(request.quality.label)…")
            let info = try await services.playURL.playInfo(bvid: request.bvid, quality: request.quality)
            state = .resolving("Starting local proxy…")
            let url = try await services.proxy.prepare(info, configuration: SettingsKeys.proxyConfiguration())

            let item = AVPlayerItem(url: url)
            let player = AVPlayer(playerItem: item)
            self.player = player
            monitor.attach(to: player, requested: request.quality, sourceURL: url)
            let proxy = services.proxy
            timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 600), queue: .main) { [weak player] time in
                let rate = Double(player?.rate ?? 0)
                Task { await proxy.updatePlayback(position: time.seconds, rate: rate) }
            }
            state = .playing(player)
            player.play()
        } catch is CancellationError {
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func stop(services: AppServices) {
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        monitor.detach()
        Task { await services.proxy.stop() }
    }
}
