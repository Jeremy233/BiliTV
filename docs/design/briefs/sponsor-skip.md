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
