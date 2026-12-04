# Brief: topshelf

Build the Top Shelf extension and the links that open the app into playback. SPEC 6.19.
The feature screens are merged.

## You own
- `BiliTV/BiliTVTopShelf/` (the extension target's sources)
- `BiliTV/project.yml`, `BiliTV/BiliTV/Resources/Info.plist` and the entitlements files (you are the
  only agent editing them in this wave)
- `BiliTV/BiliTV/App/DeepLinks.swift` (new) and the smallest possible hook in the app's root to
  call it
- `BiliTV/BiliTV/Services/TopShelf/` (the snapshot writer)

## What to build
- A Top Shelf extension that shows two sections from a snapshot file in the shared App Group
  container: "继续观看" (up to 8, with playback progress) and "关注更新" (up to 12). Selecting an
  item opens the app and plays it; a resumable item starts at its saved position. With no snapshot
  or when logged out, the system falls back to the static Top Shelf image.
- The app writes the snapshot whenever the home data loads and whenever the player closes, then
  tells the system the Top Shelf content changed. The extension never logs in and never holds
  cookies.
- A custom URL scheme and its handling: a link plays a video, an episode or a live room through
  `PlayerCoordinator`, also when the app is launched cold by the link.
- Keep the app buildable and installable without the extension: a second scheme or a build setting
  that leaves the extension out, because signing an extension with an App Group on a free developer
  account can fail and must not block installing the app.

## Verification
- Unit-test the snapshot format (writer and reader) and the link parser.
- Simulator: build with the extension, launch the app with mocks so it writes a snapshot, and take
  a screenshot of the Home Screen with the app in the top row showing the two sections. Open a link
  with `xcrun simctl openurl` and confirm, through a UI test or a screenshot, that playback starts.
- Do not run signed device builds: the integrator does that with the user's consent, because it
  registers identifiers in the user's Apple account. Describe exactly which identifiers and
  capabilities the signed build will need.

## Rules that changed since this brief was written
- Read `docs/design/briefs/README.md` as well: its ownership rules, the naming rule (every top-level
  type, function and file of yours starts with your feature's name, or is private: all features
  compile into one module), the `MockState` states and the verification list apply to you.
- Hooks into files you do not own are single calls into your own code, each on its own line, so
  three briefs can add theirs to the same file and still merge. List every such line in your report.
- Run `scripts/ui-test.sh -only-testing <Class>` for your own classes, then `-only-testing SmokeTests`
  and `-only-testing PlayerTests` once before you finish. Never the whole suite.
- Wait for a test run by running the script itself in the background or in the foreground with a long
  timeout; never with a `pgrep` loop (it matches itself and never ends).

## What exists
- The app's entry is `App/BiliTVApp.swift`; `App/RootView.swift` presents the player for
  `PlayerCoordinator.current` and applies launch routes. One `Navigator` at the root holds the tab
  and every tab's stack. A link is handled by building a `PlayRequest` and calling
  `PlayerCoordinator.play(_:)`; cold launches go through the same path once `RootView` is up.
- 继续观看 comes from `HomeService.continueWatching()` and 关注更新 from `followedVideos()`
  (`Services/Home/HomeService.swift`); `Features/Home/HomeModel.swift` loads both (`load`, `reload`,
  `refreshProgress`), which is where the snapshot is written after home data loads.
- The player closes in `PlaybackSession.close()` (`Features/Player/PlaybackSession.swift`), where
  the snapshot is refreshed after playback.
- The static Top Shelf images are in the asset catalogue (`Top Shelf Image`, `Top Shelf Image Wide`),
  drawn by `scripts/brand/draw-brand.swift`; the system shows them when the extension has nothing.
- `scripts/brand/home-screen-shot.sh` installs the app and screenshots the Home Screen without
  launching it; extend or copy it to show the Top Shelf with the app in the top row.
- `project.yml` already declares `UIBackgroundModes: [audio]`. Simulator builds are unsigned
  (`CODE_SIGNING_ALLOWED=NO`), and an unsigned app has no App Group container: find out what the
  simulator gives you, and if the shared container is unavailable there, say so and prove the
  writer, the reader and the extension separately.
