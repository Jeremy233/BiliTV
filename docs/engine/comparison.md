# BTRCore and BiliFast's engine, side by side

Both engines descend from [Bilibili-thread-ripper](https://github.com/MrTangLuyao/Bilibili-thread-ripper) (BTR). BTRCore is BiliTV's Swift port of BTR's JavaScript. [BiliFast](https://github.com/KaiC5504/BiliFast) ported BTR to Swift first (its earlier app, "BiliNative") and then to Dart (`packages/bili_core/lib/src/engine/`); its comments call the Swift version "Swift". Both download a DASH stream over many connections to several CDN nodes and serve it to the player as HLS from a local server.

This document compares them mechanism by mechanism. It was written from BiliFast commit `9a0e086` (2026-12-03) and BTRCore as of `5906b7c`, the commit this work started from. "Now" describes the `engine` branch after this work. For each difference it says whether it should help on an Apple TV playing 4K HDR or Dolby Vision from outside mainland China, and why. What was measured, and how, is in [results.md](results.md). Everything here that is not in results.md is an expectation, not a measurement.

The Apple TV case, from BTRCore's own comments and fixtures:

- The link to Bilibili's CDN is bandwidth-bound at about 2.7–3 MB/s. In that case, two transfers running at once share the link rather than adding up.
- The first byte from a node takes 0.4–0.9 s.
- 杜比视界 (qn 126) runs at 13–25 Mbit/s: 12.9 in the scrubbed playurl fixture of BV19u8BzREBk (`StreamSelectionTests`), and 20–25 in BTRCore's README. A 5 s segment is then 8–16 MB.

BiliFast was tuned on an iPhone on a network where Akamai gave a single connection 17.5 MB/s and the Hong Kong nodes 0.2 MB/s (its comments, `hurry_placement.dart:14`). Where the two environments differ, a BiliFast choice that suits the phone is not assumed to suit the TV.

## Summary

| Mechanism | BTRCore before | BiliFast | BTRCore now | On the Apple TV |
|---|---|---|---|---|
| Finding nodes | BTR lists, plus Bilibili's own non-mode URLs as fallback | BTR lists only | unchanged | BTRCore's fallback helps in mainland mode from abroad |
| Scoring nodes | per-route speed, one global first-byte estimate | per node: first byte, speed, load, connection limit; medians | unchanged, plus remembered speeds | BiliFast's model is richer; see 2 |
| Memory across videos | none | per network, 12 h half-life | **ported** | helps the first ranges of every video |
| Bans | BTR, no strikes for timeouts on nodes that delivered | BTR, blips counted once, healing, probation, damaged blocks | **probation and healing ported** | probation helps long videos |
| Connection count | BTR auto 8–64, app never reports buffer or stalls | BTR auto, fed by the app 4×/s, shared by sessions | unchanged | wiring the app's buffer reports would help (suggestion) |
| Connection reuse | one URLSession per worker slot: real parallel TCP | one URLSession, HTTP/2 multiplexed on mirrors; preconnect | unchanged | BTRCore's is better for throughput; BiliFast's preconnect saves handshakes |
| Scheduling | BTR, ramped pieces, 2 prefetch ranges in order | BTR, hurry mode by expected finish, all prefetch in the window at once | unchanged (playback-order ranking tried, reverted) | 2 ranges in order already suits a shared link |
| Seeks | old position's downloads ran on, at urgent priority | old prefetch dropped, head burst, scrub hints | **old downloads stop, tolerant jump detection** | biggest win measured |
| Start | wait for AVPlayer's first request | prime the start, preconnect | **prime ported** | saves the gap before the first request |
| Hedging, retries | BTR, hedge only near a stall, budget c/8 | BTR plus hurry copies, third copy, tail backups | unchanged | BTRCore's restraint suits a shared link |
| Network change | nothing | reset bans and health | unchanged | rare on a TV |
| Idle | nothing | trim to a window, shared budget | unchanged | one playback at a time on a TV |
| Audio | same queue as video | audio lane: boost, reserve, race | **boost and one-piece audio ported** | prevents audio-starved stalls |
| Local HLS server | keep-alive, retries for 60 s, init patching | `Connection: close`, one variant | **hears a client hang up** | needed for the seek fix |

## 1. Finding CDN nodes

**BTRCore before.**
- It uses BTR's built-in lists: 9 mainland `upos` hosts and 4 overseas ones (`CDNResolver.swift`, `Resources/cdn-hosts.json`). The mode picks a list: mainland (the default), overseas or custom.
- For each track, `CDN.representationURLs` keeps Bilibili's own addresses that suit the mode. It then moves a donor address (the first ordinary, non-Akamai one) onto every node of the mode. Relay addresses (`mcdn`, `/v1/resource/`, `os=mcdn`) are used only when Bilibili hands out nothing else (BTR #47). Akamai-only answers are swapped node by node.
- BiliTV added one thing (`CDNResolver.allURLs`): Bilibili's own addresses that the mode leaves out are appended last. In mainland mode from abroad, those are the Akamai and overseas COS addresses.

**BiliFast.** The same BTR logic (`node_catalog.dart`). The mainland list has 8 hosts (`mirrorcoso1` is gone). The node key includes the port, and the host is parsed defensively. Bilibili's own off-mode addresses are not appended.

**Now.** Unchanged.

**On the Apple TV.** BiliTV's fallback matters for a viewer abroad who keeps the default mainland mode: when every mainland node misses its first-byte timeout, BiliFast has nothing left to try, and BTRCore still has Bilibili's overseas addresses. No change needed.

## 2. Probing and scoring nodes

**BTRCore.**
- The resolver keeps one speed per route (host and path, ignoring the query): the bytes per second of a whole attempt, first byte included. It blends readings 0.65/0.35 and trusts one for 90 s (BTR).
- A copy that lost a hedge race still gives a speed sample if it received at least 48 KiB.
- The Downloader keeps one global estimate of connection speed, piece time and first byte (BiliTV), which sizes pieces and hedge delays.
- Metadata (init and sidx) is one request raced on three candidates started 0, 120 and 300 ms apart (BTR).

**BiliFast.**
- The resolver works the same way, but `NodeStats` (`node_stats.dart`) keeps much more per node: first byte and body speed apart, the load (connections it carried while measured), requests in flight and receiving, and a per-node connection limit (Akamai, HTTP/1.1 only, is full at 8).
- With `medianEstimates` these are medians of the last nine samples. A loser's first byte is raised to at least the time it waited (`outrun`), a loser's speed is lowered when it trickled (`crawl`), and a node that misses its first byte while busy is capped at its current load (`silent`).
- From these, `expectedMs(url, bytes, extraInflight)` predicts when a piece would finish on each node. `HurryPlacement` uses that to place the pieces of a range the player is about to need. `node_probe.dart` is a developer speed test, not used during playback.

**Now.** Unchanged, except that remembered speeds (section 3) stand in for unmeasured nodes.

**On the Apple TV.** BiliFast's per-node model earns its keep where nodes differ by 100× (17.5 vs 0.2 MB/s) and a first byte varies from 20 ms to 600 ms. On a bandwidth-bound link every connection's speed mostly reflects its share of the link. The expected-finish arithmetic then mostly predicts the share, not the node, so the gain should be smaller.

I did not port `NodeStats` and `HurryPlacement`. They are the largest single piece of BiliFast's engine (about 470 lines with their tuning flags), and I had no measurement showing that piece placement, rather than competing downloads, was what slowed seeks on the TV. The simulator's slow nodes are modelled after BiliFast's phone numbers, not measured from the TV. This is the first candidate if measurements on the TV show stragglers on slow nodes after a seek.

## 3. Remembering nodes between videos and launches

**BTRCore before.** Nothing. `newVideo()` drops every resolver, so each video measures every node from scratch. Overseas, BTR's warm-up sends the first four ranges to every node. Until speeds are known, `assignPrimaries` shares pieces out evenly, the slowest node included. The first hedges also fire before the usual first byte is known.

**BiliFast** (`node_memory.dart`, `node_memory_store.dart`).
- Each node's first byte and speed are kept per network. Wi-Fi and Ethernet are identified by a SHA-1 of their /24 prefix; all cellular counts as one network.
- Weights halve every 12 hours, and estimates are dropped below 1/16 (two days). Up to 8 networks are kept, in a JSON file in Application Support.
- A remembered node counts as measured: the warm-up is skipped, the probe race at startup is skipped, and placement uses the prior's expected time. The first fresh measurement is blended with the prior by its weight.

**Now: ported** (`NodeMemory.swift`). It keeps the same constants, with two differences:
- The file is `Caches/BTRCore/node-memory.json`, through an injectable `NodeMemoryStore`. It holds host names, speeds and an FNV-1a hash of the LAN's /24 prefix, nothing about the account.
- The memory also orders the metadata race (remembered nodes first, fastest first) and seeds the global first-byte estimate. BiliTV's hedge delay is at least twice that estimate, so the first hedges of a launch no longer fire at 200 ms on a 0.5 s first byte.
- It learns from failures, which BiliFast's does through its per-node first-byte records:
  - A remembered speed stops standing in for a node once the video has measured it or seen it fail.
  - A node that fails with nothing sent, before delivering anything in the video, is remembered at half its speed. A node that has gone dark therefore stops leading the next videos' first ranges.

It is on for `BTRPlaybackSession(settings:)`, which is what the app uses. It is off for the plain `Downloader` initialiser, which the tests use.

**On the Apple TV.** The TV stays on one network, which is the best case for a memory keyed by network. Every video after the first starts with pieces shared by remembered speed. A node remembered under 1/12 of the fastest gets no piece instead of an equal share (tested in `NodeMemoryTests.testFirstRangeIsSharedByRememberedSpeed`). The simulator's base scenario (a short video first) includes the memory but does not isolate it; see results.md.

## 4. Banning and probation

**BTRCore before.**
- It uses BTR's ban list: two failures that delivered nothing ban a node for the rest of the video. A 4xx blames the node, the address or the pair, depending on what has delivered elsewhere.
- BiliTV added one exception: a timeout or network error from a node that has already delivered is no strike. On the TV's bandwidth-bound link, queued requests missed the first-byte timeout on every node, and BTR banned them all.
- Exponential back-off, 3 s × 2ⁿ up to 60 s, steers around a node that keeps failing.

**BiliFast** (`ban_list.dart`, `resolver.dart`).
- It uses BTR's list with these changes:
  - Losses within 250 ms of each other count as one strike (a network blip).
  - A success heals the node's silent strikes.
  - A refused address that other nodes serve blames only the pair.
- `BanProbation`: a node banned for silent failures gets a backup copy on a prefetch piece 15 s after the ban, then twice as long each time, up to 2 minutes.
- `Resolver.failure` also records damaged blocks. When a node that has delivered breaks off mid-body without a status, that MiB of that node's copy of the file is avoided, with no strike. This came from Akamai serving a damaged copy of one file.

**Now: probation and healing ported** (`BanList.probationDue`, `CDNResolver.probationCandidate`). Only a ban made of silent failures gets trials; a node banned for refusing an address that works elsewhere does not. A trial copy only ever rides on a prefetch piece, never on a read the player waits on. BiliTV's exception for delivered nodes stays; it covers the TV's case better than the 250 ms blip rule. Damaged-block tracking is not ported: it was a one-file Akamai incident, and BTRCore's resume and retry rounds already move such a piece to another node.

**On the Apple TV.** A ban lasts the whole video, and Bilibili videos and films run up to two hours. Overseas there are only 4–5 nodes, so losing one of the two fast ones to a passing failure early in a film costs speed for the rest of it. Probation is cheap: one extra copy every 2 minutes at most, and only while the node stays banned. It is tested, not measured: the simulated CDN never bans.

## 5. Choosing how many connections

**Both** use BTR's `createAutoConcurrency`. The ladder is 8 → 12 → 16 → 24 → 32 → 48 → 64. Every step up is a 10 s trial that is taken back, and that level rested for 90 s, when throughput did not grow. A 412 or 429 steps down and blocks the level for 180 s. Each new session starts at 16 and steps down once 15 s are buffered.

**BTRCore** (BiliTV changes): only one trial runs at a time, and a level measured as no faster stays off-limits to a stall too. On a bandwidth-bound link a stall means too little bandwidth, not too few threads.

**BiliFast.**
- The count is app-wide, shared by the playback on screen and the next feed video loading ("warm", 3 connections).
- The app reports the buffer and stalls 4 times a second (`playback_controller.dart:2332-2347`).
- The transport caps connections per host at 8, and `NodeStats` keeps an HTTP/1.1 node from being given more requests than it has connections.

**Now.** Unchanged.

**On the Apple TV.** BiliTV's app only calls `updatePlayback(position:rate:)`. It never calls `Downloader.reportBuffer(ahead:playing:)` or `reportStall()`, so AutoConcurrency never sees a low buffer or a stall. It only acts on slow first bytes, pushback and the session start. Wiring those two calls from the player screen (both are public, through `BiliPlayer.session.downloader`) is a one-line change on the app side and lets BTR's main adaptation work. It is listed in section 16 because the app is not this branch's to change.

## 6. Connection reuse

**BTRCore.**
- `URLSessionTransport(.perWorker)` is the default: one ephemeral URLSession per worker slot, each with one connection per host. N busy workers are N real TCP connections, even where the CDN negotiates HTTP/2. That is BTR's point: several congestion windows on a long, lossy path.
- `NWHTTP1Transport` pins HTTP/1.1 with one keep-alive socket per worker and host.
- There is no preconnect.

**BiliFast.**
- One URLSession (via `cupertino_http`) with 8 connections per host, or `dart:io`.
- The mirrors speak HTTP/2, so every request to one mirror shares one TCP connection. Akamai speaks only HTTP/1.1 and is full at 8 requests in flight, which is why BiliFast models per-node connection limits.
- At open, `preconnect` sends one tiny request per node (three to Akamai) in parallel with the API calls, so the header race finds warm connections (`engine_isolate.dart:604-640`; "the headers arrived 0.78 s after the open").

**Now.** Unchanged. The new benches count connections opened and distinct connections, so this can be measured on the TV.

**On the Apple TV.** BTRCore's isolation is the better choice for throughput on an international path: one HTTP/2 connection per mirror is one congestion window. The cost is more TLS handshakes. In the simulator, a video that followed another opened 11–16 new connections (the earlier video's were still open), and the engine's very first video 52–60; see results.md. Preconnect is worth less here because the worker slot a piece will get is not known in advance, and warming every worker on every node would be 16 × 5 handshakes. Priming (section 8) and the memory-ordered metadata race take its place.

