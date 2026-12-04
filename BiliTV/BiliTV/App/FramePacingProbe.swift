import UIKit

/// `-framePacing`: counts the frames the main thread delivered late, for measuring motion on a real
/// Apple TV, where Instruments cannot attach over the network and XCTest's hitch metric reports
/// nothing. A display link notes every vsync the main thread missed; once a second the counts go to
/// `Library/Caches/frame-pacing.json`, which `xcrun devicectl device copy from` fetches. It sees work
/// on the main thread only, not a render server that falls behind.
@MainActor
final class FramePacingProbe: NSObject {
    static let shared = FramePacingProbe()

    private struct Second: Encodable {
        var t: Int
        var frames = 0
        var late = 0
        var worstMs = 0.0
    }

    private var link: CADisplayLink?
    private var start: CFTimeInterval = 0
    private var last: CFTimeInterval = 0
    private var seconds: [Second] = []
    private let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("frame-pacing.json")

    func startIfAsked() {
        guard LaunchOptions.flag("-framePacing"), link == nil else { return }
        try? FileManager.default.removeItem(at: file)
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        guard last > 0 else { start = now; last = now; return }
        let interval = now - last
        last = now
        let index = Int(now - start)
        if seconds.last?.t != index {
            if !seconds.isEmpty { save() }
            seconds.append(Second(t: index))
        }
        seconds[seconds.count - 1].frames += 1
        // A vsync missed: the frame came at least one refresh late.
        if interval > link.duration * 1.5 {
            seconds[seconds.count - 1].late += 1
            seconds[seconds.count - 1].worstMs = max(seconds[seconds.count - 1].worstMs, (interval * 1000).rounded())
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(seconds) { try? data.write(to: file) }
    }
}
