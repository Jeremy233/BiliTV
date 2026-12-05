# Brief: home

Build the home screen. SPEC 6.1, plus 3.4 (light), 5.2 (long-press menu) and 5.3 (states) as they
apply to home.

## You own
- `BiliTV/BiliTV/Features/Home/`
- `BiliTV/BiliTV/Services/Home/`

## What to build
- The stage "继续观看": typographic block on the left that follows the focused cover, and the deck
  of large covers on the right. Build the deck as a horizontal scroller of really focusable cards
  so the system focus engine moves between them; get the stacked look (front card full size, the
  following ones smaller, darker and peeking out to the right, the last one bleeding off screen)
  from scroll-position effects, not from a custom focus system. The text block swaps with the
  motion in SPEC 3.5. Page dots below the deck.
- Fallbacks of the stage: no resumable items, and logged out (SPEC 6.1).
- Shelves: 关注更新, 稍后再看, 正在直播 (avatars with the live ring), each hidden when it has
  nothing to show, each with its trailing card.
- 为你推荐: four-column grid with endless paging, "换一批" on the play/pause key at the top, back to
  top on the play/pause key when scrolled.
- Ambient light: the focused item drives the backdrop everywhere on the page; strength as SPEC 3.4.
- Long-press menu on every video with the home-specific extras ("从头播放" on the stage,
  "不感兴趣" in recommendations, with the collapse-and-fill behaviour).
- Selecting a video plays it through `PlayerCoordinator`; a resumable item resumes. Selecting a
  live avatar plays the room. When the player closes, progress shown on the stage is up to date.

## Data
History for the stage (unfinished videos and episodes, with device and position), followed
uploaders' latest videos, watch later, followed streamers who are live, recommendations, and the
"not interested" feedback if the API layer has it. Look in `docs/api/` and BiliKit for each; the
existing `BrowseService` and `InteractService` already cover part of it.

## Launch options to provide
A way to open home in each state: normal, loading, logged out, nothing to resume, error.

## Screenshots required
Stage with the first item, stage with the third item in front, focus on a shelf card, focus on a
live avatar, focus in the recommendation grid after scrolling, long-press menu open, and each state
above.

## What exists
- `Features/Home/HomeScreen.swift` is a simple first version (one shelf and one grid on the old
  `browse` service). Replace it.
- A live avatar plays its room with `player.play(.live(roomID:title:cover:))`.
- `SmokeTests.swift` drives the home screen: it expects the first focused item to be a `video.<bvid>`
  lockup, Select to open the player and Menu to return to the same lockup, and the long-press menu
  with `menu.watchLater` and `menu.detail`. Give the stage cards those identifiers and keep these
  tests passing; you own the home-related methods of that file if an expectation has to change.
