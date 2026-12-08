import Foundation

/// Behind `PlayerCoordinator.prewarm(_:)` (SPEC 6.18): when focus rests on a video for 0.6 s, its
/// play URL is fetched so pressing Select skips that round trip. Leaving the video before the 0.6 s
/// are over cancels it; a request already sent is left to finish, so that Select pressed while it is
/// on its way can use the answer. The proxy keeps the last two results. No media is downloaded.
@MainActor
final class PlaybackPrewarmer {
    static let shared = PlaybackPrewarmer()

    /// How long focus must rest before the fetch starts.
    static let dwell = Duration.milliseconds(600)

    private var pending: [String: Task<Void, Never>] = [:]
    /// The playback proxy is one instance for the app, so this reaches the one that plays.
    private lazy var proxy = AppServices.makeDefault().proxy

    func prewarm(_ request: PlayRequest) {
        guard let key = Self.key(request), pending[key] == nil, case let .video(bvid, page)? = PlaybackTarget(request.kind) else { return }
        let proxy = self.proxy
        pending[key] = Task {
            try? await Task.sleep(for: Self.dwell)
            guard !Task.isCancelled else { return }
            await proxy.prewarm(bvid: bvid, page: page)
            pending[key] = nil
        }
    }

    func cancel(_ request: PlayRequest) {
        guard let key = Self.key(request) else { return }
        pending.removeValue(forKey: key)?.cancel()
    }

    /// Episodes and live rooms are not prewarmed: their first request is the season or the room.
    private static func key(_ request: PlayRequest) -> String? {
        guard case let .video(bvid, page)? = PlaybackTarget(request.kind) else { return nil }
        return "\(bvid)#\(page)"
    }
}
