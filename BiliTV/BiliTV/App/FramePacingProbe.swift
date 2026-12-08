import UIKit

/// `-framePacing`: counts the frames the main thread delivered late, for measuring motion on a real
/// Apple TV, where Instruments cannot attach over the network and XCTest's hitch metric reports
/// nothing. A display link notes every vsync the main thread missed, and the times focus moved;
/// once a second they go to `Library/Caches/frame-pacing.json`, which
/// `xcrun devicectl device copy from` fetches. It sees work on the main thread only, not a render
/// server that falls behind.
///
/// Each second also carries the app's memory, the processor time it used (percent of one core, all
/// threads) and the device's thermal state (0 nominal … 3 critical): motion that gets worse with use
/// is usually one of the three growing.
///
/// In a debug build the call stacks of the main thread during each late frame go to
/// `Library/Caches/frame-stacks.bin` (`MainThreadSampler`): what the frame was late for.
@MainActor
final class FramePacingProbe: NSObject {
    static let shared = FramePacingProbe()

    private struct Second: Encodable {
        var t: Int
        var frames = 0
        var late = 0
        var worstMs = 0.0
        var memoryMB = 0
        var cpu = 0
        var thermal = 0
    }

    private struct Report: Encodable {
        /// When the probe started, in seconds since 1970, to line the report up with a test's log.
        var epoch = 0.0
        var seconds: [Second] = []
        /// Each late frame: seconds since launch, and how long the frame took in milliseconds.
        var late: [[Double]] = []
        /// Seconds since launch at which focus moved.
        var focus: [Double] = []
        #if DEBUG && arch(arm64)
        /// The code loaded in the app, for naming the addresses in `frame-stacks.bin`.
        var images: [MainThreadSampler.Image] = []
        #endif
    }

    private var link: CADisplayLink?
    private var start: CFTimeInterval = 0
    private var last: CFTimeInterval = 0
    private var report = Report()
    private var lastCPU = 0.0
    private let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("frame-pacing.json")
    #if DEBUG && arch(arm64)
    private var sampler: MainThreadSampler?
    private var stacks: FileHandle?
    private var pendingStacks = Data()
    #endif

    func startIfAsked() {
        guard LaunchOptions.flag("-framePacing"), link == nil else { return }
        try? FileManager.default.removeItem(at: file)
        start = CACurrentMediaTime()
        report.epoch = Date().timeIntervalSince1970
        lastCPU = Self.processorSeconds()
        #if DEBUG && arch(arm64)
        let stackFile = file.deletingLastPathComponent().appendingPathComponent("frame-stacks.bin")
        try? FileManager.default.removeItem(at: stackFile)
        FileManager.default.createFile(atPath: stackFile.path, contents: nil)
        stacks = try? FileHandle(forWritingTo: stackFile)
        report.images = MainThreadSampler.images()
        sampler = MainThreadSampler()
        #endif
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
            if !report.seconds.isEmpty {
                let used = Self.processorSeconds()
                report.seconds[report.seconds.count - 1].cpu = Int(((used - lastCPU) * 100).rounded())
                report.seconds[report.seconds.count - 1].memoryMB = Self.memoryMB()
                report.seconds[report.seconds.count - 1].thermal = ProcessInfo.processInfo.thermalState.rawValue
                lastCPU = used
                save()
            }
            report.seconds.append(Second(t: index))
        }
        report.seconds[report.seconds.count - 1].frames += 1
        // A vsync missed: the frame came at least one refresh late.
        if interval > link.duration * 1.5 {
            let ms = (interval * 1000).rounded()
            report.seconds[report.seconds.count - 1].late += 1
            report.seconds[report.seconds.count - 1].worstMs = max(report.seconds[report.seconds.count - 1].worstMs, ms)
            if report.late.count < 10000 { report.late.append([Self.rounded(now - start), ms]) }
            #if DEBUG && arch(arm64)
            if let sampler, pendingStacks.count < 64 << 20 { pendingStacks.append(sampler.stacks(from: last, to: CACurrentMediaTime(), origin: start)) }
            #endif
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(report) { try? data.write(to: file) }
        #if DEBUG && arch(arm64)
        if !pendingStacks.isEmpty {
            try? stacks?.write(contentsOf: pendingStacks)
            pendingStacks.removeAll(keepingCapacity: true)
        }
        #endif
    }

    private static func rounded(_ seconds: Double) -> Double { (seconds * 1000).rounded() / 1000 }

    /// The memory the system counts against the app, as Xcode's gauge shows it.
    private static func memoryMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }

    /// Processor time the app has used so far, on all its threads.
    private static func processorSeconds() -> Double {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }
}
