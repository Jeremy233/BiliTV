import UIKit
import AVFoundation
import BiliKit

/// CC / AI subtitles drawn over the video (a UILabel in the player's content overlay), synced
/// to the player clock. Bilibili ships subtitles as JSON, not as an HLS rendition, so they are
/// shown here rather than through AVPlayer's own subtitle menu.
@MainActor
final class SubtitleController {
    static let preferredKey = "player.subtitleLan"

    let label = UILabel()
    private(set) var tracks: [SubtitleTrack] = []
    private(set) var current: SubtitleTrack?
    private var lines: [SubtitleLine] = []
    private var observer: Any?
    private weak var player: AVPlayer?
    private let loadLines: (SubtitleTrack) async throws -> [SubtitleLine]

    init(loadLines: @escaping (SubtitleTrack) async throws -> [SubtitleLine]) {
        self.loadLines = loadLines
        label.numberOfLines = 0
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        label.isUserInteractionEnabled = false
    }

    func attach(to player: AVPlayer) {
        self.player = player
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 5), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.show(at: t.seconds) }
        }
    }

    func detach() {
        if let observer { player?.removeTimeObserver(observer) }
        observer = nil
    }

    /// Sets the available tracks and turns on the one matching the last choice, if any.
    func setTracks(_ tracks: [SubtitleTrack]) async {
        self.tracks = tracks
        let preferred = UserDefaults.standard.string(forKey: Self.preferredKey) ?? ""
        if !preferred.isEmpty, let t = tracks.first(where: { $0.lan == preferred }) { await select(t, remember: false) }
    }

    /// `nil` turns subtitles off.
    func select(_ track: SubtitleTrack?, remember: Bool = true) async {
        if remember { UserDefaults.standard.set(track?.lan ?? "", forKey: Self.preferredKey) }
        current = track
        lines = []
        label.attributedText = nil
        guard let track else { return }
        lines = ((try? await loadLines(track)) ?? []).sorted { $0.from < $1.from }
        if let t = player?.currentTime().seconds { show(at: t) }
    }

    private func show(at t: Double) {
        guard current != nil, t.isFinite else { label.attributedText = nil; return }
        let text = lines.last(where: { $0.from <= t && t < $0.to })?.text
        guard label.attributedText?.string != text else { return }
        label.attributedText = text.map(Self.styled)
    }

    /// White text with a dark outline and shadow, readable on bright HDR scenes.
    private static func styled(_ text: String) -> NSAttributedString {
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.8)
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = CGSize(width: 0, height: 2)
        return NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: 46, weight: .semibold),
            .foregroundColor: UIColor.white,
            .strokeColor: UIColor.black,
            .strokeWidth: -3,
            .shadow: shadow,
        ])
    }
}
