# BTRCore

Ported from BTR 2026.12.1.1, commit 8e7e7e6 ([Bilibili-thread-ripper](https://github.com/MrTangLuyao/Bilibili-thread-ripper), MIT-licensed © 2026 Bilibili-thread-ripper contributors). See [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md). The BTR source is not vendored here.

This package brings the multi-connection chunk downloader from [Bilibili-thread-ripper](https://github.com/MrTangLuyao/Bilibili-thread-ripper) (BTR) to Apple TV. It feeds `AVPlayer` through a local HLS proxy.

```
DashTrack(s) ──► Downloader.fetchMeta (init + sidx) ──► SIDXParser ──► HLSGenerator ──► LocalProxy (127.0.0.1:random)
                                                                                         │  AVPlayer GET Range
                                                                                         ▼
                                    Downloader.fetch (pieces × CDN nodes × worker connections) ◄── urgent / startup / prefetch
```

tvOS 17+ and macOS 14+, with no third-party dependencies. It builds for `generic/platform=tvOS`, and `swift test` runs 108 tests that all pass.

How it compares with BiliFast's Dart port of the same engine, and what was measured, is in [docs/engine/comparison.md](../docs/engine/comparison.md) and [docs/engine/results.md](../docs/engine/results.md).

## Use from the app

```swift
var settings = BTRSettings()         // BTR DEFAULTS: mainland, auto threads (8 → 64), 45 s ahead, audio accelerated
settings.mode = .overseas            // or .mainland / .custom + customHosts
let session = BTRPlaybackSession(settings: settings)
let downloader = session.downloader
// Later, from the settings screen:  await session.apply(newSettings)
// On a memory warning:              await downloader.trimCache(toBytes: 64 << 20)

var v = DashTrack(id: "v-\(stream.id)", kind: .video,
                  source: MediaSource(primary: stream.baseURL, backups: stream.backupURLs),
                  codecs: stream.codecs, bandwidth: stream.bandwidth)
v.width = stream.width; v.height = stream.height; v.frameRate = stream.frameRate
v.initRange = ByteRange(start: init.lowerBound, end: init.upperBound)   // segmentBase.initialization (inclusive)
v.indexRange = ByteRange(start: idx.lowerBound, end: idx.upperBound)    // segmentBase.indexRange (inclusive)
v.dynamicRange = .pq / .hlg; v.dolbyVision = DolbyVisionInfo(profile: 5, level: 6)   // for HDR / DV
let masterURL = try await session.prepare(tracks: [v, a], startPosition: 0)   // primes the start; omit when unknown
player.replaceCurrentItem(with: AVPlayerItem(url: masterURL))

// Optional, but auto concurrency and deadlines work much better with it:
await session.proxy.updatePlayback(position: player.currentTime().seconds, rate: Double(player.rate))
await downloader.reportBuffer(ahead: bufferedAheadSeconds, playing: player.rate > 0)
await downloader.reportStall()                      // on AVPlayerItemPlaybackStalled
for await s in session.proxy.statsStream() { … }    // speed, per-CDN status, active connections
```

**ATS:** the app's Info.plist needs `NSAppTransportSecurity → NSAllowsLocalNetworking = YES`. Without it, AVPlayer refuses the proxy's `http://127.0.0.1` URLs.

## Settings (`BTRSettings`)

`BTRSettings` mirrors BTR's `DEFAULTS` (`src/bridge.js`) and `normalizeSettings` (`src/range-core.js`) where they mean something for a tvOS proxy. It is `Codable`: missing keys take the defaults, and invalid values are normalized the way BTR does it.

| Field | Default | Effect |
|---|---|---|
| `mode` | `.mainland` | CDN node list: `.mainland`, `.overseas` or `.custom` |
| `customHosts` | `[]` | Hosts for custom mode. Only Bilibili media hosts are kept, at most 32 |
| `autoConcurrency` / `concurrency` | `true` / `8` | 自动线程数 (8 → 64). The fixed count is one of 4, 8, 16, 32, 64, 128 |
| `bufferAheadSeconds` | `45` | 预缓冲时长, one of 30, 45, 90, 180. How many seconds the proxy keeps prefetched ahead of the playhead |
| `audioAcceleration` | `true` | 音频加速. When off, audio ranges go as one piece over one connection and only video is multi-threaded |
| `autoQualityMax` | `0` | 自动清晰度的最高档 (qn, 0 = no limit). Stored for the app, which picks the quality; BTRCore doesn't read it |
| `memoryLimitBytes` | 256 MiB | Per-video memory cap. Not a BTR setting, but it uses BTR's constant |

Left out as browser-only: `enabled`, `liveEnabled`, `episodeEnabled`, `blockInternational`, `takeover`, `theme`, `floatingButton*` and `guideDone`. `secondaryBuffer` is also left out: it keeps media that doesn't fit the browser's MSE buffer in memory, and here the range cache already does that.

## Module map

| File | From BTR | What |
|---|---|---|
| `RangeCore.swift` | `src/range-core.js` | Parses `Range` and `Content-Range`, `splitRange` (128 KiB default floor, never below 32 KiB, at most 512 pieces), `concatChunks` (checks the total length), byte-capped LRU `RangeCache`, host normalization |
| `SIDXParser.swift` | `src/sidx.js` | Parses sidx v0 and v1 into absolute segment ranges and durations, `segmentIndex(at:)`, plus `locateLayout` (init and index ranges from the file head) and `InitSegmentPatcher` |
| `CDNResolver.swift` | `src/cdn-resolver.js` | The 9 mainland and 4 overseas upos hosts (also in `Resources/cdn-hosts.json`, loadable with `CDNHostConfig.load(from:)`), host swap that strips the port, Akamai and relay rules, `BanList`, and a resolver with back-off, speed routes and candidate ordering |
| `AutoConcurrency.swift` | `createAutoConcurrency` | Steps the thread count along the ladder 8/12/16/24/32/48/64 with trials, rests and 412/429 pushback. Each new session starts at 16 |
| `Downloader.swift` | `idm-downloader.js` | An actor with a 3-class priority queue (urgent / startup / normal), aging and deadline urgency, piece assignment weighted by measured speed, hedging, resume, 3 rounds of retries, a range cache, sharing of identical in-flight requests and promotion, and stats |
| `Transport.swift` | (new) | Connection strategies: `URLSessionTransport(.shared / .perWorker)` and `NWHTTP1Transport` |
| `HLSGenerator.swift` | (new) | Master playlist (CODECS, SUPPLEMENTAL-CODECS, VIDEO-RANGE, audio groups) and media playlists (`EXT-X-MAP` + `EXT-X-BYTERANGE`) |
| `LocalProxy.swift` | (new) | Network.framework HTTP/1.1 server with keep-alive, Range, HEAD and 416 support, init patching, priority and prefetch policy, and an `AsyncStream` of stats |
| `PlaybackSession.swift` | (new) | Glue that turns DashTracks into a master URL, and primes the start segment |
| `NodeMemory.swift` | (BiliFast) | Node speeds and first bytes kept per network across videos and launches, in `Caches/BTRCore/node-memory.json` through an injectable `NodeMemoryStore` |
| `PlaybackBench.swift` | (new) | An emulated AVPlayer that times start, fill and seeks through the proxy, for `btr-bench sim` and `bili-play --bench` |

## What was ported as-is

These parts keep BTR's constants and logic:

- `splitRange` keeps BTR's arithmetic.
- `parseContentRange` rejects `total <= end`.
- The range cache keeps its gap-fill and LRU semantics.
- The sidx parser keeps the same validity rules (≤10000 references, size 0 rejected, type-1 references skipped but still advancing bytes and time).
- `representationUrls` and the ban-list blame rules are unchanged: node, address or pair, with 4xx treated as "refused".
- Resolver behavior is unchanged:
  - back-off of 3 s × 2^min(n, 4), capped at 60 s
  - measurements expire after 90 s
  - speed blending of 0.65 / 0.35
  - warm-up of 1 range on mainland and 4 overseas
  - one exploration slot
- Downloader constants are unchanged:
  - `PIECE_ROUNDS = 3`, 25 s retry window, pause of 500 ms doubling up to 2 s
  - `RESUME_MIN_BYTES = 32 KiB`
  - hedge slack 1.5 s, pace 0.6, faster 1.5
  - aging of 20 per 900 ms
  - speed sample of at least 48 KiB
  - first-byte timeout 5.5 s, stall timeout 4 s, attempt timeout 15 s, hedge delay 900 ms
  - `minChunkBytes` 64 KiB, adaptive chunk of 0.6 s × the connection's speed, capped at 1 MiB
- The rescue reserve is ⌈c/8⌉, and startup uses up to 22 pieces.
- `assignPrimaries` is unchanged: weighted by speed, drops nodes slower than 1/12 of the best, gives a trial piece to unmeasured nodes.
- Metadata requests are staggered at 0, 120 and 300 ms.
- The auto-concurrency ladder and all its timings are unchanged.
- Tests ported from `dev/shared-core-test.js`:
  - ban after two empty failures
  - the resolver never runs out of addresses
  - Akamai-only addresses are swapped node-major
  - the port is stripped on swap
  - relays are never rewritten (#47)
  - both range-cache tests
  - the silent-node download test, with the same frozen clock advanced 61 s per round

## What changed, and why

1. **AVPlayer drives the requests, not BTR.** In the browser, BTR replaces the player (MSE) and knows the playhead. Here AVPlayer asks for byte ranges, so the proxy infers the rest:
   - A request is classified by its sidx segment. The first 2 segments of a session (×2 for video + audio) are *startup*. Anything else AVPlayer waits on is *urgent*.
   - After each segment request, every later sidx segment that starts within `bufferAheadSeconds` (default 45) of the playhead is prefetched at *normal* priority, in playback order. If the app hasn't reported a playhead, the window is measured from the requested segment. If any sidx duration is unknown, the next `fallbackPrefetchSegments` (3) segments are prefetched instead.
   - A jump that isn't to the next segment counts as a seek, which starts a new session and the startup thread boost.
   - Deadlines come from `updatePlayback(position:rate:)` when the app reports the playhead. Otherwise urgent requests get "now + 3 s", so hedging only starts when a piece really is close to stalling.
2. **Hedging is stricter without a deadline.** With no deadline, BTR always started the second copy after the hedge delay. Here a copy starts only when the first copy has received nothing, or nothing new for a whole delay. With a deadline, BTR's `hedgeDue` is used as written. (The task asked for "hedge only when close to stalling".)
3. **Prefetch promotion is new.** Identical in-flight ranges are shared through an in-flight map. When AVPlayer asks for a range that is still queued as prefetch, `promote(group:to:)` lifts its queued and future attempts to urgent. BTR had no shared requests because it issued every request itself.
4. **Worker slots are connections.** The semaphore hands out a worker index (the smallest free one), and transports key their connection by that index. Without this mapping, N concurrent URLSession requests to one host still share one h2 connection.
5. **The startup probe is simpler.** BTR's `downloadStartupMediaRange` first races a 64 KiB head on every candidate, then streams the rest. Here startup ranges go through the normal path with the startup class, a shorter hedge delay (≤200–250 ms) and up to 22 pieces. Pieces are still delivered **in order** to the proxy as they complete, so AVPlayer gets its first bytes early.
6. **Deadlines are fixed per request.** BTR's deadline functions re-read the playhead and rate on every check. Here a deadline is a fixed timestamp computed when the request arrives.
7. **The init segment is patched.** Bilibili sends HEVC as `hev1` and Dolby Vision possibly as `dvhe`, but Apple's HLS stack expects `hvc1` / `dvh1`. The proxy rewrites the stsd sample-entry fourcc (same size) and the generator rewrites CODECS to match.
8. **Not ported:** live, settings UI, page hooks, the secondary buffer, diagnostics, the international-site block, and Safari / userscript shims.
9. **Seeks stop the old position's downloads.** AVPlayer hangs up on segments it no longer wants. The proxy reads each client connection on its own and cancels the request's handler when the client goes; the Downloader counts the player reads following each in-flight download, so when the last one goes, the download stops if it lies outside its file's window (or carries on as prefetch inside it). A stopped download is forgotten at once, so a later request starts afresh. With every segment request the proxy also tells the file its window (the segment before, that segment and the prefetch window after it), which after a jump stops prefetch at the old position. A request within one segment back or two ahead is not a jump. `newVideo()` stops the last video's downloads.
10. **From BiliFast:**
    - **Node memory** (above). A remembered speed stops standing in once the video has measured the node or seen it fail. A node that fails silently before delivering is remembered at half speed.
    - **Ban probation.** A node banned for silent failures alone gets a trial copy on a prefetch piece 15 s after the ban, then 30 s, 60 s and every 2 minutes. A success heals its silent strikes.
    - **Priming the start's video segment.**
    - **Audio first.** Audio reads rank above video reads of their class, a joined prefetch is re-ranked as a read, and audio ranges up to 256 KiB are one request.

## Real multiple TCP connections

| Strategy | What it does | h2? |
|---|---|---|
| `URLSessionTransport(.shared(n))` | Baseline: one session | Yes. Every same-host request goes over one h2 connection |
| `URLSessionTransport(.perWorker)` **(default)** | One ephemeral URLSession per worker slot, `httpMaximumConnectionsPerHost = 1`, no cache, no pipelining. Sessions don't share connection pools | Still negotiates h2, since there is no public switch to turn it off, but on one connection per worker |
| `NWHTTP1Transport` | Network.framework TLS with ALPN pinned to `http/1.1`, one keep-alive socket per worker+host, retries a stale pooled socket once | Never |

Measured on macOS against a public range-capable host (`btr-bench https://proof.ovh.net/files/10Mb.dat --raw --threads 8 --bytes 8`):

```
[shared]      1 worker 6.21 MB/s conns=1 proto=h2   | 8 workers 6.30 MB/s conns=1 proto=h2
[per-worker]  1 worker 6.16 MB/s conns=1 proto=h2   | 8 workers 8.11 MB/s conns=8 proto=h2
[nw]          1 worker 6.24 MB/s conns=1 proto=http/1.1 | 8 workers 8.25 MB/s conns=8 proto=http/1.1
```

With a shared session, 8 parallel requests ran on **1** connection. With per-worker sessions or NW they ran on **8**. This host is close to the line rate, so speed barely changes. The real test is a B站 CDN seen from overseas.

### Run btr-bench against a real B站 URL

1. Get a stream URL from BiliKit. Each stream lists its base URL and backup URLs:

   ```bash
   cd BiliKit && swift run bilikit-cli streams BV1xx411c7mD
   ```

2. Build the bench:

   ```bash
   cd BTRCore && swift build -c release --product btr-bench
   ```

3. Run it, quoting the URL because it contains `&`:

   ```bash
   .build/release/btr-bench '<signed .m4s URL from bilikit-cli>' --threads 16 --bytes 32
   ```

Options:

- `--threads N` sets the worker count for the parallel run (default 16).
- `--bytes MB` sets how much to fetch (default 32).
- `--strategy all|shared|per-worker|nw` picks the connection strategy (default `all`).
- `--swap` also spreads pieces over BTR's host list (`--mode overseas|mainland`). This is BTR's real behavior. Without it, only the given host is used.
- `--raw` uses the transport only, with no BTR scheduling. It works with any https URL.

The bench prints only the host, never the full URL. Query strings in error messages are masked, and nothing is written to disk. Don't paste bench output that contains signed URLs into the repo.

`btr-bench sim` runs the whole engine against a simulated CDN instead (no network); see [docs/engine/results.md](../docs/engine/results.md).

The bench sends `Referer: https://www.bilibili.com/` and a Safari UA itself, so these URLs work. A mcdn/PCDN relay URL (`…mcdn.bilivideo.cn:4483/v1/resource/…`) is fine too: relays are never host-swapped.

For each run, the output shows:

- MB/s
- `conns`: distinct (local port, remote) pairs that delivered data, from `URLSessionTaskMetrics.localPort` or `NWPath.localEndpoint`
- the protocol (`h2` or `http/1.1`)
- the hosts used
- the number of hedges and retries

### Cross-checking connection counts

- **nettop:** while the bench runs, `nettop -p $(pgrep btr-bench) -m tcp -L 0 -J bytes_in` should show one line per TCP connection: about N lines with `per-worker` / `nw`, 1 with `shared`.
- **lsof:** `lsof -nP -iTCP -a -p $(pgrep btr-bench)` gives the same picture.
- **Proxyman:** URLSession traffic shows in the connection column, with HTTP/2 vs HTTP/1.1 visible. NW traffic bypasses the system proxy, so check it with nettop instead. Proxyman also re-terminates TLS, so it counts client-to-Proxyman connections, not connections to the CDN. Treat it as a protocol check, not a speed check.
- **On Apple TV:** the app's stats overlay (`ProxyStats.downloader.activeConnections` / `recentConnections`) shows the same local-port count. You can also capture with Instruments → Network on the device.

## Re-syncing with upstream

1. Clone BTR outside this repo, for example into a scratch directory. Never vendor it.
2. Diff `src/range-core.js`, `src/sidx.js`, `src/cdn-resolver.js`, `src/idm-downloader.js`, `src/bridge.js` (the `DEFAULTS`), `src/native-range-transport.js` (memory limit) and `dev/shared-core-test.js` against the commit named at the top of this file, and read the new `CHANGELOG.md` entries:

   ```bash
   git diff 8e7e7e6..HEAD -- src/ dev/shared-core-test.js CHANGELOG.md
   ```

3. Port the changes that apply to a proxy that AVPlayer drives. Skip page, MSE, live and UI code.
4. Update the version and commit at the top of this README and in `THIRD-PARTY-NOTICES.md`, plus `Resources/cdn-hosts.json` if the host lists changed.

## Tests

- `RangeCoreTests`: parsers, split arithmetic, concat length checks, the BTR range-cache tests.
- `SIDXParserTests`: a synthetic ftyp/moov/sidx/moof fixture, v0 and v1 boxes, hierarchical references, malformed input, layout location, init patching.
- `CDNResolverTests`: the ported BTR resolver and ban tests, JSON host config, back-off and recovery, ban probation.
- `HLSGeneratorTests`: snapshots for SDR HEVC + AAC, DV profile 5 + E-AC-3, DV profile 8.1/8.2/8.4 supplemental codecs, HLG, multiple audio groups.
- `DownloaderTests` (mock transport):
  - parallel, in-order delivery
  - ban of a silent node
  - resume at ≥32 KiB and no resume below it
  - 3 rounds
  - hedging of a stalled piece, which resumes from live progress
  - no hedge while the transfer is healthy
  - priority classes and promotion
  - cancelling a queued request
  - shared in-flight requests
  - worker-to-slot mapping
  - the metadata race
  - the auto-concurrency ladder, trial rollback, and startup step-down
  - connection counters, a banned node's trial copy
- `SettingsAndPrefetchTests`: BTR defaults and normalization, lenient decoding, time-based prefetch (window from the requested segment or the playhead, real uneven durations, fallback to a segment count, edge cases, a live proxy run with a runtime change), audio passthrough when 音频加速 is off, audio first, and the per-video memory cap, trim and clear.
- `SeekTests`: a read the player waits on is never stopped, an abandoned read outside the window stops and one inside finishes as prefetch, retargeting, a cancelled follower leaves the others their bytes, `newVideo()` stops downloads, jump tolerance, the proxy's retarget on a jump and on a hang-up, priming.
- `NodeMemoryTests`: per network, ageing, saving at most every 30 s, the eight latest networks, the file store, the network signature, remembered speeds in the resolver and in piece assignment, the round trip through the Downloader.
- `PlaybackBenchTests`: playlist parsing and an emulated playback through mock CDN, Downloader and proxy.
- `LocalProxyTests`: a local file served over byte ranges (closed, open-ended, clamped, 416, full 200, HEAD, 404, 24 concurrent requests) and the full pipeline: mock CDN → Downloader → sidx → HLS → proxy → URLSession, with the init patch and a prefetch hit.

## Open risks

1. **`hev1` → `hvc1` relabeling** is only valid if the VPS/SPS/PPS are in `hvcC`, which is usually true for Bilibili's x265 output but not verified. If AVPlayer shows black video or fails, compare a real init segment's `hvcC` arrays. The fallback is to rewrite in-band parameter sets, which is much harder.
2. **Dolby Vision profile is unverified.** Bilibili's qn 126 codecs field says `dvh1.*`, but the real profile (5 vs 8.x), level and compatibility ID have to come from the init segment's `dvcC`/`dvvC` box. `DolbyVisionInfo` currently has to be filled in by the caller. Follow-up: parse `dvcC` in `InitSegmentPatcher` and fill it in automatically.
3. **tvOS behavior of per-worker URLSessions is unmeasured.** Pool isolation was only measured on macOS. If tvOS coalesces connections across sessions, switch the default to `NWHTTP1Transport`. The API is the same, and it never uses h2.
4. **Bilibili CDN with ≥32 connections:** BTR's pushback (412/429 → step down and rest 180 s) is ported. tvOS socket limits and CDN rate limits per IP are unknown.
5. **Signed URLs expire after 120 minutes.** `register(id:source:)` with fresh URLs replaces the resolver, which loses the speed measurements. Add a `refresh(id:source:)` that keeps routes, since BTR routes key on host+path, not the query.
6. **Memory:** the per-video cache is now 256 MiB to match BTR 2026.12.1.1, up from 192 MiB, plus in-flight pieces. It is cleared by `newVideo()`. I kept BTR's number because Apple TV 4K models have 3–4 GB of RAM and tvOS apps usually get killed somewhere around 1–2 GB, and because seeking back without a refetch is the point of the cache. The 45 s prefetch window at 4K Dolby Vision (~20–25 Mbps, about 110–140 MB) fits inside it. For safety, the app should call `downloader.trimCache(toBytes:)` on a memory warning; `memoryLimitBytes` can be lowered too. Neither has been measured on hardware.
7. **HLS details AVPlayer may reject:**
   - BANDWIDTH is the computed per-segment peak.
   - `fLaC` in fMP4 HLS isn't confirmed on tvOS 17.
   - A single-variant master has no ABR.
   - Validate with Apple's `mediastreamvalidator` against the proxy URL once real streams flow.
8. **Swift 6 strictness:** the package uses Swift 5 language mode. Shared mutable helpers (recorders, race state) are `@unchecked Sendable` classes guarded by locks, and resolvers and caches are touched only inside the `Downloader` actor.
9. **The NW HTTP/1.1 client is minimal:** Content-Length bodies only (chunked 206 is rejected), no redirects, no system proxy. That's fine for upos nodes, but a CDN that 302s to another node would fail on this transport and fall back to other candidates.