## 7. Scheduling pieces

**BTRCore before.**
- A range is split by BTR's `splitRange`: pieces at least 0.6 s of a connection's speed, 64 KiB to 1 MiB, up to `limit − ⌈limit/8⌉` of them, or 22 at startup.
- BiliTV ramps the sizes so the head pieces are small, which gets in-order bytes to the player early.
- Pieces are spread by `assignPrimaries`, weighted by speed: nodes under 1/12 of the fastest are dropped, and unmeasured nodes get trial pieces.
- Every request holds a slot of a 3-class semaphore (urgent, startup, normal) with aging and deadline urgency, and the slot is the worker.
- Identical in-flight ranges are shared, and so are ranges inside one in flight (BiliTV). A prefetch the player then asks for is promoted.
- The proxy prefetches every segment within 45 s of the playhead, 2 ranges at a time per track (BiliTV).

**BiliFast.**
- It has the same BTR base, plus hurry mode for a segment that starts within 10 s of the playhead:
  - 64 KiB pieces, placed by expected finish;
  - slow and unknown nodes kept to backup copies;
  - each copy takes its node only when it gets its connection, skipping full nodes;
  - a third copy;
  - tail backups.
- Pieces beyond the connection limit wait in a window, so backups keep connections.
- Prefetch starts every segment in the window at once within a byte budget per track that follows the bitrate and the playback rate, at priority 10.
- Segments the player read are kept as back buffer, up to 96 MiB per track.

