# Brief: discover

Build 动态, 热门, 分区 and the following list. SPEC 6.2, 6.3, 6.4 and 6.11.

## You own
- `BiliTV/BiliTV/Features/Following/` (includes `FollowingListScreen`)
- `BiliTV/BiliTV/Features/Popular/`
- `BiliTV/BiliTV/Features/Zones/` (`ZonesScreen` and `ZoneScreen(id:name:)`)
- `BiliTV/BiliTV/Services/Following/`, `Services/Popular/`, `Services/Zones/`

## What to build
- `FollowingScreen`: the two avatar shelves, the segmented control 全部, 视频, 追番追剧, the
  endless grid with video items and episode-update items, a button to the following list, and the
  count of new items for the sidebar badge (expose it the way `ARCHITECTURE.md` describes for tab
  badges; if there is no hook, describe what you need in your report).
- `PopularScreen`: segments 综合热门, 每周必看 (with the issue menu), 入站必刷, 排行榜 (zone row,
  big rank numerals, poster cards for the anime and film rankings), 音乐榜 only if the API layer
  provides it. Each segment keeps its own content and scroll position.
- `ZonesScreen`: the 30 zone tiles (`Zone.all`) in five columns, each tile a name, a symbol and a
  faint tint. `ZoneScreen`: the endless grid; there are no sub-zones.
- 超高清, 视频播客 and 公益 are special pages on the site with no zone id. Look for a stable
  anonymous feed behind the 超高清 and 视频播客 pages (anonymous GET only, same rules as the API
  agents). If one exists, add the endpoint to BiliKit in a new file `ZoneSpecials.swift` with a
  decoding test and a live check, and show those two tiles first. If not, leave them out and say so.
- `FollowingListScreen`: six-column avatar grid, endless.
- Recommendation reasons, rank numerals and tags sit on the cover with a dark backing so they stay
  readable (SPEC 2).

## Data
Dynamics, popular lists, rankings and zones: `docs/api/discovery.md`. Following list:
`docs/api/video-library.md`. Dynamics need login and could not be checked against the live service
by the API agent; decode defensively and show the error state with its code if the shape differs.

## Launch options to provide
Each screen and each segment directly; logged-out state for 动态; loading, empty and error for each.

## Screenshots required
动态 (all three segments, logged out), each 热门 segment, the issue menu open, a film ranking with
posters, the zone tiles, one zone page, the following list.

## What exists
- Simple first versions of `FollowingScreen` and `PopularScreen`; placeholders for `ZonesScreen` and
  `ZoneScreen` (both in `Features/Zones/ZonesScreen.swift`) and for
  `Features/Following/FollowingListScreen.swift`.
- The shell has no hook for a sidebar badge yet. Keep the count of new items in a small
  `@Observable` in your folder that loads and refreshes itself; the integrator connects it to the
  sidebar. Say in your report how to read it.
