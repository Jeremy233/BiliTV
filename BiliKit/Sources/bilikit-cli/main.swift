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
  dm <BV> [--page N] [--seg N] [--login]
                   fetch one 6-min danmaku segment and print stats + a few samples
                   (anonymous unless --login; logged-in segments are much fuller)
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
let wantSeg = takeOption("--seg").flatMap(Int.init) ?? 1
let wantCid = takeOption("--cid").flatMap(Int.init)
let dmWithLogin = takeFlag("--login")

guard let command = args.first else {
    print(usage)
    exit(2)
}

// Keychain only – login cookies must never land in a file (repo privacy rule).
// `dm` (unless `--login`) and `browse related|season` need no login: use an anonymous in-memory
// jar (no Keychain prompt).
let anonymous = (command == "dm" && !dmWithLogin) || (command == "browse" && args.count >= 2 && ["related", "season"].contains(args[1]))
let client = anonymous ? BiliClient(persistence: MemoryCookiePersistence())
                       : BiliClient(persistence: KeychainCookiePersistence())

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

@MainActor func runBrowse(_ what: String, _ arg: String?) async throws {
    func show(_ cards: [VideoCard]) {
        for c in cards.prefix(8) {
            print("  \(c.bvid)  \(c.durationText ?? "-")  \(c.viewsText ?? "-")  \(c.ownerName) | \(c.title)\(c.progress.map { "  [progress \($0)]" } ?? "")")
        }
        print("  (\(cards.count) cards, cover ok: \(cards.filter { $0.cover != nil }.count))")
    }
    switch what {
    case "home": show(try await client.recommended())
    case "related": show(try await client.related(bvid: arg ?? "BV11f4y1K7Wx"))
    case "season":
        let v = try await client.view(bvid: arg ?? "BV11f4y1K7Wx")
        print("  pages: \(v.pages?.count ?? 0)  \(v.pages?.map(\.part).prefix(4).joined(separator: " | ") ?? "")")
        if let s = v.ugcSeason {
            print("  合集 \(s.id) \(s.title): \(s.sections?.count ?? 0) sections, \(s.episodes.count) episodes (ep_count \(s.epCount ?? -1))")
            show(s.episodes.map(\.card))
        } else { print("  no ugc_season") }
    case "follow": let p = try await client.followedVideos(); show(p.cards); print("  next offset: \(p.nextOffset != nil)")
    case "search": let p = try await client.searchVideos(arg ?? "4K"); show(p.cards); print("  page \(p.page)/\(p.numPages)")
    case "history": let p = try await client.history(); show(p.cards); print("  more: \(p.next != nil)")
    case "toview": show(try await client.watchLater())
    case "relation": print("  \(try await client.relation(bvid: arg ?? "BV19u8BzREBk"))")
    case "folders":
        let mid = try await client.nav().mid ?? 0
        for f in try await client.favFolders(mid: mid) { print("  folder \(f.title) items=\(f.mediaCount)") }
        if let f = try await client.favFolders(mid: mid).first { show(try await client.favContents(folderID: f.id).cards) }
    case "comments":
        let v = try await client.view(bvid: arg ?? "BV19u8BzREBk")
        let p = try await client.comments(aid: v.aid)
        print("  total \(p.total) next \(p.nextPage.map(String.init) ?? "-")")
        for c in p.comments.prefix(4) { print("  [\(c.likes)] \(c.userName): \(c.message.prefix(40))  replies=\(c.replyCount)/\(c.replies.count)") }
    case "up":
        let mid = Int(arg ?? "") ?? 946974
        let c = try await client.uploaderCard(mid: mid)
        print("  \(c.name) fans=\(c.fans) videos=\(c.archiveCount ?? -1) following=\(c.following) face=\(c.face != nil)")
        let p = try await client.uploaderVideos(mid: mid)
        show(p.cards); print("  next \(p.nextPage.map(String.init) ?? "-")")
    case "coinprobe":
        // Sends a coin request for a video that doesn't exist (aid 0): nothing can be spent, but
        // the error code shows whether the request passed the auth checks (-401 = rejected).
        // With your own video (arg), Bilibili refuses with "can't coin yourself" after the auth checks.
        let bv = arg ?? "BV1000000000"
        let aid = arg != nil ? try await client.view(bvid: bv).aid : 0
        do { try await client.addCoins(aid: aid, bvid: bv, count: 1, alsoLike: false); print("  unexpected success") }
        catch { print("  \(error)") }
    case "popular": show(try await client.popular().cards)
    case "ranking": show(try await client.ranking(rid: Int(arg ?? "0") ?? 0))
    case "hot": print("  " + (try await client.hotWords()).prefix(6).joined(separator: " | "))
    case "users":
        let p = try await client.searchUsers(arg ?? "影视飓风")
        for u in p.users.prefix(5) { print("  \(u.mid) \(u.name) fans=\(u.fans) videos=\(u.videos) face=\(u.face != nil)") }
        print("  page \(p.page)/\(p.numPages)")
    case "subs":
        let v = try await client.view(bvid: arg ?? "BV1Sv1CzTEX6")
        let tracks = try await client.subtitleTracks(aid: v.aid, cid: v.cid)
        for t in tracks { print("  \(t.lan) \(t.name) ai=\(t.isAI) host=\(t.url.host ?? "?")") }
        if let t = tracks.first { let l = try await client.subtitleLines(t); print("  \(l.count) lines; first: \(l.first.map { "\($0.from)-\($0.to) \($0.text)" } ?? "-")") }
    case "followed":
        let mid = try await client.nav().mid ?? 0
        let start = Date()
        let set = try await client.followedMIDs(mid: mid)
        print("  following \(set.count) uploaders in \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
    case "correspond":
        // Read-only check of the refresh handshake: is the RSA path accepted and refresh_csrf returned?
        let r = try await client.checkRefreshHandshake()
        print("  refresh needed: \(r.needed)  refresh_csrf found: \(r.csrfFound)  refresh_token stored: \(await client.refreshToken != nil)")
    case "dmfilter":
        // Counts only: the blocklist itself is the user's private data.
        let rules = try await client.danmakuFilterRules()
        var kinds: [String: Int] = [:]
        for r in rules { kinds["\(r.kind)", default: 0] += 1 }
        print("  \(rules.count) rules: \(kinds.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))")
        if let u = rules.first(where: { $0.kind == .user }) { print("  user rule looks like a midHash: \(u.filter.allSatisfy(\.isHexDigit)) (len \(u.filter.count))") }
    default: throw CLIError("browse home|follow|search <kw>|history|toview|relation <bv>|folders|comments <bv>|up <mid>")
    }
}

@MainActor func runDanmaku(_ bvid: String, segment: Int) async throws {
    let cid: Int
    if let wantCid { cid = wantCid } else { cid = try await client.cid(bvid: bvid, page: page) }
    let t0 = Date()
    let list = try await client.danmakuSegment(cid: cid, segmentIndex: segment)
    print("segment \(segment): \(list.count) danmaku in \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
    var modes: [Int32: Int] = [:]
    for d in list { modes[d.mode, default: 0] += 1 }
    var weights: [Int32: Int] = [:]
    for d in list { weights[d.weight, default: 0] += 1 }
    print("  weights: \(weights.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))")
    if let adv = list.first(where: { $0.mode == 7 }) { print("  first mode-7 content: \(adv.content.prefix(160))") }
    print("  modes: \(modes.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))")
    if let f = list.first, let l = list.last { print(String(format: "  span %.1f–%.1f s", f.seconds, l.seconds)) }
    for d in list.prefix(5) {
        print(String(format: "  %7.2fs mode %d size %d color #%06X w%d pool %d | %@", d.seconds, d.mode, d.fontSize, d.color, d.weight, d.pool, d.content))
    }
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
    case "browse":
        try await runBrowse(args.count >= 2 ? args[1] : "home", args.count >= 3 ? args[2] : nil)
    case "streams":
        guard args.count >= 2 else { print(usage); exit(2) }
        try await runStreams(args[1])
    case "dm":
        guard args.count >= 2 else { print(usage); exit(2) }
        try await runDanmaku(args[1], segment: wantSeg)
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
