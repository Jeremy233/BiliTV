# Danmaku mask (人像防挡)

BiliKit file: `DanmakuMask.swift`. App side: `BiliTV/BiliTV/Features/Player/DanmakuMask/`.

All checks were made on **2026-12-03**, anonymously (no cookies), GET only, one request at a time
and at least 2.5 s apart. How the site uses the mask was read from the current web player:
`s1.hdslb.com/bfs/static/player/main/core.51df44a6.js` (the store that holds the mask address) and
its chunk `widgets/npd.314.ed7e713d.js` (the code that loads, decodes and applies it).

## Where the mask of a part is published

`x/player/wbi/v2?aid=<aid>&cid=<cid>` (WBI-signed, the call `playerExtras(aid:cid:)` already makes)
carries `data.dm_mask` when the part has a mask, and no `dm_mask` key at all when it has none:

```json
"dm_mask": {"cid": 364849402, "plat": 0, "fps": 30, "time": 0,
            "mask_url": "//upos-sz-staticcos-cmask.bilivideo.com/cmaskboss/364849402_30_0.webmask?trid=…&orderid=0,1&logo=00000000"}
```

- The web player reads only `fps` and `mask_url` (`dmMask:{fps:g.fps,maskUrl:g.mask_url}`).
- `mask_url` is protocol-relative. The file name is `<cid>_<fps>_<n>.webmask`; `n` was 0 or 2.
  Its query (`trid` …) is not a signature: there is no `deadline`/`upsig`.
- The web `x/v2/dm/web/view` reply has no mask field (its proto lists `maskWalls`, a different
  feature for 番剧 text and picture walls).

### Which videos have one

| video | published | `dm_mask` |
|---|---|---|
| BV1mgkkz9EgY, BV113k6zLE5P, BV1bV1kzeEaF (日常), BV1AikzzgE7J (小剧场, portrait), all from the 热门 list | 2026-12-03 | none |
| BV1AM4y1M71p 舞蹈综合 (`364849402_30_0`) | 2021-07-05 | fps 30 |
| BV1MN4y177PB 日常 (`783037295_30_0`) | 2022-07-25 | fps 30 |
| BV1BK411L7DJ 社科·法律·心理 (`177974677_25_2`) | 2020-04-14 | fps 25 |
| BV1Ys41167aL 宅舞 (`9931722_25_2`) | 2016-09-01 | fps 25 |
| BV1es411D7sW 鬼畜调教 (`3540266_25_2`) | 2015-04-30 | fps 25 |
| BV1qm4y1r7BB 时尚潮流 (`1076555349_29_0`) | 2023-03-30 | fps 29 |

All six videos checked from the 入站必刷 list have one; none of the four videos uploaded the same
day had one yet. Masks look like something made for established videos with people in the picture,
some time after upload. 番剧 episodes and portrait videos with a mask were not checked.

## The `.webmask` file

Served by `upos-sz-staticcos-cmask.bilivideo.com` as `application/octet-stream`, with HTTP range
requests (`Range: bytes=0-15` → `206`, `Content-Range: bytes 0-15/2801994`). Requests carried the
usual `Referer: https://www.bilibili.com/` and desktop User-Agent. Sizes seen: 2.8 MB for a
116 s video, 4.65 MB for 608 s; segments 85–424 KB compressed.

All integers are big-endian.

| bytes | content |
|---|---|
| 0–3 | `MASK` |
| 4–7 | int32 version, `1` |
| 8 | int8 code, `2` (the web player gives up unless the tag is `MASK` and this byte is 2) |
| 9–11 | reserved, 0 |
| 12–15 | int32 number of index entries, N |
| 16 … 16+16N | N entries: int64 start time in ms, int64 absolute byte offset of the segment |
| then | the segments, back to back |

- One entry per 10 s of video: start times 0, 10000, 20000, …; the first offset is 16 + 16N.
- Segment *i* runs from its offset to the next entry's offset; the last one to the end of the file.
- Each segment is one **gzip** stream (`1f 8b 08 …`). Inflated, it is a run of frames:
  int32 length *L*, int64 time in ms, then *L* bytes of text.
