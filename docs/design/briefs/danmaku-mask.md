# Brief: danmaku-mask

Add 人像防挡: danmaku that do not cover the people in the picture. SPEC 6.14 ("人像防挡").
This runs after the player is merged.

## You own
- `BiliKit/Sources/BiliKit/DanmakuMask.swift` (new) with its tests and fixtures
- `BiliTV/BiliTV/Features/Player/DanmakuMask/` (new)
- The smallest possible hooks in the danmaku renderer and in the danmaku settings (coordinate
  through the integrator if another agent is editing those files at the same time)

## What to build
- Find out, from the site's current player code and anonymous read-only requests, where the mask
  for a video part is published and in what format, which videos have one, and at what frame rate.
  Write what you verified into `docs/api/danmaku-mask.md`.
- A decoder that turns the mask data into per-frame shapes or bitmaps, loads lazily around the
  playhead, and never blocks playback. A broken or missing mask simply means no masking.
- Apply the mask to the danmaku layer in step with playback, including after seeks, speed changes
  and pause. Subtitles and the control bar are not masked.
- The setting, on by default, in the danmaku settings and in the player's danmaku submenu.
- It must stay smooth on an Apple TV 4K (2nd generation): measure the cost in the simulator with
  Instruments or simple timing, keep the per-frame work off the main thread, and say what you
  measured.

## Verification
- Unit tests for the decoder on a scrubbed fixture taken from a real mask file, and for the
  time-to-frame lookup (seek, speed change, end of data).
- With mocks: a mock video with a synthetic moving mask; screenshots that show danmaku clipped
  around the shape, and a UI test that toggles the setting.
- A live check behind `BILIKIT_LIVE=1` that fetches and decodes the mask of one public video that
  has one.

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

## What exists (the player is merged)
- `Features/Player/DanmakuOverlay.swift`: `DanmakuView` (a `UIView` whose `container` holds the
  danmaku layers) and `DanmakuController`, which follows the video clock (`attach(to:)`, a 0.1 s
  `tick()`, rate and status observation). Captions are a separate label created in
  `PlayerChrome.install()`, so masking the danmaku container leaves them alone.
- A mask applied as `DanmakuView.container.mask` is the smallest hook; frame-accurate updates need
  a display link of your own rather than the 0.1 s tick.
- The cid of the part being played is known in `PlaybackSession.begin(_:startAt:flash:)`, next to
  `danmaku.reload`.
- The setting: a field in `Features/Player/DanmakuSettings.swift`, an item in
  `PlayerChrome.danmakuMenu()`, a row in the 弹幕 group of `Features/Settings/SettingsScreen.swift`.
- Mock playback streams Apple's public HLS sample; a synthetic moving mask for it is yours to make.
