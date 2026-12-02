import BiliKit
import Foundation
#if canImport(CoreImage)
import CoreImage
#endif

// MARK: - Arguments

let usage = """
usage: bilikit-cli [--invert] <command>

commands:
  login            QR-code login (scan with the Bilibili phone app)
  whoami           show login + VIP status
  streams <BV> [--page N]
                   list every DASH video/audio stream (incl. Dolby / FLAC)
  url <BV> [--qn N] [--codec avc|hevc|av1] [--backup] [--page N]
                   print ONE full signed video URL (default qn 126, else best);
                   for btr-bench. The URL is short-lived — don't paste it into files
  logout           delete stored cookies

Cookies are stored only in the Keychain (service "BiliKit"); they are never written to disk or printed.
"""

var args = Array(CommandLine.arguments.dropFirst())

@MainActor func takeOption(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return v
}

@MainActor func takeFlag(_ name: String) -> Bool {
    guard let i = args.firstIndex(of: name) else { return false }
    args.remove(at: i)
    return true
}

let invertQR = takeFlag("--invert")
let page = takeOption("--page").flatMap(Int.init) ?? 1
let wantQn = takeOption("--qn").flatMap(Int.init)
let wantCodec = takeOption("--codec")?.lowercased()
let wantBackup = takeFlag("--backup")

guard let command = args.first else {
    print(usage)
    exit(2)
}

// Keychain only – login cookies must never land in a file (repo privacy rule).
let client = BiliClient(persistence: KeychainCookiePersistence())

// MARK: - QR rendering

func renderQR(_ text: String, invert: Bool) -> String? {
    #if canImport(CoreImage)
    guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
    filter.setValue(Data(text.utf8), forKey: "inputMessage")
    filter.setValue("L", forKey: "inputCorrectionLevel")
    guard let image = filter.outputImage else { return nil }
    let w = Int(image.extent.width), h = Int(image.extent.height)
    var pixels = [UInt8](repeating: 0, count: w * h * 4)
    CIContext().render(image, toBitmap: &pixels, rowBytes: w * 4,
                       bounds: image.extent, format: .RGBA8, colorSpace: nil)
    // CoreImage's origin is bottom-left; flip rows. Add a 2-module quiet zone.
    let q = 2
    func dark(_ x: Int, _ y: Int) -> Bool {
        let xx = x - q, yy = y - q
        guard xx >= 0, yy >= 0, xx < w, yy < h else { return false }
        return pixels[((h - 1 - yy) * w + xx) * 4] < 128
    }
    // Terminal glyphs paint *light* modules (works on dark backgrounds); --invert for light themes.
    func light(_ x: Int, _ y: Int) -> Bool { dark(x, y) == invert }
    var out = ""
    for y in stride(from: 0, to: h + 2 * q, by: 2) {
        for x in 0..<(w + 2 * q) {
            switch (light(x, y), light(x, y + 1)) {
            case (true, true): out += "█"
            case (true, false): out += "▀"
            case (false, true): out += "▄"
            case (false, false): out += " "
            }
        }
        out += "\n"
    }
    return out
    #else
    return nil
    #endif
}

// MARK: - Formatting

func host(_ u: URL) -> String { u.port.map { "\(u.host ?? "?"):\($0)" } ?? (u.host ?? "?") }

func kbps(_ bps: Int) -> String { String(format: "%7.0f kbps", Double(bps) / 1000) }

func printAudio(_ s: DashStream, tag: String) {
    let name = s.audioQuality?.label ?? "?"
    print("  [\(tag)] id=\(s.id) \(name.padding(toLength: 12, withPad: " ", startingAt: 0)) codecs=\(s.codecs.padding(toLength: 10, withPad: " ", startingAt: 0)) \(kbps(s.bandwidth))")
    print("      base:   \(host(s.baseURL))")
    for b in s.backupURLs { print("      backup: \(host(b))") }
}

// MARK: - Commands

@MainActor func runLogin() async throws {
    if await client.cookies.isLoggedIn {
        print("Already have a session cookie. Run `logout` first to log in again.")
        return
    }
    for try await state in QRLogin(client: client).states() {
        switch state {
        case let .generated(rawURL):
            let url = rawURL.replacingOccurrences(of: "&amp;", with: "&")
            print("Scan with the Bilibili app (QR valid 180 s):\n")
            if let qr = renderQR(url, invert: invertQR) { print(qr) }
            print("QR URL: \(url)\n(If the code doesn't scan, retry with --invert, or open the URL in any QR generator.)")
        case .waitingForScan: print("… waiting for scan")
        case .scannedAwaitingConfirm: print("… scanned, confirm on your phone")
        case .expired: print("✗ QR code expired. Run login again."); exit(1)
        case .success: print("✓ Logged in.")
        }
    }
    try await runWhoami()
}

