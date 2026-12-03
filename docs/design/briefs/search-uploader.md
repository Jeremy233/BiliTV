# Brief: search-uploader

Build search and the uploader pages. SPEC 6.5 and 6.6.

## You own
- `BiliTV/BiliTV/Features/Search/`
- `BiliTV/BiliTV/Features/Uploader/`
- `BiliTV/BiliTV/Services/Search/`
- `BiliTV/BiliTV/Services/Uploader/`

## What to build
- `SearchScreen` on the system search experience (`searchable`, system suggestions, the phone
  keyboard and dictation come for free). Before typing: trending searches with rank and markers on
  the left, search history with "清除" on the right; history is kept on the device, at most 12.
- Results with the segmented control 综合, 视频, 番剧, 影视, 直播, UP 主, the sort and duration
  menus for videos, and the right card for each kind (video lockup, poster lockup, live card,
  avatar card). Each kind pages endlessly and keeps its own scroll position when the user switches
  segments. Typing is debounced.
- Selecting: a video plays, a season opens `Route.season`, a live room plays, an uploader opens
  `Route.uploader`.
- `UploaderScreen(mid:name:)`: header over the blurred banner, follow button, "直播中" button when
  live; 投稿 with the sort menu; 合集和系列; and `CollectionScreen` with "播放全部" that hands the
  ordered list to the player as a queue.
- Follow and unfollow keep `FollowStore` in sync.

## Data
Search by type, suggestions and trending: `docs/api/discovery.md`. Uploader profile, counts, videos,
collections and series: `docs/api/video-library.md`. Uploader endpoints are risk-controlled for
anonymous clients; show the error state with its code rather than an empty page when that happens.

Use the new functions (`uploaderProfile`, `spaceVideos`, `uploaderCollections`,
`collectionVideos`, `searchVideos` with `order:`, `trendingSearches`). The legacy
`uploaderVideos(mid:page:pageSize:)` sends made-up browser-fingerprint parameters to get past risk
control. Leave that function exactly as it is (the owner wants it kept), but do not call it from
new code, do not copy its approach, and never add such parameters anywhere. If a new endpoint is
refused by risk control, show the error state with its code and report it.

## Launch options to provide
Open search with a query and a chosen segment; the empty-query state; no results; error. Open an
uploader by id; open a collection.

## Screenshots required
Empty-query state, results for each segment, the sort menu open, no results, error; uploader header
with focus on the follow button, 投稿 grid, 合集和系列, a collection page.

## What exists
- Simple first versions: `Features/Search/SearchScreen.swift` and
  `Features/Uploader/UploaderScreen.swift` (which also holds `CollectionScreen`). Replace them.
- `SearchScreen` is laid out by the system (`searchable`), so it is exempt from the `ScreenScroll`
  rule: keep `.screenID("search", fullBleed: false)`.
- For the UP 主 segment BiliKit has only the older `searchUsers`. Its `UserResult` has no public
  initialiser, so return your own small model from the service and build mocks from that.