- The text is `data:image/svg+xml;base64,` followed by base64 with a line break every 64
  characters.
- Frames are 1/fps apart (33/34 ms at 30 fps, 40 ms at 25): 300 frames per 30 fps segment. The
  first frame of a segment is at the segment's start time; the last segment ends at the last frame
  (114 933 ms in a 116 s video).

### The SVG of a frame

Every frame of both decoded files (3 449 frames of `364849402_30_0`, 250 of `177974677_25_2`) has
the same shape, potrace output:

```xml
<svg version="1.0" xmlns="http://www.w3.org/2000/svg"
 width="320.000000px" height="180.000000px" viewBox="0 0 320.000000 180.000000"
 preserveAspectRatio="xMidYMid meet">
<g transform="translate(0.000000,180.000000) scale(0.100000,-0.100000)"
fill="#000000" stroke="none">
<path d="M0 905 l0 -895 1600 0 1600 0 0 895 0 895 -1600 0 -1600 0 0 -895z m2454 531
c-4 -19 -1 -22 23 -21 … z"/>
</g>
</svg>
```

- 320×180 viewBox; path coordinates are tenths of a pixel with y pointing up (the `g` transform).
- 1 to 11 `<path>` elements per frame; their commands are only `M m l c z` (with implicit
  repetition), fill `#000000`, default (non-zero) fill rule.
- The first subpath is the whole frame; the people are holes in it. **The filled area is where
  danmaku may show**: the web player uses the SVG as a CSS mask, and its hover check treats "point
  inside a path's fill" as "danmaku visible here".
- Frames are 0.4–5 KB of SVG (median 1.6 KB).

## How the web player applies it

- It turns the mask on when the setting 防挡弹幕 (`dmask`, **on by default**) is on, the part has a
  `mask_url`, danmaku are visible and the player is not in picture in picture. It does so only in
  Chrome-like browsers other than Edge and with a working GPU.
- Loading: bytes 0–15 for the header, then the index, then the segments 22 index entries at a time
  (`Range: bytes=<offset of entry k>-<offset of entry k+22>`), starting with the group that holds the
  playhead, and again on demand when the playhead reaches a part that is not loaded.
- While a segment is not loaded the danmaku are not masked.
- Every animation frame, at most `fps` times a second, it reads the video's current time *t* and
  shows the first frame whose time lies in [*t* + 1/fps, *t* + 3/fps): one to three frames ahead,
  making up for the delay of its own rendering. The rate starts at 24, steps down when frames take
  too long and back up to `dm_mask.fps`; when frames drop badly it switches the mask off with a
  toast, 丢帧严重，已自动关闭防挡弹幕.
- The SVG goes into `-webkit-mask-image` of `.bpx-player-dm-mask-wrap`, which holds the scrolling,
  top/bottom and advanced danmaku. BAS and command danmaku, and the subtitles, are outside it and
  never masked.
- The SVG is sized to the picture's rectangle inside the player (the video aspect-fitted into the
  player); two gradients keep the letterbox bands outside the picture fully visible. If the mask's
  aspect ratio differs from the video's by more than 5 % the mask's own ratio is used.

## In BiliTV

BiliKit (`DanmakuMask.swift`): `danmakuMask(aid:cid:)` (the `dm_mask` of `x/player/wbi/v2`),
`danmakuMaskBytes(_:from:to:)` (a range request), `DanmakuMaskIndex` (header and index),
`DanmakuMaskDecoder.frames(inSegment:)` (gzip → frames → shapes), `DanmakuMaskShape.image(width:height:)`
(an 8-bit alpha bitmap, 1 where danmaku may show) and `DanmakuMaskTimeline` (which frame shows at a
moment, which segments to have ready).

The player (`Features/Player/DanmakuMask/`):