@MainActor func runWhoami() async throws {
    let nav = try await client.nav()
    guard nav.isLogin else { print("Not logged in."); return }
    let due = nav.vipExpiry.map { ISO8601DateFormatter().string(from: $0) } ?? "-"
    print("user: \(nav.uname ?? "?") (mid \(nav.mid ?? 0))")
    print("VIP:  status=\(nav.vipStatus ?? 0) type=\(nav.vipType ?? 0) \(nav.isVIP ? "ACTIVE" : "none") until \(due)")
}

@MainActor func runStreams(_ bvid: String) async throws {
    if await !client.cookies.isLoggedIn {
        print("note: not logged in – only ≤480P streams will be returned. Run `login` first.\n")
    }
    let (view, play) = try await client.fetchPlayURL(bvid: bvid, page: page)
    print("\(view.title)  [\(view.bvid) av\(view.aid)]  page \(page)")
    print("accept_quality: \(play.acceptQuality.map(String.init).joined(separator: ","))  (\(play.acceptDescription.joined(separator: " / ")))")
    guard let dash = play.dash else { print("No DASH data (format=\(play.format ?? "?"))."); return }
    if let d = dash.video.first?.deadline ?? dash.audio.first?.deadline {
        print("URLs expire (deadline): \(d)")
    }

    print("\nVIDEO (\(dash.video.count))")
    for s in dash.video {
        let q = "\(s.id) \(s.quality?.label ?? "?")".padding(toLength: 17, withPad: " ", startingAt: 0)
        let res = "\(s.width ?? 0)×\(s.height ?? 0)".padding(toLength: 10, withPad: " ", startingAt: 0)
        let fps = (s.frameRate ?? "?").padding(toLength: 7, withPad: " ", startingAt: 0)
        print("  qn=\(q) \(s.codecName.padding(toLength: 5, withPad: " ", startingAt: 0)) codecs=\(s.codecs.padding(toLength: 32, withPad: " ", startingAt: 0)) \(res) \(fps)fps \(kbps(s.bandwidth))")
        if let sb = s.segmentBase { print("      init=\(sb.initialization) sidx=\(sb.indexRange)") }
        print("      base:   \(host(s.baseURL))")
        for b in s.backupURLs { print("      backup: \(host(b))") }
    }

    print("\nAUDIO (\(dash.audio.count))")
    for s in dash.audio { printAudio(s, tag: "aac") }
    if let dolby = dash.dolby, !dolby.audio.isEmpty {
        print("\nDOLBY (type=\(dolby.type) \(dolby.type == 2 ? "Atmos" : "Dolby"))")
        for s in dolby.audio { printAudio(s, tag: "dolby") }
    } else { print("\nDOLBY: none") }
    if let flac = dash.flac, let a = flac.audio {
        print("\nFLAC (display=\(flac.display))")
        printAudio(a, tag: "flac")
    } else { print("FLAC: none") }
}

@MainActor func runURL(_ bvid: String) async throws {
    let (_, play) = try await client.fetchPlayURL(bvid: bvid, page: page)
    guard let video = play.dash?.video, !video.isEmpty else { throw CLIError("no DASH video streams") }
    let qn = wantQn ?? (video.contains { $0.id == 126 } ? 126 : video.map(\.id).max()!)
    var pick = video.filter { $0.id == qn }
    if let c = wantCodec { pick = pick.filter { $0.codecName.lowercased() == c } }
    guard let s = pick.max(by: { $0.bandwidth < $1.bandwidth }) else {
        throw CLIError("no stream with qn=\(qn)\(wantCodec.map { " codec=\($0)" } ?? "")")
    }
    let u = wantBackup ? (s.backupURLs.first ?? s.baseURL) : s.baseURL
    FileHandle.standardError.write(Data("qn=\(s.id) \(s.codecName) \(s.codecs) \(s.bandwidth / 1000) kbps host=\(host(u))\n".utf8))
    print(u.absoluteString)
}

struct CLIError: Error, CustomStringConvertible {
    let description: String
    init(_ d: String) { description = d }
}

do {
    switch command {
    case "login": try await runLogin()
    case "whoami": try await runWhoami()
    case "logout": try await client.logout(); print("Cookies deleted.")
    case "streams":
        guard args.count >= 2 else { print(usage); exit(2) }
        try await runStreams(args[1])
    case "url":
        guard args.count >= 2 else { print(usage); exit(2) }
        try await runURL(args[1])
    default:
        print(usage); exit(2)
    }
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
