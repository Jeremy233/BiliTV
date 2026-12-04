import AppKit
import AVFoundation
import AVKit
import BiliKit
import BiliPlayback
import BTRCore
import Foundation

// bili-play: macOS end-to-end check of BV → playurl → BTRCore proxy → AVPlayer.
//
//   swift run bili-play <BV> [--qn 126] [--seconds 60] [--headless] [--codec hevc|avc|av1]
//
// Needs a login from `bilikit-cli login` (cookies in Keychain). Prints a status line per second
// and a summary; exits non-zero if playback never started or failed.
//
//   swift run -c release bili-play <BV> --bench [--seed N] [--start S] [--seeks N] [--mode …] [--threads N] [--btr on|off] [--login]
//
// Headless: times start, fill and seeks with BTRCore's emulated player (BiliBench), under a minute. Anonymous unless
// --login, which uses the Keychain login from `bilikit-cli login` (needed for 4K / HDR / Dolby Vision).

let usage = "usage: bili-play <BV> [--mode mainland|overseas|custom] [--threads N] [--qn 126] [--seconds 60] [--headless] [--codec hevc|avc|av1] [--page N] [--btr on|off] [--mute]  (--headless implies --mute)\n       bili-play <BV> --bench [--seed N] [--start S] [--seeks N] [--mode …] [--threads N] [--btr on|off] [--qn N] [--login]"
var args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    defer { args.removeSubrange(i...(i + 1)) }
    return args[i + 1]
}
func flag(_ name: String) -> Bool {
    guard let i = args.firstIndex(of: name) else { return false }
    args.remove(at: i); return true
}
let qn = option("--qn").flatMap(Int.init) ?? Quality.dolbyVision.rawValue
let seconds = option("--seconds").flatMap(Double.init) ?? 60
let codec = option("--codec").flatMap { StreamSelection.VideoCodec(rawValue: $0.uppercased()) }
let page = option("--page").flatMap(Int.init) ?? 1
let headless = flag("--headless")
/// Headless runs are always silent (unattended benchmarks); `--mute` also silences a windowed run.
let muted = flag("--mute") || headless
var btrSettings = BTRSettings.defaults
if let m = option("--mode").flatMap(CDNMode.init(rawValue:)) { btrSettings.mode = m }
if let n = option("--threads").flatMap(Int.init) { btrSettings.concurrency = n; btrSettings.autoConcurrency = false }
if let b = option("--btr") { btrSettings.acceleration = b.lowercased() != "off" }
let bench = flag("--bench")
let benchLogin = flag("--login")
let seed = option("--seed").flatMap(UInt64.init) ?? 1
let start = option("--start").flatMap(Double.init) ?? 0
let seekCount = option("--seeks").flatMap(Int.init) ?? 3
let bvid: String = args.first ?? { print(usage); exit(2) }()

func log(_ s: String) { print(s); fflush(stdout) }
func mb(_ bytes: Double) -> String { String(format: "%.1f MB/s", bytes / 1_048_576) }

/// Video range / Dolby Vision as AVFoundation sees the decoded track.
@MainActor func describeVideo(_ item: AVPlayerItem) async -> String {
    for t in item.tracks {
        guard let at = t.assetTrack, at.mediaType == .video else { continue }
        let fds = (try? await at.load(.formatDescriptions)) ?? []
        var parts: [String] = []
        for fd in fds {
            let sub = CMFormatDescriptionGetMediaSubType(fd)
            parts.append(String(bytes: withUnsafeBytes(of: sub.bigEndian) { Array($0) }, encoding: .ascii) ?? "?")
            let ext = CMFormatDescriptionGetExtensions(fd) as? [String: Any] ?? [:]
            if let tf = ext[kCVImageBufferTransferFunctionKey as String] as? String { parts.append("transfer=\(tf)") }
            if let atoms = ext["SampleDescriptionExtensionAtoms"] as? [String: Any] {
                let dv = atoms.keys.filter { ["dvcC", "dvvC", "dvwC"].contains($0) }
                if !dv.isEmpty { parts.append("dolbyVision=\(dv.joined(separator: ","))") }
            }
        }
        let hdr = (try? await at.load(.mediaCharacteristics))?.contains(.containsHDRVideo) ?? false
        parts.append("hdr=\(hdr)")
        return parts.joined(separator: " ")
    }
    return "no video track yet"
}