**Now.** Unchanged.

I tried one change and took it back. All prefetch pieces rank `50 − piece index` (down to −20), so the first pieces of the segment after next can outrank the later pieces of the next one, and the two share the link. Ranking each prefetch range 25 below every nearer one fixed the order in a unit test. In the simulator it changed no start or seek time beyond noise, and CDN throughput during the fill was a little lower on all three seeds. It was reverted (`27e2eba`); see results.md.

**On the Apple TV.** Starting every segment in the window at once, as BiliFast does, would be the wrong choice on a 2.8 MB/s link at DV bitrates: the segment AVPlayer needs next would get a fraction of the link. BTRCore already learned that (`prefetchParallelism = 2`). The back buffer is already covered by BTRCore's 256 MiB LRU per video. Hurry-mode placement: see section 2.

## 8. What happens on a seek, and at the start

**BTRCore before.**
- The proxy calls a request anything but the next or the same segment a jump. That starts a new session: AutoConcurrency goes to 16 and the prefetch *queue* is cleared, and the first two segments per track are startup class.
- Three problems:
  1. AVPlayer hangs up on segments it no longer wants when it seeks. The proxy never noticed; it only saw the write fail after the download. Those downloads ran to the end at **urgent** class, which ranks above the **startup** class of the seek's own requests.
  2. Prefetch already downloading at the old position also ran on, and held both prefetch slots, so the new position's prefetch waited for it.
  3. A request two segments ahead counted as a jump. AVPlayer can ask out of order, so prefetch could be thrown away for nothing.
