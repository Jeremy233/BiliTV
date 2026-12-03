import SwiftUI
import AVKit

/// `AVPlayerViewController` for SwiftUI with Match Content enabled and a stats overlay
/// placed in `contentOverlayView` (above video, below the transport controls).
struct PlayerView: UIViewControllerRepresentable {
    let player: AVPlayer
    let monitor: PlaybackStatsMonitor
    var danmaku: DanmakuController?
    var subtitles: SubtitleController?
    /// Transport-bar items (弹幕 / 画质 / 分集); rebuilt when `menuRevision` changes.
    var menuItems: [UIMenuElement] = []
    var menuRevision = 0
    var showStats = true

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player
        // Lets tvOS switch the display mode (frame rate + SDR/HDR10/Dolby Vision) to match the
        // asset's `preferredDisplayCriteria` when the user has Match Content enabled.
        vc.appliesPreferredDisplayCriteriaAutomatically = !ProcessInfo.processInfo.arguments.contains("-noMatchContent")

        if let danmaku, let overlay = vc.contentOverlayView {
            let v = danmaku.view
            v.translatesAutoresizingMaskIntoConstraints = false
            overlay.insertSubview(v, at: 0)
            NSLayoutConstraint.activate([
                v.leadingAnchor.constraint(equalTo: overlay.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: overlay.trailingAnchor),
                v.topAnchor.constraint(equalTo: overlay.topAnchor, constant: 24),
                v.bottomAnchor.constraint(equalTo: overlay.bottomAnchor),
            ])
        }
        // Subtitles sit above the danmaku and below the stats overlay.
        if let subtitles, let overlay = vc.contentOverlayView {
            let l = subtitles.label
            overlay.addSubview(l)
            NSLayoutConstraint.activate([
                l.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
                l.bottomAnchor.constraint(equalTo: overlay.bottomAnchor, constant: -90),
                l.widthAnchor.constraint(lessThanOrEqualTo: overlay.widthAnchor, multiplier: 0.8),
            ])
        }
        vc.transportBarCustomMenuItems = menuItems
        // The system 倍速 menu in the transport bar.
        vc.speeds = [0.5, 0.75, 1, 1.25, 1.5, 2].map { AVPlaybackSpeed(rate: Float($0), localizedName: "\($0)×") }

        let host = UIHostingController(rootView: StatsOverlay(monitor: monitor))
        host.view.isHidden = !showStats
        context.coordinator.statsView = host.view
        host.sizingOptions = .intrinsicContentSize
        host.view.backgroundColor = .clear
        host.view.isUserInteractionEnabled = false
        host.view.translatesAutoresizingMaskIntoConstraints = false
        if let overlay = vc.contentOverlayView {
            vc.addChild(host)
            overlay.addSubview(host.view)
            NSLayoutConstraint.activate([
                host.view.leadingAnchor.constraint(equalTo: overlay.leadingAnchor, constant: 80),
                host.view.topAnchor.constraint(equalTo: overlay.topAnchor, constant: 60),
            ])
            host.didMove(toParent: vc)
        }
        return vc
    }

    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        if vc.player !== player { vc.player = player }
        context.coordinator.statsView?.isHidden = !showStats
        if context.coordinator.menuRevision != menuRevision {
            context.coordinator.menuRevision = menuRevision
            vc.transportBarCustomMenuItems = menuItems
        }
    }

    final class Coordinator {
        var menuRevision = -1
        weak var statsView: UIView?
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
}

struct StatsOverlay: View {
    @ObservedObject var monitor: PlaybackStatsMonitor

    var body: some View {
        let s = monitor.stats
        VStack(alignment: .leading, spacing: 6) {
            row("Requested", s.requested)
            row("BTR", s.btr)
            row("Resolution", s.resolution)
            row("Video range", s.videoRange)
            row("Codec", s.codec)
            row("Audio", s.audio)
            row("Frame rate", s.frameRate)
            row("Indicated", s.indicatedBitrate)
            row("Observed", s.observedBitrate)
            row("Stalls", "\(s.stalls)")
            row("Dropped frames", "\(s.droppedFrames)")
            row("Buffer ahead", s.bufferAhead)
            row("Display criteria", s.displayCriteria)
            row("Status", s.status)
        }
        .font(.system(size: 22, design: .monospaced))
        .padding(20)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
        .foregroundStyle(.white)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(.white.opacity(0.6)).frame(width: 230, alignment: .leading)
            Text(value)
        }
    }
}
