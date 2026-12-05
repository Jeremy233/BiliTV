# Brief: sponsor-skip

Add 空降助手 (skipping community-marked segments). SPEC 6.20. This runs after the player is merged.

## You own
- `BiliTV/BiliTV/Features/Player/SponsorSkip/` (new)
- `BiliTV/BiliTV/Services/SponsorSkip/` (new: protocol, real client, mock)
- The smallest possible hooks in the player and in the playback section of settings (coordinate
  through the integrator if another agent is editing those files at the same time)

## What to build
- A client for the community segment database used by Bilibili skip tools (find the public,
  documented HTTP API of the BilibiliSponsorBlock project and verify it with anonymous GET requests;
  if no stable public API exists, report that and stop). It returns segments with category, start
  and end for a video and part. Network failures and empty answers are silent.
- The setting, off by default, with the disclosure text of SPEC 6.20, the handling mode and the
  category choices. Nothing is sent to the third-party service while the setting is off.
- In the player: automatic skip with the "已跳过赞助片段" notice and a five-second "撤销", or the
  "跳过" contextual button, depending on the mode. Manual seeking into a segment does not skip.
  A segment is skipped at most once per playback unless the user seeks back before it.
- Segment boundaries shown as subtle marks on the progress bar if the system player allows it
  without custom drawing; otherwise leave them out.

## Verification
- Unit tests for the decoder (scrubbed fixture from a real answer) and for the skip logic (enter a
  segment, undo, seek into the middle, seek back, overlapping segments, part switch).
- UI test with mocks: play a mock video that has a segment, see the notice, undo, and see playback
  return to the segment.
- Screenshots: the setting with its disclosure, the notice, the contextual button.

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
- `Features/Player/PlaybackSession.swift` is one session per stay in the player. `begin(_:startAt:flash:)`
  starts an item (bvid and cid are known there); `loadExtras()` loads chapters and the like after it;
  `observe(_:)` installs the 0.5 s time observer that also calls
  `chrome.refreshContextualActions(at:)`. A scrub in the system transport bar does not go through
  the session, so a manual seek shows up there only as a jump in time.
- `Features/Player/PlayerChrome.swift` owns the system player's extras: `refreshContextualActions(at:)`
  builds the contextual buttons (从头播放, 跳过片头, 跳过片尾), which is where 跳过 belongs;
  `refreshChapters()` builds the marker groups, which show in the chapter list, not on the bar.
- Settings live in `Features/Settings/SettingsStore.swift` (`SettingsStore.shared`, UserDefaults) and
  the 播放 group of `SettingsScreen.swift`.
- Toasts: `ToastCenter.shared.show(_:systemImage:)`. An undo needs a button, which the toast does
  not have: use a contextual button for 撤销.
- Mock playback streams Apple's public HLS sample (about 100 s long); `-playerSeek <s>` and
  `-playerStart <s>` position it.
