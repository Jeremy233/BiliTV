# BiliTV

A personal tvOS Bilibili client, installed from Xcode rather than the App Store. The goal is smooth 4K / HDR / Dolby Vision playback from overseas. To get it, a local proxy downloads each stream over many parallel connections (BTR-style) and serves it to `AVPlayer` as HLS. AVKit then handles Dolby Vision and Match Content natively.

What's left to do is tracked in [TODO.md](TODO.md).

## Repo layout

| Path | What |
|---|---|
| `BiliKit/` | Swift package: the Bilibili web API (QR login, WBI signing, `playurl`, user/feeds). Comes with a `bilikit-cli` for testing. |
| `BTRCore/` | Swift package: multi-connection range downloader, SIDX/fMP4 parsing, local HTTP proxy, and DASH → HLS playlist generation. Comes with a `btr-bench` CLI. |
| `BiliPlayback/` | Swift package gluing the two: BV id → playurl → stream pick → BTRCore session → master playlist URL. Comes with `bili-play`, a macOS end-to-end test player. |
| `BiliTV/` | The tvOS app (SwiftUI, tvOS 26+). The Xcode project is generated from `BiliTV/project.yml` by [XcodeGen](https://github.com/yonaskolb/XcodeGen). |
| `docs/` | Notes such as `api-notes.md` (the API endpoints and the rules for calling them). |

### App structure (`BiliTV/BiliTV/`)

```
App/            the shell: app entry, sidebar, routes, launch options, shared stores
DesignSystem/   tokens and the components every screen is built from
Services/       AppServices (the ONE place that picks implementations) and one folder per feature
                domain: protocol + real (BiliKit / BTRCore) + mock (`-useMocks`)
Features/       one folder per feature: Home, Following, Popular, Zones, Search, PGC, Live, Library,
                Uploader, VideoDetail, Player, Account, Settings, Gallery
Resources/      Info.plist, asset catalog
```

The details are in [docs/design/ARCHITECTURE.md](docs/design/ARCHITECTURE.md).

## Build

```bash
brew install xcodegen
```

```bash
cd BiliTV && xcodegen generate
```

```bash
cd BiliTV && xcodebuild -scheme BiliTV -destination 'generic/platform=tvOS Simulator' build
```

`BiliTV.xcodeproj` is generated, so regenerate it after editing `project.yml` or adding or removing files. Do not hand-edit the project.

To run in the simulator you need the tvOS simulator runtime. Install it from Xcode › Settings › Components, or with `xcodebuild -downloadPlatform tvOS` (several GB).

## Signing team

Your team ID and bundle id stay out of git. They go in `BiliTV/Config/Local.xcconfig`, which is gitignored, and `scripts/git-hooks/pre-commit` blocks any commit that contains a team ID:

```bash
cp BiliTV/Config/Local.xcconfig.example BiliTV/Config/Local.xcconfig
```

Then replace `YOUR_TEAM_ID` in `DEVELOPMENT_TEAM` with your team ID (shown in Xcode › Settings › Accounts, or developer.apple.com › Membership) and set `PRODUCT_BUNDLE_IDENTIFIER` to something unique, for example `com.<you>.bilitv`. `Config/Base.xcconfig` includes `Local.xcconfig`, so the setting survives `xcodegen generate`. Picking the team in Xcode's Signing tab also works, but the next regeneration discards it.

A free Apple ID works too: apps signed with a free account expire after 7 days, paid accounts after 1 year.

## Privacy

This repo is meant to be public. After cloning, enable the secret-scanning hook once:

```bash
git config core.hooksPath scripts/git-hooks
```

`scripts/git-hooks/pre-commit` blocks commits that contain cookies or tokens, signing material, Apple team IDs, absolute home paths, network captures, or files over 5 MB.

- Login cookies (`SESSDATA`, `bili_jct`, …) are stored only in the Keychain, never in files, `UserDefaults`, or logs.
- Never commit real API responses. Commit only scrubbed fixtures, with mids, names, cookies and signed CDN URLs replaced.
- Keep personal values (team ID, bundle id) in `BiliTV/Config/Local.xcconfig`, which is gitignored. Never write absolute paths into committed files.

## Pair an Apple TV wirelessly in Xcode

1. Put the Mac and the Apple TV on the same network.
2. On the Apple TV, open **Settings › Remotes and Devices › Remote App and Devices** and stay on that screen.
3. In Xcode, open **Window › Devices and Simulators** (⇧⌘2) › **Devices**. The Apple TV appears under "Discovered"; click **Pair** and enter the code shown on the TV.
4. The first run may ask you to enable **Developer Mode**. On the Apple TV, go to **Settings › Privacy & Security › Developer Mode** and turn it on; the TV restarts.

## Match Content (needed for DV/HDR switching)

On the Apple TV, open **Settings › Video and Audio › Match Content** and turn on both **Match Dynamic Range** and **Match Frame Rate**. Set **Format** to 4K SDR (recommended) so that Match Content switches the display to HDR10 or Dolby Vision only when the content actually is HDR or DV.

The player sets `AVPlayerViewController.appliesPreferredDisplayCriteriaAutomatically = true`. With that set, AVKit reads the asset's `preferredDisplayCriteria` and changes the display mode on its own. Dolby Vision is only signalled if the generated HLS playlist declares `VIDEO-RANGE=PQ` and a `dvh1.*` codec (BTRCore's job).