@MainActor
final class Runner: NSObject {
    let player = AVPlayer()
    let bili = BiliPlayer(client: BiliClient(), settings: btrSettings)
    var window: NSWindow?
    var started: Date?
    var firstPlay: Date?
    var stalls = 0
    var failed: String?
    var ticks = 0
    var stallSeconds = 0.0
    var buffers: [Double] = []

    func run() async {
        do {
            var sel = StreamSelection(quality: qn)
            if let codec { sel.codecPreference = [codec] + sel.codecPreference.filter { $0 != codec } }
            log("→ preparing \(bvid) qn≤\(qn) btr=\(btrSettings.acceleration ? "on" : "off") mode=\(btrSettings.mode.rawValue) threads=\(btrSettings.autoConcurrency ? "auto" : String(btrSettings.concurrency)) …")
            started = Date()
            let p = try await bili.prepare(bvid: bvid, page: page, selection: sel)
            let prepTime = Date().timeIntervalSince(started!)
            log("  \(p.title)")
            log("  video: qn=\(p.video.id) \(p.video.codecName) \(p.video.codecs) \(p.video.width ?? 0)x\(p.video.height ?? 0) \(p.video.bandwidth / 1000) kbps")
            for a in p.audio { log("  audio: id=\(a.id) \(a.codecs) \(a.bandwidth / 1000) kbps") }
            log(String(format: "  prepared in %.2f s (playurl + sidx), master: %@", prepTime, p.masterURL.absoluteString))
            if let body = try? String(contentsOf: p.masterURL, encoding: .utf8) {
                log("  ---- master.m3u8 ----"); body.split(separator: "\n").forEach { log("  " + $0) }
                for line in body.split(separator: "\n") where line.hasPrefix("#EXT-X-I-FRAME-STREAM-INF") {
                    if let r = line.range(of: "URI=\""), let uri = line[r.upperBound...].split(separator: "\"").first,
                       let u = URL(string: String(uri), relativeTo: p.masterURL),
                       let ip = try? String(contentsOf: u, encoding: .utf8) {
                        log("  ---- \(uri) (first lines) ----"); ip.split(separator: "\n").prefix(12).forEach { log("  " + $0) }
                    }
                }
            }

            let item = AVPlayerItem(url: p.masterURL)
            item.preferredForwardBufferDuration = 0  // let AVPlayer decide; proxy prefetches 45 s
            NotificationCenter.default.addObserver(forName: .AVPlayerItemPlaybackStalled, object: item, queue: .main) { _ in
                MainActor.assumeIsolated { self.stalls += 1; log("  ! stall") }
            }
            NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { n in
                MainActor.assumeIsolated { self.failed = "\(n.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] ?? "?")" }
            }
            player.replaceCurrentItem(with: item)
            player.isMuted = muted
            if !headless { showWindow(title: p.title) }
            player.play()

            let end = Date().addingTimeInterval(seconds + prepTime)
            while Date() < end {
                try await Task.sleep(for: .seconds(1))
                await tick(item)
                if item.status == .failed || failed != nil { break }
            }
            await summary(item)
        } catch {
            log("✗ \(error)")
            exit(1)
        }
    }

