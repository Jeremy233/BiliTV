# 空降助手: the community segment database

空降助手 (SPEC 6.20) skips the parts of a video that viewers have marked as a sponsor read, self
promotion, intro, outro or interaction reminder. The marks come from BilibiliSponsorBlock
("小电视空降助手", https://github.com/hanydd/BilibiliSponsorBlock, GPL-3.0), the Bilibili port of
SponsorBlock. Its server is a community service run apart from Bilibili. Nothing in this file talks
to Bilibili.

Decoder and skip rules: `BiliKit/Sources/BiliKit/SponsorSkipExtras.swift`. The request is sent by
`SponsorSkipRealService` (`BiliTV/BiliTV/Services/SponsorSkip/`).

## How this was established (2026-12-03)

- **Documentation**: the project's README links its API page,
  https://github.com/hanydd/BilibiliSponsorBlock/wiki/API (in Chinese). It documents the production
  base `https://bsbsb.top/api/`, a test base `https://bsbsb.top/test/api/`, and says the API differs
  little from the original SponsorBlock API (https://wiki.sponsor.ajay.app/w/API_Docs). The
  extension's `config.json.example` names `https://bsbsb.top` as its default server.
- **Live checks**: four anonymous GET requests with curl, 5 s or more apart, no cookies and no extra
  headers, all answered over HTTPS by Cloudflare (`server: cloudflare`, `x-bsb-service-role: primary`):

| # | request | answer |
|---|---|---|
| 1 | `GET /api/skipSegments?videoID=BV1GJ411x7h7` (a famous public video) | 200, `[]` |
| 2 | `GET /api/skipSegments/d5c2?categories=[…5 categories…]` (prefix of the same video) | 200, 7 other videos, 11 segments |
| 3 | `GET /api/skipSegments/4df8?categories=[…]` (prefix of `BV1xx411c7mD`) | 200, 7 videos, 7 segments |
| 4 | `GET /api/skipSegments/d5c2bf68?categories=[…]` (a longer prefix that matches nothing) | 200, `[]` |

- A fifth request, the same as number 2 but built by `SponsorSkipAPI.url(bvid:)` and read by the
  app's decoder: `BILIKIT_LIVE=1 swift test --filter SponsorSkipLiveTests` in `BiliKit/`, passed.
  It is the one-command way to check the service again.
- Every `videoID` in answers 2 and 3 hashes (SHA-256 of the BV id as UTF-8, lowercase hex) to the
  requested prefix: checked with `shasum -a 256` for all 7 videos of answer 2.
- The scrubbed test fixture `BiliKit/Tests/BiliKitTests/Fixtures/sponsor-skip-segments.json` is
  answer 2 with the video ids, cids and segment UUIDs replaced by fake ones. Times, categories,
  action types, votes and durations are as received.

"Verified" below means seen in those answers. "Documented" means only the wiki says so.

## The request the app sends

`GET https://bsbsb.top/api/skipSegments/<prefix>?categories=["sponsor","selfpromo","intro","outro","interaction"]`

- `<prefix>`: the first 4 hex characters of SHA-256 of the BV id. The wiki recommends 4 and says the
  official extension asks this way: the server learns only a bucket shared with other videos (seven
  in each of the two buckets tried), not which video is playing. Verified.
- `categories`: a JSON array, URL-encoded. The app always asks for the five categories SPEC 6.20
  offers and keeps the ones the user picked, so every user's request for a video is the same URL and
  says nothing about their choices. Verified (answers held only categories from the list).
- No `actionTypes` (the wiki advises against setting it); the app keeps `skip` segments itself.
- No cookies, no cache, no credentials: an ephemeral `URLSession`. The system's default User-Agent
  names the app. The wiki asks clients to send `origin` and `x-ext-version`; those identify the
  browser extension, and the server answered without them. Not sent.
- Only while 空降助手 is on, at least one category is picked, and the item is a video (not an
  episode or a live room): once per part played. Nothing is sent while it is off.

## The answer

An array with one object per video in the bucket. Verified fields:

| field | type | notes |
|---|---|---|
| `videoID` | string | BV id. Keep only the playing one. |
| `segments[]` | array | |
| `segments[].segment` | `[start, end]`, numbers | seconds, floats (`[317.191, 387.537]`); `[0, 0]` for `full` |
| `segments[].cid` | string | the part (`"30828727774"`); filter by the playing part |
| `segments[].category` | string | `sponsor`, `selfpromo`, `intro`, `outro` seen; `interaction` documented |
| `segments[].actionType` | string | `skip` and `full` seen (`full`: the whole video is sponsored, a label, not skipped); `mute`, `poi`, `chapter` documented |
| `segments[].UUID` | string | 65 hex characters |
| `segments[].videoDuration` | number | the part's duration when it was marked, int or float; 0 when unknown (documented) |
| `segments[].votes` | int | `-1` seen; the server already hides rejected segments |
| `segments[].locked` | int | 0 seen |
| `segments[].description` | string | empty |

- **Empty answers are HTTP 200 with `[]`**, for a video id and for a bucket alike. The wiki says 404
  ("no data"); the app treats 404, any other status, a network failure and anything it cannot decode
  as "no segments", silently.
- **Overlaps happen**: one video in answer 2 has `selfpromo [1265.428, 1288.133]` and
  `sponsor [1270.38, 1288.465]`, and `selfpromo [1591.887, 1657.386]` with
  `sponsor [1592.241, 1657.386]`. The app skips from the first segment it reaches to the end of every
  wanted segment that overlaps or follows within a second.
- **Segments run to the end**: `1657.386` is the end of a 1657.3864 s part. Skipping there ends the
  item, and the player moves on as usual.
- **Stale marks**: the wiki gives a ±2 s tolerance between `videoDuration` and the real duration. The
  app drops a segment whose `videoDuration` is known and more than 2 s off the playing item's.
- The answer had `cache-control: no-cache`; the wiki says GET answers are cached by nginx and
  `x-skip-cache: 1` bypasses it (not used).

## Not verified

- Rate limits: none documented for reads, none met in five requests.
- The 404 answer for "no data" was never seen.
- `interaction` segments, `mute` / `poi` / `chapter` action types and a `cid`-less segment were never
  seen. The decoder ignores unknown categories and action types, and segments without a part.
- Stability: the wiki promises no versioning. The by-hash endpoint is the one the extension itself
  uses and is the same as the original SponsorBlock API's, which has kept it since 2020.

## Other endpoints

Documented on the wiki and not used: `GET skipSegments?videoID&cid` (sends the BV id itself),
`searchSegments`, `segmentInfo`, `portVideo`, `lockCategories`, user and statistics endpoints, and
every write (submitting and voting on segments). The app never submits or votes.