- At the start, nothing downloaded until AVPlayer asked for its first segment.

**BiliFast** (`ripper_session.dart`).
- A request is a seek if it lies more than one segment back or two ahead (`_isSeek`). A seek cancels the track's prefetch and starts a new AutoConcurrency session.
- With `seekBurst`, the first 512 KiB are raced in 64 KiB pieces: the first piece on 3 nodes, the others on 2. New prefetch is held until that head is in.
- `seekHurriesPrefetch`: a seek onto a segment still being prefetched hands its bytes over, cancels it and fetches the rest hurried.
- While the user drags, the app sends `hint(seconds)` and the target segments start downloading before the seek. At open, `prime(startSeconds)` starts both tracks' first segment before AVPlayer asks, which saved 0.5 s on the phone.

**Now.**
- **Hang-ups are heard.** The proxy reads each client connection on its own (`ClientReader`) and cancels the request's handler when the client goes.
- **Abandoned downloads stop.** The Downloader counts the player reads following each in-flight download. When the last one walks away, the download stops if it lies outside its file's window; inside the window it carries on as prefetch, demoted to normal class.
- **A window per file.** With every segment request the proxy tells the file its window: the segment before the one asked for (AVPlayer may still be reading it), that segment, and the prefetch window after it. After a jump, queued and in-flight prefetch outside it stops. The window moves with every request, not only on jumps, so a read AVPlayer drops and asks for again later in a film is judged against where playback is now.
- **A stopped download is forgotten at once.** A request that comes after it starts a new download instead of joining one that is unwinding.
- **Jump detection uses BiliFast's tolerance.**
- **`newVideo()` stops the last video's downloads.**
- **The start is primed** when the caller passes `startPosition`. Only the video segment is primed, since AVPlayer reads one of the audio renditions and which one is not known yet. Priming starts the playback session first: AutoConcurrency's startup boost to 16 connections, which otherwise comes only with the proxy's first request. The app has to pass it (section 16): with a resume point, priming segment 0 would waste a segment.

