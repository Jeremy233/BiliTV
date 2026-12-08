import SwiftUI
import Observation
import BiliKit

/// Something to play. Hand it to ``PlayerCoordinator/play(_:)`` from anywhere in the app.
struct PlayRequest: Identifiable, Hashable {
    enum Kind: Hashable {
        /// A normal video. `page` is the 1-based part; nil plays the first, or the last watched one.
        case video(bvid: String, page: Int?)
        /// An episode of an anime, film or series.
        case episode(epID: Int, seasonID: Int?)
        case live(roomID: Int)
    }

    let id = UUID()
    var kind: Kind
    var title = ""
    var cover: URL? = nil
    /// The artwork address the source was showing (a lockup's cover at lockup size). It is in memory
    /// already, so the player draws it in its first frame while `cover` loads.
    var thumbnail: URL? = nil
    /// Seconds to start from. Nil starts at the beginning.
    var startPosition: Double? = nil
    /// What plays after this, in order.
    var queue: [PlayRequest] = []
    /// `id` of the lockup whose artwork the player zooms out of (lockups set it up themselves;
    /// pass the lockup model's id).
    var sourceID: String? = nil
}

extension PlayRequest {
    /// Plays a video card, resuming where the watch history left off.
    static func video(_ card: VideoCard, queue: [VideoCard] = []) -> PlayRequest {
        var resume: Double?
        if let progress = card.progress, progress > 5 {
            if let duration = card.durationSeconds, progress >= duration - 10 { resume = nil } else { resume = Double(progress) }
        }
        return PlayRequest(kind: .video(bvid: card.bvid, page: card.page), title: card.title,
                           cover: card.coverURL(width: 1344, height: 756),
                           // What `LockupModel(card)` shows.
                           thumbnail: card.coverURL(width: 672, height: 378), startPosition: resume,
                           queue: queue.map { PlayRequest.video($0) }, sourceID: card.bvid)
    }

    static func episode(epID: Int, seasonID: Int? = nil, title: String = "", cover: URL? = nil) -> PlayRequest {
        PlayRequest(kind: .episode(epID: epID, seasonID: seasonID), title: title, cover: cover)
    }

    static func live(roomID: Int, title: String = "", cover: URL? = nil) -> PlayRequest {
        PlayRequest(kind: .live(roomID: roomID), title: title, cover: cover)
    }
}

/// The single entry point to playback. `RootView` presents ``PlayerHost`` full screen for
/// `current`; setting it back to nil closes the player.
///
///     @Environment(PlayerCoordinator.self) private var player
///     player.play(.video(card))
@MainActor @Observable
final class PlayerCoordinator {
    var current: PlayRequest?
    /// Where `open(_:)` pushes a video's detail page.
    @ObservationIgnored private weak var navigator: Navigator?

    init(navigator: Navigator? = nil) {
        self.navigator = navigator
    }

    /// A video chosen in a list: played at once, or its detail page opened, as 设置 › 播放 ›
    /// 选择视频后 says. Anything else plays. Use `play(_:)` where playing is what was asked for
    /// (播放, 继续观看, 播放全部, ⏯).
    func open(_ request: PlayRequest) {
        if case let .video(bvid, _) = request.kind, SettingsStore.shared.videoOpening == .detail, let navigator {
            navigator.push(.videoDetail(bvid: bvid))
        } else {
            play(request)
        }
    }

    /// True while the player fades out over the page (`PlayerEntrance`), before its cover goes.
    private(set) var isLeaving = false

    /// Presents the player at once: `PlayerEntrance` animates the way in, so the system's own
    /// cross-fade is switched off.
    func play(_ request: PlayRequest) {
        isLeaving = false
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { current = request }
    }

    /// Fades the player out over the page, then removes it.
    func stop() {
        guard current != nil, !isLeaving else { return }
        withAnimation(.easeIn(duration: 0.22)) { isLeaving = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(240))
            guard isLeaving else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { current = nil }
            isLeaving = false
        }
    }

    /// Fetches the play URL of `request` once focus has rested on its lockup for 0.6 s, so Select
    /// starts it sooner. Call it when the lockup gains focus; cheap and safe to call repeatedly.
    func prewarm(_ request: PlayRequest) { PlaybackPrewarmer.shared.prewarm(request) }

    /// Call it when the lockup loses focus: stops a prewarm that has not finished.
    func cancelPrewarm(_ request: PlayRequest) { PlaybackPrewarmer.shared.cancel(request) }
}

extension View {
    /// Runs `action` when the player closes. The modifier reads the player, not the page: a page that
    /// read it was built again in the frame the player opened and in the one it closed.
    func onPlayerClosed(_ action: @escaping () -> Void) -> some View {
        modifier(PlayerClosedModifier(action: action))
    }
}

private struct PlayerClosedModifier: ViewModifier {
    @Environment(PlayerCoordinator.self) private var player
    let action: () -> Void

    func body(content: Content) -> some View {
        content.onChange(of: player.current == nil) { _, closed in
            if closed { action() }
        }
    }
}
