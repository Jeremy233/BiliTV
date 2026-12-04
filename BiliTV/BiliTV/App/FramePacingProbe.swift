import UIKit

/// `-framePacing`: counts the frames the main thread delivered late, for measuring motion on a real
/// Apple TV, where Instruments cannot attach over the network and XCTest's hitch metric reports
/// nothing. A display link notes every vsync the main thread missed, and the times focus moved;
/// once a second they go to `Library/Caches/frame-pacing.json`, which
/// `xcrun devicectl device copy from` fetches. It sees work on the main thread only, not a render
/// server that falls behind.
@MainActor
final class FramePacingProbe: NSObject {
    static let shared = FramePacingProbe()

    private struct Second: Encodable {
        var t: Int
        var frames = 0
        var late = 0
        var worstMs = 0.0
    }

    private struct Report: Encodable {
        var seconds: [Second] = []
        /// Each late frame: seconds since launch, and how long the frame took in milliseconds.
        var late: [[Double]] = []
        /// Seconds since launch at which focus moved.
        var focus: [Double] = []
    }

    private var link: CADisplayLink?
    private var start: CFTimeInterval = 0
    private var last: CFTimeInterval = 0
    private var report = Report()
    private let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("frame-pacing.json")

    func startIfAsked() {
        guard LaunchOptions.flag("-framePacing"), link == nil else { return }
        try? FileManager.default.removeItem(at: file)
        start = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        NotificationCenter.default.addObserver(forName: UIFocusSystem.didUpdateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let probe = FramePacingProbe.shared
                if probe.report.focus.count < 5000 { probe.report.focus.append(Self.rounded(CACurrentMediaTime() - probe.start)) }
            }
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        defer { last = now }
        guard last > 0 else { return }
        let interval = now - last
        let index = Int(now - start)
        if report.seconds.last?.t != index {
            if !report.seconds.isEmpty { save() }
            report.seconds.append(Second(t: index))
        }
        report.seconds[report.seconds.count - 1].frames += 1
        // A vsync missed: the frame came at least one refresh late.
        if interval > link.duration * 1.5 {
            let ms = (interval * 1000).rounded()
            report.seconds[report.seconds.count - 1].late += 1
            report.seconds[report.seconds.count - 1].worstMs = max(report.seconds[report.seconds.count - 1].worstMs, ms)
            if report.late.count < 10000 { report.late.append([Self.rounded(now - start), ms]) }
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(report) { try? data.write(to: file) }
    }

    private static func rounded(_ seconds: Double) -> Double { (seconds * 1000).rounded() / 1000 }
}