## Run on device

1. Pair the Apple TV (see above) and set the team.
2. Open `BiliTV/BiliTV.xcodeproj`, pick the **BiliTV** scheme and your Apple TV as the destination, and press ⌘R.
3. Command line alternative: `xcodebuild -scheme BiliTV -destination 'platform=tvOS,name=<Apple TV name>' -allowProvisioningUpdates build`, then install from Xcode.

The debug player (设置 › 关于 › 调试播放, or `-tab settings -settingsPage debugPlay`) opens with `BV19u8BzREBk` (public, has 杜比视界 qn 126). Sign in first. With `-useMocks`, the quality setting maps to Apple's public sample streams instead. The stats overlay shows BTR on/off, resolution, video range, codec, frame rate, indicated/observed bitrate, stall count, dropped frames and buffer.

Debug launch arguments (Debug builds; put them after `--` with `xcrun devicectl device process launch … com.example.bilitv -- …`):

| Argument | Effect |
|---|---|
| `-autoplay <BV> [-qn 126]` | Open the player at once (qn 116 1080P60, 120 4K, 125 HDR, 126 Dolby Vision) |
| `-btr on\|off` | Override Settings › BTR acceleration. Off = plain player baseline: one request per player range to Bilibili's own URL, no extra connections, hedging or prefetch |
| `-tab <tab>` | Start on that sidebar tab (`home`, `popular`, `settings`, …); the full list of launch options is in `docs/design/ARCHITECTURE.md` |
| `-probe <BV> [-qn N]` | Console-only CDN bandwidth probe (1 vs N connections per host) |
| `-useMocks` | Offline mocks instead of BiliKit + BTRCore |

Console logs (`--console`): `[Player]` once per second (startup, buffer, fps, bitrate, stalls, BTR) and `[BTR] stats` every 5 s (speed, connections, per-CDN-host speed and state; host names only, never signed URLs).

## End-to-end test on the Mac (`bili-play`)

Log in once with `cd BiliKit && swift run bilikit-cli login`, then:

```bash
cd BiliPlayback && swift run bili-play BV19u8BzREBk --qn 126 --seconds 60
```

It opens a window with AVPlayer playing through the local BTR proxy and prints one status line per second plus a summary (startup time, stalls, video range / Dolby Vision as AVFoundation sees it, per-CDN speed). Options: `--headless`, `--mode mainland|overseas|custom`, `--threads N`, `--codec hevc|avc|av1`.

## 24-hour BTR on/off benchmark

```bash
scripts/ab-benchmark.sh [BV] [qn] [hours] [seconds-per-run]   # defaults: BV19u8BzREBk 126 24 120
```

Every hour it plays the video headless and muted with `bili-play --btr off` and `--btr on` (order alternates) and appends a row to `~/Library/Caches/bilitv-ab/<start>/summary.tsv`: local and Beijing time, startup, stalls, stall time, min/avg buffer. Run it under `caffeinate -i -s` so the Mac doesn't sleep. To run it on another Mac without Xcode, build universal binaries (`swift build -c release --arch arm64 --arch x86_64`), copy `bili-play` and `bilikit-cli` next to the script, and set `BILI_PLAY` to the `bili-play` path.

## How the app uses the packages

`AppServices.makeDefault()` returns `RealServices.make()`; pass `-useMocks` for the offline mocks. The protocols in `ServiceProtocols.swift` are app-owned. If BiliKit or BTRCore expose different shapes, change the adapters, not the views.

## License

BiliTV is free software under the [GNU General Public License v3.0](LICENSE): you may use, study, change and share it, and anything you distribute that is based on it must stay under the GPL with its full source code available.

The parts of `BTRCore` ported from Bilibili-thread-ripper keep their MIT notice (see Credits below); MIT code may be combined into a GPL project.

## Credits

- The download acceleration in `BTRCore` is a Swift port of [Bilibili-thread-ripper](https://github.com/MrTangLuyao/Bilibili-thread-ripper) (MIT). Its license is in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
- Several engine improvements (node memory, ban probation, seek detection, start priming, audio first) are derived from [BiliFast](https://github.com/KaiC5504/BiliFast) (GPL-3.0), which ports the same engine to Dart. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and [docs/engine/comparison.md](docs/engine/comparison.md).

## Disclaimer

BiliTV is an unofficial, personal project. It is not affiliated with or endorsed by Bilibili. It only plays what the logged-in account can already watch and does not bypass region, membership or DRM restrictions. Login cookies stay in the device Keychain and are never written to the repository.