Not ported:
- **The head burst.** Racing 512 KiB on 2–3 nodes duplicates about 1 MB per seek. On a bandwidth-bound link that is time taken from the very segment being waited for: the first bytes come sooner and the whole segment later, and the playable times in results.md count whole segments.
- **Scrub hints.** On tvOS the app could take the target from `AVPlayerViewControllerDelegate.playerViewController(_:timeToSeekAfterUserNavigatedFrom:to:)`. That is app work. The engine side would be a small `prime` at the target.

**On the Apple TV.** This is where the simulator measured the largest difference; see results.md. Without the fix, a seek during playback at DV bitrates waits for the abandoned downloads of the old position, each several MB, to finish at urgent priority before its own get the link.

## 9. Hedging and retries

**BTRCore.**
- It keeps BTR's piece loop: up to 3 rounds within 25 s, candidates two at a time. A second copy starts when the first is near missing its deadline (`hedgeDue`), and a failed attempt that received at least 32 KiB is resumed.
- BiliTV changes:
  - without a deadline only a stall warrants a copy;
  - the delay is at least twice the observed first byte;
  - at most `limit/8` copies run at once.
- The proxy retries a failed read for 60 s while AVPlayer stays connected, resuming after the bytes already sent, because AVPlayer treats an error on a segment as fatal.

