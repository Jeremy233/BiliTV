# Engine measurements, before and after

What was measured on the `engine` branch, how, and with what limits. The mechanisms are explained in [comparison.md](comparison.md).

## What was measured

- **Against Bilibili: nothing.** Both attempts were stopped by risk control before any media request; see [Real service](#real-service).
- **The whole engine against a simulated CDN.** That is the Downloader, the local proxy and the HLS playlists, played by an emulated AVPlayer. The comparison is paired: for every scenario and seed, the engine before this work and after it run back to back on the same simulated network, alternating which goes first. The [tables](#simulator-results) below come from those logs.
- **The mechanisms, by unit tests.** Each change has tests that fail, or do not compile, without it. The simulator numbers say how much the changes are worth on a model of the Apple TV's link; the tests say they do what they claim.

The simulator is a model, not the Apple TV. Its numbers compare two engines under the same assumptions. They do not predict seconds on the TV. The integrator's runs on the real network (see [Repeating it](#repeating-it)) are what settle that.

## The engines

- **Before**: BTRCore at `46d5500`. That is the engine this work started from (`5906b7c`) plus three measurement-only commits: connection counters in `DownloaderStats` (stats only; BTR off now reports its connection too), the emulated player `PlaybackBench`, and the simulator.
- **After**: `881eabf`, the final engine, with five changes:
  - a seek stops the old position's downloads, and the jump detection tolerates out-of-order requests;
  - audio before video of its class, and small audio as one piece;
  - priming the start segment;
  - remembering node speeds per network;
  - ban probation.

  It also has the fixes from a review of those changes:
  - `f8a71af`: a stopped download is forgotten at once, and each file's window keeps the segment before the one asked for.
  - `487e790`: remembered speeds learn from failures, and probation is for silent bans only.
  - `ec56d1e`: queue ranks follow promotion and demotion, and priming starts the video only.
  - `881eabf`: priming starts the playback session, the startup boost to 16 connections. Without it, the cold scenario below showed a cold engine priming its start with 8 connections, and starting slower than without priming. A sixth change, ranking prefetch in playback order, was measured and reverted; see [A change that was taken back](#a-change-that-was-taken-back).

The harness is the same for both, except that the after run passes `startPosition: 0` and an in-memory node memory to `BTRPlaybackSession`. The before engine has neither API. The app gets the memory by default. For priming, the app has to pass the start position (see [comparison.md, section 16](comparison.md#16-what-the-app-needs-to-do)).

## Method

### The emulated player: `PlaybackBench`

`PlaybackBench` (BTRCore) plays the master playlist through the local proxy over HTTP, as AVPlayer does:

- It loads the playlists, takes the first variant and its audio group's default rendition, then reads the two init segments.
- It requests media segments one at a time per track, video and audio side by side, while the buffer is below a target.
- The playhead moves in real time once the segment at the position is in on both tracks. A stall is counted when a track runs dry, and playback resumes once a second is buffered.
- It reports the playhead to the proxy once a second and right after a seek, as the app does.
- A seek cancels the requests in flight (closing their connections, as AVPlayer does) and asks for the segment at the target.

What it times, from the moment the player asks for a position:

| Measure | Meaning |
|---|---|
| first byte | the first byte of the video segment at the position |
| playable | that segment is in on both tracks: the first frame can show |
| 10 s ready | 10 s past the position are in on both tracks |
| fill | during 15 s with no buffer limit right after the start: what reached the player (cached bytes included) and what the CDN delivered |
| never served | bytes the CDN sent that never reached the player, including prefetch still ahead when the run ends |
| cut or lost copies | the part of those bytes from attempts that were cancelled or lost a hedge race (the engine's own "wasted") |
| connections opened | transfers that needed a new connection rather than reusing one |

The player starts playing as soon as the segment at the position is in. AVPlayer waits longer when it predicts a stall, so the stall counts are pessimistic for both engines alike.

### The simulated CDN: `btr-bench sim`

Every transfer shares one link, max-min fair, each capped at its node's speed per connection. A request on a connection that worker slot has not used with that node in the last 60 s pays a TCP and TLS handshake first (two round trips).

| Node | First byte (plus one 160 ms round trip, ×0.85–1.15) | One connection | Slow first byte |
|---|---|---|---|
| upos-hz-mirrorakam.akamaized.net (Bilibili's primary) | 90 ms | 1.2 MB/s | 20% of requests, +600 ms |
| upos-sz-mirroraliov | 300 ms | 0.9 MB/s | – |
| upos-sz-mirrorcosov (Bilibili's backup) | 450 ms | 0.6 MB/s | 10%, +800 ms |
| cn-hk-eq-01-01 | 500 ms | 0.25 MB/s | – |
| cn-hk-eq-01-03 | 600 ms | 0.15 MB/s | – |

Where the numbers come from:
- **The link:** 2.8 MiB/s, after BTRCore's own comments on the Apple TV ("bandwidth-bound … ~2.7 MB/s").
- **First bytes of 0.4–0.9 s:** from the same comments.
- **The order of the nodes:** from BiliFast's phone measurements (Akamai fastest, then aliov, cosov and the Hong Kong nodes last).

None of the node numbers were measured from the TV.

The stream is synthetic, with a real init segment and sidx:
- **Video:** 30 minutes of HEVC at 13 Mbit/s, the bitrate of 杜比视界 in the BV19u8BzREBk playurl fixture. The fast scenario uses 20 Mbit/s, the low end of BTRCore's README estimate for 4K 杜比视界. Segments are 5 s, each 0.6–1.4 times the average (4.9–11.4 MB at 13 Mbit/s).
- **Audio:** AAC at 320 kbit/s.
- **CDN mode:** overseas, so the engine works with the five nodes above.

Each run uses the engine's default settings: automatic thread count, 45 s buffer ahead, audio acceleration on. The run:

1. Start at 0.
2. 15 s of fill.
3. Three seeks, to 596 s, 1192 s and 272 s. Each is 1.5 s into a segment, and each is followed by 4 s of playback with a 30 s buffer target.

The scenarios:

| Scenario | What changes |
|---|---|
| base | An unmeasured 8 s playback of another video (files of its own) runs first on the same engine, as in an app that has played something before. |
| cold | No video before: the engine's very first. |
| degrade | As base, but 24 s into the measured video Akamai drops to 5% of its speed and every first byte takes 3 s longer. |
| fast | As base, on an 8 MiB/s link with 20 Mbit/s video. |

Seeds vary segment sizes, slow first bytes and jitter. Base uses five seeds and the others three. Each scenario and seed ran on both engines one after the other, the first of the pair alternating.

### Units

MB in the tables is MiB (2²⁰ bytes), as the tools print it. Times are seconds of wall time on the Mac (macOS 26.6, Apple M1 Pro, 10 cores; a simulator run uses about 5% of one core). Seek times are the median over every seek of every run of the scenario; the rest are medians over runs.

## Simulator results

Medians, before → after, from the paired runs of `881eabf` against `46d5500`. Base has nine seeds: seeds 6–9 ran while the rest of the suite was running, two simulations at a time. Every run is listed in the [appendix](#appendix-every-run).

### base: nine seeds

| | Before | After |
|---|---|---|
| Prepare: init and sidx (s) | 0.54 | 0.52 |
| Start: first byte (s) | 1.21 | 0.49 |
| Start: playable (s) | 5.12 | 4.43 |
| Start: 10 s ready (s) | 9.09 | 9.16 |
| Seek: first byte (s) | 1.07 | 0.53 |
| Seek: playable (s) | 6.41 | 4.31 |
| Seek: 10 s ready (s) | 15.62 | 12.56 |
| Seeks never ready in 30 s | 0 | 0 |
| Stalls per run | 4 | 4 |
| Stalled (s per run) | 6.50 | 6.20 |
| Fill: to the player (MB/s) | 2.14 | 2.39 |
| Fill: from the CDN (MB/s) | 2.75 | 2.62 |
| Downloaded (MB) | 231 | 196 |
| Never served (MB) | 87 | 56 |
| Cut or lost copies (MB) | 24 | 29 |
| Hedges | 96 | 71 |
| Connections opened | 11 | 16 |

### cold: the engine's first video, three seeds

| | Before | After |
|---|---|---|
| Prepare: init and sidx (s) | 1.13 | 1.09 |
| Start: first byte (s) | 0.42 | 0.97 |
| Start: playable (s) | 4.46 | 4.91 |
| Start: 10 s ready (s) | 9.55 | 8.78 |
| Seek: first byte (s) | 1.15 | 1.02 |
| Seek: playable (s) | 6.03 | 4.12 |
| Seek: 10 s ready (s) | 15.17 | 12.53 |
| Seeks never ready in 30 s | 0 | 0 |
| Stalls per run | 4 | 4 |
| Stalled (s per run) | 5.40 | 5.80 |
| Fill: to the player (MB/s) | 2.56 | 2.35 |
| Fill: from the CDN (MB/s) | 2.71 | 2.75 |
| Downloaded (MB) | 216 | 198 |
| Never served (MB) | 69 | 49 |
| Cut or lost copies (MB) | 23 | 32 |
| Hedges | 86 | 72 |
| Connections opened | 60 | 52 |

### degrade: Akamai slows down 24 s in, three seeds

| | Before | After |
|---|---|---|
| Prepare: init and sidx (s) | 0.29 | 0.62 |
| Start: first byte (s) | 1.26 | 0.68 |
| Start: playable (s) | 6.11 | 3.68 |
| Start: 10 s ready (s) | 11.28 | 9.06 |
| Seek: first byte (s) | 1.05 | 0.69 |
| Seek: playable (s) | 6.90 | 5.21 |
| Seek: 10 s ready (s) | 16.57 | 12.93 |
| Seeks never ready in 30 s | 0 | 0 |
| Stalls per run | 4 | 4 |
| Stalled (s per run) | 5.00 | 8.60 |
| Fill: to the player (MB/s) | 2.10 | 2.34 |
| Fill: from the CDN (MB/s) | 2.62 | 2.49 |
| Downloaded (MB) | 222 | 190 |
| Never served (MB) | 82 | 44 |
| Cut or lost copies (MB) | 21 | 28 |
| Hedges | 107 | 83 |
| Connections opened | 10 | 13 |

### fast: 8 MiB/s link, 20 Mbit/s video, three seeds

| | Before | After |
|---|---|---|
| Prepare: init and sidx (s) | 0.28 | 0.62 |
| Start: first byte (s) | 0.94 | 0.41 |
| Start: playable (s) | 4.80 | 3.64 |
| Start: 10 s ready (s) | 7.83 | 6.86 |
| Seek: first byte (s) | 0.44 | 0.49 |
| Seek: playable (s) | 4.04 | 2.92 |
| Seek: 10 s ready (s) | 10.13 | 8.32 |
| Seeks never ready in 30 s | 0 | 0 |
| Stalls per run | 1 | 0 |
| Stalled (s per run) | 0.10 | 0.00 |
| Fill: to the player (MB/s) | 3.98 | 4.26 |
| Fill: from the CDN (MB/s) | 4.53 | 5.19 |
| Downloaded (MB) | 364 | 328 |
| Never served (MB) | 116 | 91 |
| Cut or lost copies (MB) | 30 | 36 |
| Hedges | 91 | 72 |
| Connections opened | 7 | 5 |

### What got better, what did not, and why

**Seeks got faster in every scenario.** Medians over all seeks:

| Scenario | Playable | 10 s ready | First byte |
|---|---|---|---|
| base | 6.41 → 4.31 s (−33%) | 15.62 → 12.56 s (−20%) | 1.07 → 0.53 s |
| cold | 6.03 → 4.12 s | 15.17 → 12.53 s | 1.15 → 1.02 s |
| degrade | 6.90 → 5.21 s | 16.57 → 12.93 s | 1.05 → 0.69 s |
| fast | 4.04 → 2.92 s | 10.13 → 8.32 s | 0.44 → 0.49 s |

The old position's downloads now stop instead of finishing at urgent priority, and its prefetch no longer holds the prefetch slots (comparison.md, section 8); each mechanism has a test in `SeekTests`. For scale: every seek lands 1.5 s into a segment, so 10 s past it means three segments, about 24 MB at 13 Mbit/s. On a 2.8 MiB/s link that alone takes about 8 s, against 12.6 s now and 15.6 s before.

**The start got faster when the engine had played something before, but not on its very first video.**
- **base:** the first frame (playable) went from 5.12 to 4.43 s and the first byte from 1.21 to 0.49 s; 10 s ready did not change (9.09 → 9.16 s). Three changes contribute:
  - In this scenario the earlier video's downloads, which the old engine let run on, competed with the start; `newVideo()` now stops them.
  - The node memory shares the first range by speed.
  - Priming starts the segment before the player asks. The emulated player asks within milliseconds, so the simulator credits priming with almost nothing. AVPlayer takes longer to ask.
- **degrade and fast:** playable went from 6.11 to 3.68 s and from 4.80 to 3.64 s.
- **cold:** the first frame came 0.1–0.4 s later in all three seeds (median 4.46 → 4.91 s), and the first byte later in two of them (0.42 → 0.97 and 1.41 s). 10 s ready came sooner in two of three (median 9.55 → 8.78 s). This is not explained yet. One likely cause is where the primed segment's first piece goes when no node has been measured. Before `881eabf` the cold start was worse still, because priming split the start for 8 connections. In an earlier run of the engine at `27e2eba` (three seeds), playable went from 4.56 to 5.23 s and 10 s ready from 8.42 to 11.02 s.

**Prepare (init and sidx) did not change measurably.** Over all runs that followed another video, it took 0.26–0.90 s before and 0.26–0.77 s after. The medians differ by scenario (base 0.54 → 0.52 s, degrade 0.29 → 0.62 s, fast 0.28 → 0.62 s), but every difference is within that spread.

**A degrading node.** Akamai drops to 5% of its speed 24 s in, before the seeks:
- Seeks still improved: playable 6.90 → 5.21 s, ready 16.57 → 12.93 s.
- Stalled time per run rose on one seed of three (4.2 → 8.6 s); the other two barely moved (9.7 → 9.4 and 5.0 → 5.7 s).
- No change in this branch makes the engine react to a degrading node faster than before. BiliFast's per-node first-byte model would be the mechanism for that (comparison.md, section 2).

**Stalls did not change on the 2.8 MiB/s link.**
- Both engines stall about 4 times per run, mostly right after the start or a seek, because the emulated player starts on the first complete segment (see Method).
- Stalled time per run: base 6.5 → 6.2 s.
- On the 8 MiB/s link, stalls went from 1 to 0 per run.

**Less bandwidth is spent on bytes the player never gets.**
- Never served per run: base 87 → 56 MB (−36%), cold 69 → 49, degrade 82 → 44, fast 116 → 91.
- Downloaded in all: base 231 → 196 MB.
- Hedges: base 96 → 71.
- The engine's own "wasted" figure (cut or lost copies) went up, base 24 → 29 MB. The downloads it now stops count their partial bytes there. The old engine finished those downloads into a cache nobody read: never served, but never counted as wasted.

**CDN throughput during the fill was mixed.**

| Scenario | Before | After |
|---|---|---|
| base | 2.75 MiB/s | 2.62 MiB/s (−5%) |
| cold | 2.71 MiB/s | 2.75 MiB/s |
| degrade | 2.62 MiB/s | 2.49 MiB/s |
| fast | 4.53 MiB/s | 5.19 MiB/s (+15%) |

What reached the player rose in base (2.14 → 2.39 MiB/s) and fast (3.98 → 4.26). It includes bytes prefetched before the fill began. Whether the 5% less on the slow link is noise or a cost of stopping downloads was not established.

**Connections.** New connections per measured video:
- base 11 → 16, degrade 10 → 13, fast 7 → 5: the earlier video had opened most of them, and they were reused.
- cold 60 → 52: the engine's first video opens them all.

**Not measured here:**
- **Probation and the memory's failure learning:** the simulated CDN never fails a request.
- **Audio first on its own:** the simulator has a single AAC track.
- **The node memory on its own:** base differs from cold in the memory and in the earlier video's leftover downloads at once.

The unit tests cover these mechanisms (`CDNResolverTests`, `NodeMemoryTests`, `SettingsAndPrefetchTests`).

### A change that was taken back

Ranking each prefetch range 25 below every nearer prefetch of its file (commit `d5d3732`) gave the next segment's pieces the connections before the following segment's. `DownloaderTests.testPrefetchRunsInPlaybackOrder` showed the interleaving it removes. In the simulator (base scenario, seeds 11–13, against the engine just before it) it changed nothing beyond noise:

| | Without | With |
|---|---|---|
| Start: playable (s) | 3.27 | 2.93 |
| Start: 10 s ready (s) | 8.56 | 8.81 |
| Seek: playable (s) | 3.72 | 3.41 |
| Seek: 10 s ready (s) | 12.06 | 12.16 |
| Fill from the CDN (MB/s), per seed | 2.63, 2.63, 2.79 | 2.54, 2.49, 2.65 |

With no gain to show, and CDN throughput a little lower on every seed, it was reverted (`27e2eba`). These runs used the engine as it was before the review fixes.

## Real service

Two runs of `bili-play --bench` were attempted, anonymous (`BiliClient(persistence: MemoryCookiePersistence())`), against BV19u8BzREBk with the engine from before:

| Run | Time | Requests | Answer |
|---|---|---|---|
| 1 | 2026-12-02 23:14 PST (2026-12-03 15:14 Beijing) | `x/web-interface/nav`, then 2.5 s later `x/web-interface/view` | nav answered; view: **HTTP 412** |
| 2 | 2026-12-03 06:50 PST (22:50 Beijing), after the 10-minute pause | the same | the same: **HTTP 412** |

After each 412 the bench stopped at once. No playurl was requested and no media byte was fetched. After the second, measurement against the real service stopped for this task. Two of the twelve allowed runs were used, sending four API requests in all.

The cause is not known. BiliKit's notes from 2026-12-03 say other anonymous endpoints answer -352 or -412 without the `buvid3` device cookie (`Comments.swift`, `Feeds.swift`), and BiliKit's `view` does not fetch it. Adding that step to the bench in order to get past a 412 is what the task rules out, so the bench was left as it is.

What an anonymous run would have shown, had it worked, is limited too. Logged-out viewers are not offered 4K, HDR or 杜比视界, so their segments are a fraction of 杜比视界's 6–11 MB. Start and seek times at those sizes depend mostly on first bytes, not on the link, so they would understate what the seek changes do at 杜比视界 bitrates. CDN throughput and connection counts would still have been meaningful.

## Repeating it

**The simulator** (offline, about 100 s per run):

```bash
cd BTRCore && swift build -c release --product btr-bench
.build/release/btr-bench sim --seed 1                    # base
.build/release/btr-bench sim --seed 1 --cold             # the engine's first video
.build/release/btr-bench sim --seed 1 --degrade upos-hz-mirrorakam.akamaized.net@24
.build/release/btr-bench sim --seed 1 --link 8 --mbps 20
```

For a before/after comparison:

1. Export the old commit with `git archive <commit> BTRCore | tar -x -C <dir>`.
2. Copy `Sources/btr-bench/Sim.swift`, `Sources/btr-bench/main.swift` and `Sources/BTRCore/PlaybackBench.swift` into it, removing the `startPosition:` and `memory:` arguments if the old engine lacks them.
3. Build both and run every seed on both, alternating which goes first.

**The real service**, on the Mac (one run takes under a minute; the API requests are 2.5 s apart):

```bash
cd BiliPlayback && swift build -c release --product bili-play
.build/release/bili-play BV19u8BzREBk --bench --seed 1                 # anonymous
.build/release/bili-play BV19u8BzREBk --bench --seed 1 --login         # Keychain login from bilikit-cli: 4K, HDR, 杜比视界
.build/release/bili-play BV19u8BzREBk --bench --seed 1 --btr off       # BTR off: one connection to Bilibili's own address
```

`--mode overseas|mainland|custom` and `--threads N` work as in the normal `bili-play`. Each run prints:
- the stream it got;
- start, fill and three seeds' seek timings;
- stalls, bytes downloaded, served and never served, and connections opened;
- each CDN node's state and speed (host names only, never signed URLs).

A 412 or a risk-control code stops the run, and a CDN 412 is reported in the output. To compare engines, alternate runs of the two builds on the same video with different seeds, so each run reads parts of the file the CDN has not just served.

**On the Apple TV.** `BiliBench.run(bvid:page:options:client:log:)` is in the BiliPlayback library. A debug build can call it with the app's logged-in `BiliClient` and print the report to the console, the way `-probe` runs `NetProbe`. That measures 杜比视界 on the TV's own link, which is the number that matters.

## Appendix: every run

Times in seconds. Each seek's numbers are in order: 596 s, 1192 s, 272 s.

| Run | Engine | Start: playable / ready (s) | Seeks: playable (s) | Seeks: 10 s ready (s) | Stalls | Never served (MB) |
|---|---|---|---|---|---|---|
| base-1 | before | 4.8 / 8.6 | 6.6, 8.6, 6.2 | 16.1, 20.6, 16.2 | 5 | 99 |
| base-1 | after | 3.0 / 8.1 | 3.1, 5.4, 4.3 | 11.0, 16.3, 13.4 | 4 | 47 |
| base-2 | before | 5.1 / 9.1 | 5.2, 7.8, 5.0 | 14.5, 15.4, 15.3 | 4 | 75 |
| base-2 | after | 3.7 / 9.2 | 3.3, 5.3, 2.4 | 11.4, 12.3, 12.1 | 4 | 49 |
| base-3 | before | 5.9 / 12.8 | 8.6, 5.0, 6.2 | 18.3, 14.6, 14.5 | 4 | 100 |
| base-3 | after | 5.2 / 11.5 | 5.6, 4.1, 4.1 | 13.3, 11.8, 12.5 | 4 | 57 |
| base-4 | before | 8.2 / 15.0 | 5.1, 9.7, 6.6 | 11.8, 22.3, 15.6 | 4 | 104 |
| base-4 | after | 4.9 / 11.9 | 3.3, 4.8, 4.9 | 9.6, 15.1, 14.1 | 3 | 56 |
| base-5 | before | 4.5 / 8.6 | 5.0, 9.5, 7.3 | 14.8, 18.9, 18.1 | 4 | 80 |
| base-5 | after | 4.4 / 8.8 | 3.4, 5.1, 4.0 | 13.0, 13.7, 14.0 | 3 | 44 |
| base-6 | before | 7.5 / 12.0 | 8.6, 6.3, 6.5 | 15.9, 13.6, 14.7 | 4 | 86 |
| base-6 | after | 5.8 / 12.3 | 5.4, 4.7, 3.2 | 12.2, 12.4, 10.9 | 4 | 42 |
| base-7 | before | 3.1 / 8.0 | 5.6, 6.9, 7.7 | 15.2, 17.6, 13.9 | 5 | 80 |
| base-7 | after | 2.9 / 8.8 | 3.4, 4.4, 4.5 | 12.6, 13.1, 11.1 | 5 | 75 |
| base-8 | before | 4.2 / 8.8 | 6.4, 4.9, 5.2 | 17.0, 12.9, 14.3 | 2 | 87 |
| base-8 | after | 3.0 / 8.4 | 4.7, 3.0, 4.6 | 14.5, 10.0, 14.5 | 3 | 56 |
| base-9 | before | 6.8 / 11.3 | 8.3, 5.5, 5.7 | 16.4, 15.9, 16.9 | 3 | 101 |
| base-9 | after | 4.7 / 10.4 | 4.1, 4.4, 3.8 | 11.2, 15.0, 14.4 | 4 | 56 |
| cold-1 | before | 3.2 / 8.7 | 5.2, 7.9, 7.3 | 14.4, 20.1, 16.5 | 5 | 80 |
| cold-1 | after | 3.6 / 7.8 | 3.1, 5.4, 4.3 | 10.8, 15.9, 13.6 | 4 | 47 |
| cold-2 | before | 4.5 / 9.6 | 5.2, 7.8, 4.5 | 13.5, 16.6, 15.2 | 4 | 69 |
| cold-2 | after | 4.9 / 8.8 | 3.2, 5.2, 3.5 | 11.1, 11.9, 12.7 | 3 | 49 |
| cold-3 | before | 5.1 / 11.4 | 7.9, 4.6, 6.0 | 15.6, 12.9, 14.5 | 4 | 69 |
| cold-3 | after | 5.2 / 12.8 | 5.4, 3.4, 4.1 | 13.6, 10.3, 12.5 | 4 | 55 |
| degrade-1 | before | 3.9 / 8.0 | 5.2, 7.7, 6.4 | 17.9, 18.0, 15.8 | 4 | 82 |
| degrade-1 | after | 3.0 / 8.4 | 5.2, 5.9, 5.0 | 14.9, 17.3, 13.5 | 4 | 44 |
| degrade-2 | before | 6.1 / 11.3 | 10.5, 8.6, 5.4 | 20.1, 16.9, 14.6 | 4 | 92 |
| degrade-2 | after | 3.7 / 9.1 | 5.3, 5.4, 3.6 | 11.7, 14.1, 12.7 | 4 | 43 |
| degrade-3 | before | 6.1 / 12.6 | 9.4, 5.5, 6.9 | 16.6, 14.2, 15.3 | 3 | 78 |
| degrade-3 | after | 5.0 / 11.6 | 5.5, 4.5, 4.8 | 12.7, 12.9, 12.2 | 4 | 52 |
| fast-1 | before | 4.8 / 7.8 | 3.0, 5.8, 4.0 | 8.9, 11.8, 10.1 | 1 | 116 |
| fast-1 | after | 3.1 / 5.8 | 2.4, 3.7, 2.8 | 6.8, 9.9, 8.7 | 1 | 106 |
| fast-2 | before | 4.0 / 7.5 | 3.6, 4.4, 3.7 | 8.6, 10.6, 11.1 | 0 | 107 |
| fast-2 | after | 3.6 / 6.9 | 2.9, 4.9, 2.4 | 7.5, 9.0, 7.7 | 0 | 78 |
| fast-3 | before | 7.1 / 11.2 | 8.3, 3.6, 4.8 | 15.0, 8.9, 9.6 | 1 | 126 |
| fast-3 | after | 4.9 / 9.4 | 3.3, 3.2, 2.8 | 8.3, 8.4, 7.8 | 0 | 91 |
