import UIKit
import BiliKit

/// 空降助手 in the player (SPEC 6.20). When a part of a video starts and 空降助手 is on, it looks up
/// the part's marked segments; then it skips the ones playback runs into ("已跳过赞助片段", with
/// 撤销 for five seconds) or offers a 跳过 button inside them. Nothing found or a failed lookup
/// changes nothing and says nothing.
///
/// The session calls in at three points: an item starts (`itemStarted`), its time observer ticks
/// (`observe`), and the chrome builds the contextual buttons (`actionKeys`, `action`).
@MainActor
final class SponsorSkipPlayback {
    private struct Part: Equatable {
        let bvid: String
        let cid: Int
    }

    private let service: any SponsorSkipService
    private let settings = SponsorSkipSettings.shared
    /// The part being played, while 空降助手 looks after it.
    private var part: Part?
    private var tracker = SponsorSkipTracker()
    /// The lookup's answer, until the item's duration is known to check it against.
    private var answer: [SponsorSkipSegment]?
    private var lookup: Task<Void, Never>?
    /// The skips behind the buttons last handed out, by key.
    private var offered: [String: SponsorSkipTracker.Skip] = [:]

    private static let keyPrefix = "sponsorSkip."

    init(service: any SponsorSkipService = LaunchOptions.useMocks ? SponsorSkipMockService() : SponsorSkipRealService()) {
        self.service = service
    }

    /// Whether a contextual-button key is one of this feature's.
    static func owns(_ key: String) -> Bool { key.hasPrefix(keyPrefix) }

    private var clock: Double { ProcessInfo.processInfo.systemUptime }

    /// An item started (`PlaybackSession.begin`). Looks up the part's segments when 空降助手 is on
    /// and the item is a part of a video; the same part again (another quality, a retry) keeps what
    /// it has.
    func itemStarted(in session: PlaybackSession) {
        guard settings.isActive, case let .video(bvid, _) = session.target, let cid = session.cid else {
            reset()
            return
        }
        let part = Part(bvid: bvid, cid: cid)
        guard part != self.part else { return }
        reset()
        self.part = part
        let service = self.service
        lookup = Task { [weak self] in
            let segments = await service.segments(bvid: bvid, cid: cid)
            guard let self, !Task.isCancelled, self.part == part else { return }
            answer = segments
        }
    }

    /// A tick of the session's time observer: skips a segment playback ran into, in automatic mode.
    /// (Turned off meanwhile, from 设置 while the video plays in picture in picture: nothing more.)
    func observe(_ time: Double, in session: PlaybackSession) {
        guard part != nil, settings.isOn else { return }
        let now = clock
        tracker.observe(time: time, clock: now, rate: Double(session.player.rate))
        if let answer, let duration = session.player.currentItem?.duration.seconds, duration.isFinite {
            tracker.load(answer.filter { settings.categories.contains($0.category) && $0.fits(duration: duration) })
            self.answer = nil
        }
        guard settings.mode == .automatic, let skip = tracker.skip(at: time, clock: now) else { return }
        session.seek(to: skip.to)
        ToastCenter.shared.show("已跳过\(skip.segment.category.skipName)", systemImage: "forward.end")
    }

    /// The contextual buttons wanted at `time` (`PlayerChrome.refreshContextualActions`): 撤销 just
    /// after an automatic skip, or 跳过 inside a segment.
    func actionKeys(at time: Double) -> [String] {
        let skip: SponsorSkipTracker.Skip?
        let kind: String
        switch settings.mode {
        case .automatic: (skip, kind) = (tracker.undoable(at: clock), "undo.")
        case .button: (skip, kind) = (tracker.skippable(at: time), "skip.")
        }
        guard part != nil, settings.isOn, let skip else {
            offered = [:]
            return []
        }
        let key = Self.keyPrefix + kind + skip.segment.id
        offered = [key: skip]
        return [key]
    }

    /// The button for a key from `actionKeys`.
    func action(for key: String, in session: PlaybackSession) -> UIAction {
        if key.hasPrefix(Self.keyPrefix + "undo.") {
            return UIAction(title: "撤销", image: UIImage(systemName: "arrow.uturn.backward")) { [weak self, weak session] _ in
                guard let self, let session, let back = tracker.undo(at: clock) else { return }
                session.seek(to: back)
            }
        }
        let skip = offered[key]
        return UIAction(title: "跳过\(skip?.segment.category.skipName ?? "片段")", image: UIImage(systemName: "forward.end")) { [weak session] _ in
            guard let session, let skip else { return }
            session.seek(to: skip.to)
        }
    }

    private func reset() {
        lookup?.cancel()
        lookup = nil
        part = nil
        answer = nil
        offered = [:]
        tracker = SponsorSkipTracker()
    }
}
