# Brief: pgc

Build 番剧影视 and 追番追剧. SPEC 6.12 and 6.10.

## You own
- `BiliTV/BiliTV/Features/PGC/` (`PGCScreen`, `SeasonScreen(ref:)`, `BangumiFollowScreen`, the
  timetable and index pages and their private routes)
- `BiliTV/BiliTV/Services/PGC/`

## What to build
- `PGCScreen` with the six channels. Per channel: the featured area on wide key art that extends
  under the sidebar and the safe area, with automatic advance that stops while the area has focus;
  the shelves of SPEC 6.12 with their rules for when to hide; ranked posters with big numerals; the
  entries to the timetable and the index.
- The timetable page (seven days, today selected) and the index page (filter menus, sort menu,
  six-column poster grid with endless paging; changing a filter keeps focus on that filter).
- `SeasonScreen`: the cinematic layout, the text block, the primary button that reads
  "继续看 第 N 话" or "播放第 1 话" and has the default focus, the follow button and its menu, the
  expanded synopsis sheet, and the shelves for episodes, sibling seasons, extras and related
  seasons. Selecting an episode plays it through `PlayerCoordinator` with the rest of the season as
  the queue.
- Every way an episode can be unavailable (region, membership, paid, DRM, not yet released) shown
  as a disabled primary button that states the reason, and as a badge on the episode. Never work
  around a restriction.
- `BangumiFollowScreen`: 追番 / 追剧, the status menu, the poster grid with progress and the
  new-episode dot.
- Follow, unfollow and status changes are write requests: built and wired, exercised only against
  mocks, and listed as unverified against the real service.

## Data
Everything is in `docs/api/pgc.md` and the `PGC*` files in BiliKit. This machine is outside mainland
China, so with the real service many seasons are region-locked: that is expected, and the page must
look right in that case too.

## Launch options to provide
A channel directly; a season by id (playable, region-locked, membership-only); the timetable; the
index with a filter applied; the follow list; logged-out, loading, empty and error states.

## Screenshots required
Two channels with focus in the featured area and on a ranked poster, the timetable, the index with
a filter menu open, a season page in each availability case, the synopsis sheet, the episode shelf
with focus on a later episode, and the follow list.

## What exists
- Placeholders: `Features/PGC/PGCScreen.swift` (holds `PGCScreen` and `SeasonScreen`) and
  `Features/PGC/BangumiFollowScreen.swift`. Split them into files as you see fit.
- An episode is played with `player.play(.episode(epID:seasonID:title:cover:))`, with the rest of
  the season in `queue`. In your checkout `PlayerHost` shows a placeholder for episodes; the player
  brief builds the real one. Your tests check that `player` appears and closes, nothing more.
- Poster badges (score, "会员", "独家") are neutral chips; the accent is not used for them.
- Key art behind the featured area is a background modifier on the `ScreenScroll`, never a sibling
  in a stack (`ARCHITECTURE.md`, "Screens are built on ScreenScroll").
