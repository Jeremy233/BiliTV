# Brief: topshelf

Build the Top Shelf extension and the links that open the app into playback. SPEC 6.19.
This runs after the feature screens are merged.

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
