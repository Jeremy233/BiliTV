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