- Requests per part, only while 人像防挡 and danmaku are on: `x/player/wbi/v2` once more (the
  existing `playerExtras` decoder is another feature's file), the first 4 KB of the file (header
  and index of up to 255 segments, about 40 minutes; a longer index is fetched in a second request),
  then one range request per 10-second segment: the one playing, and the next one 4 s before it
  starts. A seek fetches the segment it lands in.
- Each display refresh takes the item's time, adds the time until the refresh is on screen
  (`targetTimestamp`) times the timebase's rate, and shows the frame covering that moment. The web
  player's extra lead of one to three frames is not copied, on the assumption that it makes up for
  the delay of its own CSS pipeline (not checked against a real video, see below).
- A frame is shown from its time until 1.5 frame durations later at most (frame times jitter by a
  millisecond or two); past that, before the first frame, and while a segment loads, nothing is
  masked.
- Frames are drawn 0.6 s of video ahead (more at higher speeds) as 480×270 alpha bitmaps, scaled
  up by Core Animation with linear filtering: the edges come out a few points soft.
- The mask covers the danmaku container only. The viewBox is fitted into the picture (the item's
  `presentationSize` aspect-fitted into the player), and the area around it stays visible.

## What it costs

Measured with BiliKit built for release on an M1 Pro, over every frame of `364849402_30_0` (3 449
frames, 336 389 path elements):

| step | where | cost |
|---|---|---|
| inflate and parse one 10 s segment (300 frames) | worker | 12–40 ms |
| draw one frame, 320×180 / 480×270 / 640×360 | worker | 0.19 / 0.27 / 0.37 ms |

A debug build parses about seven times slower (87–252 ms a segment); drawing, which is
CoreGraphics, costs the same. The 25 fps file (`177974677_25_2`) decodes the same way: 250 frames
in 17 ms, 0.24 ms a frame to draw.

In the tvOS simulator (debug build, the synthetic mask of the mock videos, 25 fps), from the debug
build's own timing during `DanmakuMaskTests`: the display link's work on the main thread (clock,
lookup, contents swap) 0.03 ms per refresh on average and 0.56 ms at most; drawing 0.22–0.25 ms per
frame and decoding 37–39 ms per segment on the worker. Reading the clock through `AVPlayerItem`'s
getters instead of the timebase's CoreMedia calls had cost 0.6 ms per refresh on average and
218 ms at worst.

An A12 is roughly 1.5–1.7 times slower on one core, so at 30 fps drawing takes about 14 ms of one
background core per second of video, and a segment 20–70 ms once every 10 s. Memory: the frames
drawn ahead (0.6 s, 130 KB each) about 2.3 MB, twice that at 2×; a decoded segment about 1.6 MB
(98 path elements a frame on average, 56 bytes each), two kept at a time.

## Fixtures and checks

- `BiliKit/Tests/BiliKitTests/Fixtures/danmaku-mask.webmask` (14.5 KB): a valid file rebuilt from
  the mask of BV1AM4y1M71p, with its frames at 30.000–30.167 s and 40.000–40.067 s under a new
  two-entry index, each segment gzipped again. Silhouettes only.
- `danmaku-mask-player-v2.json`: that part's `x/player/wbi/v2` answer, trimmed to its ids and
  `dm_mask`, with `trid` replaced by `REDACTED`.
- Live check: `BILIKIT_LIVE=1 swift test --filter DanmakuMask` (three requests: the address, the
  header and index, one segment).

## Not verified

- 番剧 and other PGC episodes, portrait videos, `plat` other than 0, the meaning of `time` and of the
  last number in the file name.
- Whether the CDN needs the Referer (it was always sent).
- The mask over a real video in the app: on 2026-12-03 the app's anonymous play URL request for
  BV1AM4y1M71p answered HTTP 412 twice, so the mask was only seen over the mock videos. How closely
  real frames line up with the picture, and whether the web player's extra lead is needed after
  all, is therefore not checked.
- The GPU cost on an Apple TV: a masked layer is rendered offscreen each frame.