    func tick(_ item: AVPlayerItem) async {
        ticks += 1
        let t = player.currentTime().seconds
        if firstPlay == nil, player.timeControlStatus == .playing, t > 0 {
            firstPlay = Date()
            log(String(format: "  ▶ first frame/time after %.2f s from start", firstPlay!.timeIntervalSince(started!)))
        }
        await bili.updatePlayback(position: t, rate: Double(player.rate))
        let ahead = item.loadedTimeRanges.map(\.timeRangeValue).first { $0.containsTime(player.currentTime()) }
            .map { $0.end.seconds - t } ?? 0
        let st = await bili.stats()
        let d = st.downloader
        let status: String = switch player.timeControlStatus {
        case .playing: "play"
        case .paused: "pause"
        case .waitingToPlayAtSpecifiedRate: "wait"
        @unknown default: "?"
        }
        if firstPlay != nil {
            buffers.append(ahead)
            if player.timeControlStatus == .waitingToPlayAtSpecifiedRate { stallSeconds += 1 }
        }
        log(String(format: "  t=%6.1f %@ buf=%5.1fs size=%.0fx%.0f dl=%@ conns=%d active=%d queued=%d limit=%d",
                   t, status, ahead, item.presentationSize.width, item.presentationSize.height,
                   mb(d?.bytesPerSecond ?? 0), d?.activeConnections ?? 0, d?.activeRequests ?? 0,
                   d?.queuedRequests ?? 0, d?.concurrencyLimit ?? 0))
        if ticks == 5 { log("  video track: \(await describeVideo(item))") }
    }

    func summary(_ item: AVPlayerItem) async {
        log("\n==== summary ====")
        log("item status: \(item.status == .readyToPlay ? "readyToPlay" : item.status == .failed ? "FAILED" : "unknown")")
        // Trick play (and so the scrubbing thumbnails) needs a usable I-frame playlist.
        log("trick play: fastForward=\(item.canPlayFastForward) fastReverse=\(item.canPlayFastReverse) slowForward=\(item.canPlaySlowForward)")
        if let e = item.error { log("error: \(e)") }
        if let f = failed { log("failed to play to end: \(f)") }
        if let fp = firstPlay { log(String(format: "startup: %.2f s", fp.timeIntervalSince(started!))) } else { log("startup: never started") }
        log(String(format: "played to: %.1f s, stalls: %d, stall time: ~%.0f s", player.currentTime().seconds, stalls, stallSeconds))
        if !buffers.isEmpty {
            log(String(format: "buffer ahead after start: min %.1f s, avg %.1f s", buffers.min()!, buffers.reduce(0, +) / Double(buffers.count)))
        }
        log("video track: \(await describeVideo(item))")
        if let ev = item.accessLog()?.events.last {
            log(String(format: "access log: indicated=%.0f kbps observed=%.0f kbps stalls=%d dropped=%d",
                       ev.indicatedBitrate / 1000, ev.observedBitrate / 1000, ev.numberOfStalls, ev.numberOfDroppedVideoFrames))
        }
        if let errs = item.errorLog()?.events, !errs.isEmpty {
            for e in errs.suffix(5) { log("error log: \(e.errorStatusCode) \(e.errorDomain) \(e.errorComment ?? "")") }
        }
        let st = await bili.stats()
        if let d = st.downloader {
            log("downloader: total=\(d.totalBytes / 1_048_576) MB hedges=\(d.hedges) retries=\(d.retries) cacheHits=\(d.cacheHits)")
            for n in d.nodes { log("  node: \(n)") }
        }
        bili.stop()
        exit(firstPlay == nil || item.status == .failed ? 1 : 0)
    }

    func showWindow(title: String) {
        NSApplication.shared.setActivationPolicy(.regular)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 720),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        let v = AVPlayerView()
        v.player = player
        w.contentView = v
        w.title = title
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        window = w
    }
}

if bench {
    // Anonymous unless --login: only then is the Keychain login read.
    var o = BiliBench.Options()
    o.settings = btrSettings
    o.quality = qn
    o.seed = seed
    o.start = start
    o.seeks = seekCount
    log("→ bench \(bvid) qn≤\(qn) btr=\(btrSettings.acceleration ? "on" : "off") mode=\(btrSettings.mode.rawValue) threads=\(btrSettings.autoConcurrency ? "auto" : String(btrSettings.concurrency)) seed=\(seed)")
    Task {
        do {
            let report = try await BiliBench.run(bvid: bvid, page: page, options: o, client: benchLogin ? BiliClient() : nil, log: { log($0) })
            report.lines.forEach { log($0) }
            exit(0)
        } catch {
            log("✗ \(error)")
            exit(1)
        }
    }
    dispatchMain()
}

let runner = MainActor.assumeIsolated { Runner() }
Task { @MainActor in await runner.run() }
NSApplication.shared.run()