**BiliFast.**
- It uses BTR's `hedgeDue` without the budgets, plus hurry copies. The next copy goes once the previous is late to its first byte (twice the node's usual, within 250–600 ms), stalls for 1 s, or is past twice its expected time with under 75% in.
- A third copy in a hurry, tail backups for the last piece of a range, and late-binding copy targets.
- A read that fails after every retry is reported to the app (`onFatal`), which refreshes the URLs or falls back to direct mode.

**Now.** Unchanged.

**On the Apple TV.** On a shared link every copy takes bandwidth from the segment being waited for. BiliTV's restraint (copy budget, first-byte floor) was a measured response to that on the TV, and BiliFast's aggressive hurry copies were tuned for a phone with a 17.5 MB/s node. The proxy's 60 s retry and BiliFast's fatal report solve the same problem at different layers. Expiring URLs (BiliFast's `replaceUrls`) are still open in BTRCore; see TODO.md.

## 10. Reaction to a network change

**BTRCore.** None. Back-off and bans stay until the video ends.

**BiliFast.** The app reports path changes. Bans, back-off, damaged blocks and node records are reset, measurements are dropped if the interface changed, and the memory's network is looked up again.

**Now.** Unchanged, apart from two partial covers: probation and healing let a node banned during a blip come back, and the memory looks the network up again at each new video.

**On the Apple TV.** A TV rarely changes network. Back-off is capped at 60 s, and `ordered()` falls back to blocked nodes when all are blocked, so a Wi-Fi drop cannot lock playback out. Not worth porting yet.

## 11. Idle behaviour

**BTRCore.** Nothing special. While paused, AVPlayer keeps buffering and the proxy keeps 45 s prefetched. Memory is a 256 MiB LRU per video, cleared by the next video.

**BiliFast.** BiliFast plays several videos at once in feeds. A paused card or a covered page goes idle: it keeps 5 s behind and 10 s ahead and prefetches nothing more. A 128 MiB budget across sessions sheds idle sessions first. A covered page drops its prefetch.

**Now.** Unchanged. `newVideo()` now stops the last video's downloads, which is what matters with one playback at a time.

**On the Apple TV.** One playback at a time; nothing to port.

## 12. Audio

**BTRCore before.** Audio shared the queue with video. With 音频加速 off, audio went as one piece over one connection, as in BTR.

**BiliFast** (`audioFirst`).
- Audio player reads get +100 priority and at least startup class.
- While an audio read waits, video may not take the last 2 connections.
- An audio read under 256 KiB is one piece, raced over the 2 best nodes.
- On the phone an audio segment had waited 2.59 s for its first byte behind video.

**Now: ported in part.**
- Audio reads rank +100 above video reads of their class, and audio prefetch +5 above video prefetch. A prefetch the player joins is re-ranked as the read it has become, so an audio prefetch AVPlayer waits on goes before video reads too.
- An audio range up to 256 KiB is one request.
- Not ported: the 2-copy race, which doubles audio bytes on every read, and the connection reserve. With the boost, an audio read takes the next connection that frees, which on the TV is a fraction of a second.

**On the Apple TV.** At DV bitrates the link is nearly full of video. An audio segment that waits behind video pieces runs the audio buffer dry, and AVPlayer stalls on audio as on video. Dolby Atmos (E-AC-3, 768 kbit/s) makes audio segments 3–4 times larger than AAC's but still small. Tested (`SettingsAndPrefetchTests.testAudioGoesFirstAndSmallAudioIsOnePiece`).

## 13. How the local HLS source serves the player

**BTRCore** (`LocalProxy.swift`, `HLSGenerator.swift`).
- A Network.framework HTTP/1.1 server on 127.0.0.1 with keep-alive.
- When the length is known, the response head goes out at once, because AVPlayer abandons a request with no answer after about 5 s. The body is then streamed in order as pieces land.
- Init segments are patched (`hev1` → `hvc1`, `dvhe` → `dvh1`). A failed read is retried for 60 s while AVPlayer is connected.
- The master playlist declares Dolby Vision as Apple specifies: `CODECS` / `SUPPLEMENTAL-CODECS` / `VIDEO-RANGE` from the init segment's `dvcC`/`dvvC`. It also has the audio groups (E-AC-3 or FLAC, plus AAC) and an I-frame playlist for scrubbing thumbnails. `BANDWIDTH` is the peak segment rate.

**BiliFast** (`local_http/`, `playback_builder.dart`).
- A raw socket server with one request per connection (`Connection: close`), an exact `Content-Length` and never chunked, "the shape AVPlayer accepted on the phone".
- Headers and index are served from memory. A single variant with peak `BANDWIDTH`, and byte-range playlists into `v.mp4` / `a.mp4`.

**Now.** The only change is that the proxy hears a client hang up mid-response (section 8). Playlists are unchanged: Dolby Vision, HDR and audio declarations were not touched.

**On the Apple TV.** BTRCore's server is the more complete one (keep-alive, early head, retries, Dolby Vision signalling, thumbnails). Hearing the hang-up is what makes the seek fix possible.

## 14. How each project measures

BiliFast's only published number is a seek chart (`docs/speed/seek.svg`):
- An iPhone 17 Pro Max, 4K and HDR videos, 70+ seeks: typically 3.0 s with BiliFast against 15 s or more 直连.
- The chart caps at 15 s, and five of six 直连 values sit on the cap.
- Its seek timer starts when the finger lifts (`seek_timer.dart`), after the app has already sent the scrub hint, so BTR mode gets a head start that 直连 does not.
- The network and node mode are not stated.
- Its `ripper_bench.dart` (PC) times first bytes and cold 4 MiB reads, not playback.

This branch measures through the proxy with an emulated AVPlayer (`PlaybackBench`):
- the same requests AVPlayer makes;
- a seek drops the requests in flight, as AVPlayer does;
- start, seek and ready times are measured from the moment the player asks.

It runs against a simulated CDN (offline, repeatable, before/after on the same seeds). It can also run against Bilibili's: `bili-play --bench`, anonymous or `--login`, and `BiliBench` on the TV. Both anonymous attempts in this work were answered HTTP 412 before any media request, so the numbers in results.md are the simulator's. results.md also has the method and its limits.

## 15. Live streams

How BiliFast plays live streams:
- **Endpoint.** `getRoomPlayInfo` (`protocol=0,1`, `format=0,1,2`, `codec=0,1`, WBI-signed) with preference HLS fMP4 HEVC → fMP4 AVC → TS AVC. FLV and TS-HEVC are refused.
- **No engine.** The signed CDN m3u8 goes straight to AVPlayer, with no engine and no local server (`live_player_controller.dart:41`, `:502`).
- **One URL.** It keeps one URL, with no alternate lines and no relay ordering.
- **Recovery.** A failure, an ended playlist or 15 s of continuous loading triggers an immediate refetch of the play info. Two failures before 60 s of steady play, or three refetches in 5 minutes, end in a 重试 button.
- **What it lacks.** No backoff, no quality or codec step-down, no live-edge return after a pause, and no refresh before the URL expires.
- **自动 quality.** It asks for qn 10000, the heaviest stream.

BiliKit's live model already does better than BiliFast on several points:
- `LivePlayInfo` keeps every rendition, each with one URL per CDN line, best first.
- It drops FLV and TS-HEVC.
- It hands the player Referer and UA headers.

Recommendations for the live player (another agent's work; none of this is engine code in this branch):

1. **Rotate lines before refetching.** On a failure or a stall, try the next CDN line of the same rendition before calling `getRoomPlayInfo` again (BiliFast keeps one URL, so every recovery costs an API call that often returns the same line). Abroad this is the main robustness gain.
2. **Put relay and P2P lines last.** That means hosts matching `mcdn.`, `/v1/resource/` paths and `os=mcdn`. They are the likeliest to be slow from outside China, and BTRCore's `CDN.isRelay` already recognises them.
3. **Watch for stalls, with a budget and backoff.** Watch `timeControlStatus`, `AVPlayerItemPlaybackStalled`, `FailedToPlayToEndTime` and `DidPlayToEndTime`. Refetch with 1, 2 and 5 s backoff, at most 3 times in 5 minutes, and reset the budget after 60 s of steady play. Treat an error on the play-info call itself as retryable (BiliFast gives up at once).
4. **Step quality down after repeated stalls.** Abroad, default 自动 to a mid quality rather than 原画.
5. **Return to the live edge after a pause or a return from the background**, and refresh the URL before its `expires`.
6. **Don't route live through BTRCore as it is.** Live segments are 1 s long (`docs/api/live.md`), so splitting them into pieces only adds round trips. What could help is a small live proxy that requests each segment from two lines and keeps the first to answer. That would be new engine code, worth it only if line rotation is not enough.

## 16. What the app needs to do

The engine changes work without the app, except for these, which are app code and so left to the integrator:

1. **Pass the start position.** `BiliPlayer.prepare(bvid:page:selection:startPosition:)` (and the `epID` variants) primes the segment playback starts on. Pass the position playback will really start from: the resume point when the player is going to seek there, 0 otherwise. Passing nothing keeps today's behaviour.
2. **Report the buffer and stalls.** Call `player.session.downloader.reportBuffer(ahead:playing:)` from the periodic time observer, and `reportStall()` on `AVPlayerItemPlaybackStalled`. Without them AutoConcurrency never sees a low buffer or a stall (section 5).
3. **Measure on the TV.** `BiliBench.run(bvid:page:options:client:log:)` with the app's logged-in client, from a debug launch argument like `-probe`, times 杜比视界 on the TV's own link (results.md, "Repeating it").
4. **Optionally, a scrub hint.** `AVPlayerViewControllerDelegate.playerViewController(_:timeToSeekAfterUserNavigatedFrom:to:)` gives the seek target before the seek. Starting that segment then would need a small engine call, such as a `prime` at a position on `BiliPlayer`, which this branch does not add.

