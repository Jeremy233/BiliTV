import UIKit
import AVFoundation

/// CC / AI subtitles drawn over the video (a label in the player's content overlay), synced to the
/// player clock. Bilibili ships subtitles as JSON, not as an HLS rendition, so they are shown here
/// rather than through AVPlayer's own subtitle menu.
@MainActor
final class SubtitleController {
    let label = UILabel()
    private(set) var tracks: [PlayerSubtitleOption] = []
    private(set) var current: PlayerSubtitleOption?
    private var lines: [PlayerCaptionLine] = []
    private var observer: Any?
    private weak var player: AVPlayer?
    private let loadLines: (PlayerSubtitleOption) async throws -> [PlayerCaptionLine]
    /// Called when a line appears or goes away, so danmaku can keep clear of it.
    var onVisibilityChange: ((Bool) -> Void)?

    init(loadLines: @escaping (PlayerSubtitleOption) async throws -> [PlayerCaptionLine]) {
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

    /// The tracks of a new part. Turns one on by itself when the settings ask for subtitles.
    func setTracks(_ tracks: [PlayerSubtitleOption], turnOn: Bool, language: SettingsSubtitleLanguage) async {
        self.tracks = tracks
        await select(nil)
        guard turnOn else { return }
        // A track made by people beats an AI one in the same language.
        let matching = tracks.filter { language.matches($0.lan) }.sorted { !$0.isAI && $1.isAI }
        if let track = matching.first { await select(track) }
    }

    /// A new item starts: no tracks until its own arrive.
    func reset() {
        tracks = []
        current = nil
        lines = []
        setText(nil)
    }

    /// `nil` turns subtitles off.
    func select(_ track: PlayerSubtitleOption?) async {
        current = track
        lines = []
        setText(nil)
        guard let track else { return }
        let loaded = ((try? await loadLines(track)) ?? []).sorted { $0.from < $1.from }
        guard current == track else { return }
        lines = loaded
        if let t = player?.currentTime().seconds { show(at: t) }
    }

    private func show(at t: Double) {
        guard current != nil, t.isFinite else { setText(nil); return }
        setText(lines.last(where: { $0.from <= t && t < $0.to })?.text)
    }

    private func setText(_ text: String?) {
        guard label.attributedText?.string != text else { return }
        let wasVisible = label.attributedText != nil
        label.attributedText = text.map(Self.styled)
        if wasVisible != (text != nil) { onVisibilityChange?(text != nil) }
    }

    /// White text with a dark outline and shadow, readable on bright HDR scenes.
    private static func styled(_ text: String) -> NSAttributedString {
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.8)
        shadow.shadowBlurRadius = 8
        shadow.shadowOffset = CGSize(width: 0, height: 3)
        return NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: 42, weight: .semibold),
            .foregroundColor: UIColor.white,
            .strokeColor: UIColor.black,
            .strokeWidth: -2.5,
            .shadow: shadow,
        ])
    }
}
