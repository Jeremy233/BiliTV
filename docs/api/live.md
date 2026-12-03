# Bilibili live (直播) API notes

Verified 2026-12-02, anonymously (no login cookies, only the `buvid3` device cookie BiliKit already
fetches) and read-only: GET requests one at a time, at least 2 s apart, from a network outside
mainland China. Code: `BiliKit/Sources/BiliKit/Live*.swift`. Checks against the real service:
`BILIKIT_LIVE=1 swift test --filter LiveServiceTests` (see "Running the live checks").

## Ground truth

The community docs are gone, so the endpoints below were taken from what the site calls today:

- Live home `live.bilibili.com/` (Vue 3 app `fenice-next`, build 2026/11/27): `getListV2` for the
  page, `recList` for the auto-playing carousel, `getRoomPlayInfo` for previews.
- Area pages `live.bilibili.com/p/eden/area-tags?parentAreaId=…&areaId=…` (app `live-region`):
  `room/v1/area/getList?parent_id=…` and `xlive/web-interface/v1/second/getList`.
- Room page `live.bilibili.com/<room>`: the HTML embeds the server's own `getRoomPlayInfo`
  (`roomInitRes`) and `getInfoByRoom` (`roomInfoRes`) answers; the player
  (`bilibili-live-player/room-player`) calls `getRoomPlayInfo` and `getDanmuInfo` (WBI) and runs the
  danmaku socket.

All API hosts are `https://api.live.bilibili.com/` unless stated.

## Request rules

- WBI: sign what the site signs (`getRoomPlayInfo`, `getDanmuInfo`, `second/getList`) with the main
  site's WBI keys (`x/web-interface/nav`) and add the page's `web_location`: 444.7 home,
  444.253 area pages, 444.8 room page.
- Risk control: `api.live.bilibili.com` answers code -352 to some anonymous requests. Seen on
  `second/getUserRecommend` (unsigned), `second/getList` (WBI + `buvid3`, twice) and
  `getInfoByRoom` (unsigned). Each time this client stopped calling the host for 10 minutes.
- The area pages pass one more signed parameter, `w_webid`: a 24-hour token (`access_id`, an RS256
  JWT issued by Bilibili's risk control, bound to user agent, page URL and `spm_id`) that the page
  HTML embeds in `window._render_data_`. BiliKit does not fetch or send it; whether to do so is an
  open decision (see the report). The home and room pages carry no such token.
- No special CDN headers are needed (see "Stream URLs"). BiliKit still hands the player
  `Referer: https://live.bilibili.com/` and its desktop UA, as the site sends.

## Endpoints

| feature | endpoint | status (2026-12-02) |
|---|---|---|
| areas | `room/v1/Area/getList` | verified |
| home rooms | `xlive/web-interface/v1/index/getListV2` | verified, pages 1–2 |
| area rooms | `xlive/web-interface/v1/second/getList` | refused: -352 for anonymous clients |
| followed, live now | `xlive/web-ucenter/v1/xfetter/GetWebList` | -101 anonymously; room shape unverified |
| room detail | `room/v1/Room/get_info` + `live_user/v1/Master/info` | verified |
| stream URLs | `xlive/web-room/v2/index/getRoomPlayInfo` (WBI) | verified; CDN playlist, init and segment loaded |
| danmaku token | `xlive/web-room/v1/index/getDanmuInfo` (WBI) | verified |
| danmaku socket | `wss://<host>/sub` | verified, see below |
| short id → long id | `room/v1/Room/room_init` | verified, not used (`get_info` resolves short ids) |
| room detail (site) | `xlive/web-room/v1/index/getInfoByRoom` | -352 anonymously, not used |
| recommended (lead) | `xlive/web-interface/v1/second/getUserRecommend` | -352 unsigned; the site no longer calls it |
| home (lead) | `xlive/web-interface/v2/index/getAll` | not tested; the site no longer calls it |

### Areas: `room/v1/Area/getList?show_pinyin=1`

No signing. `data` is the list of 12 parent areas `{id, name, list[]}`; parent areas have no icon.
Sub-areas: `id` and `parent_id` **as strings** ("86"), `name`, `pic` (icon URL), plus `pinyin`,
`hot_status`, `lock_status`, `area_type`. The area page itself asks
`room/v1/area/getList?parent_id=<id>&platform=web` for one parent's sub-areas;
`xlive/web-interface/v1/index/getWebAreaList?source_id=2` (also verified) has the same items and
no parent icons either.

### Home rooms: `xlive/web-interface/v1/index/getListV2?platform=web&page=N`

No signing. `data`: `recommend_room_list[]` (5 featured rooms, page 1 only; the `list` repeats
them), `list[]` (15 rooms a page), `has_more` (1 = more), `banners`, `area_list` (12 parent areas,
names and links only), `my_idols {list, count, more_link}` (followed streamers who are live; empty
when logged out), `big_tv_rec_switch`. Pages 1 and 2 answered anonymously; the site's code stops
paging when a later page answers -101, so deep pages may need login.

Room fields used: `roomid`, `uid`, `uname`, `face`, `title`, `cover`, `keyframe`, `area_v2_id`,
`area_v2_name`, `area_v2_parent_id`, `area_v2_parent_name`, `online` (the 人气 number),
`watched_show.text_large` (what the card shows: "2783人看过" or "90.9万人气"), `is_ad` (ads are
skipped).

### Area rooms: `xlive/web-interface/v1/second/getList` (WBI)

Params as the area page sends them: `platform=web`, `parent_area_id`, `area_id` (0 = all
sub-areas), `sort_type` (empty = the page's default tab; the other values come from the answer's
`new_tags[].sort_type`), `page`, `vajra_business_key` (empty), `web_location=444.253`, and `w_webid`
(not sent by BiliKit, see "Request rules"). Anonymous answer: `{"code":-352}`. A -101 answer makes
the site show its login dialog.

Fields, from the site's own mapping code (no answer seen): `list[]` with `roomid`, `uid`,
`title`, `uname`, `face`, `cover`, `system_cover` (keyframe), `online`, `area_id`, `parent_id`,
`area_v2_name`, `area_v2_parent_name`, `watched_show`; `has_more` (1 = more); `new_tags[]` (sort
tabs `{id, name, sort_type}`); `banner[]`; `vajra[]`.

### Followed, live now: `xlive/web-ucenter/v1/xfetter/GetWebList?page=N&page_size=10`

Needs login. Anonymous answer: `{"code":-101,"message":"账号未登录","ttl":1}`. The room list shape
is not verified: BiliKit reads `rooms` or `list`, `room_id` or `roomid`, `cover_from_user` or
`cover`, skips entries whose `live_status` is not 1, and pages by `count`. The current site shows
the same information from `getListV2`'s `my_idols` instead.

### Room detail: `room/v1/Room/get_info?room_id=<id>`

No signing; accepts short ids (6 → `room_id` 7734200, `short_id` 6). Unknown room:
`{"code":1,"msg":"未找到该房间","data":[]}`. Fields used: `room_id`, `short_id`, `uid`,
`live_status` (0 offline, 1 live, 2 轮播 replay loop), `title`, `description` (HTML), `tags`
(comma-separated), `user_cover`, `keyframe`, `live_time` (Beijing time string,
"0000-00-00 00:00:00" when offline), `area_id`, `area_name`, `parent_area_id`, `parent_area_name`,
`attention` (followers), `online` (人气).

### Streamer: `live_user/v1/Master/info?uid=<uid>`

No signing. Fields used: `info.uname`, `info.face`, `follower_num`, `room_news.content` (公告).

### Not used

- `room/v1/Room/room_init?id=<id>`: `room_id`, `short_id`, `uid`, `live_status`, `is_locked`,
  `encrypted`, `live_time` (unix s). Unknown room: code 60004 "房间不存在".
- `xlive/web-room/v1/index/getInfoByRoom?room_id=<id>`: one call with `room_info`, `anchor_info`
  (`base_info.uname/face`, `relation_info.attention`), `watched_show`, `news_info`; -352 for
  anonymous clients.

## Stream URLs: `xlive/web-room/v2/index/getRoomPlayInfo` (WBI)

Params: `room_id` (long id), `protocol=0,1` (0 FLV, 1 HLS), `format=0,1,2` (FLV, TS, fMP4),
`codec=0,1` (AVC, HEVC; the site also asks 2 = AV1, which Apple TV can't decode), `qn` (10000 asks
for the best), `platform=web`, `ptype=8`, `dolby=5`, `panorama=1`, `web_location=444.8`.

Fields used: `room_id`, `live_status`, `is_locked`, `encrypted`, `pwd_verified`,
`playurl_info.playurl.g_qn_desc[] {qn, desc}` and `playurl_info.playurl.stream[]
{protocol_name, format[] {format_name, codec[] {codec_name, current_qn, accept_qn, base_url,
url_info[] {host, extra}}}}`. Playlist URL = `host + base_url + extra`. The `extra` query is signed,
expires after about an hour (`expires=`), and carries the client's IP (`oi=`): never log or commit
these URLs. The fMP4 format also has a `master_url` (`xlive/play-gateway/master/url`), not used.

Quality labels (`g_qn_desc`): 30000 杜比, 20000 4K, 15000 2K, 10000 原画, 400 蓝光, 250 超清,
150 高清, 80 流畅.

What an anonymous viewer gets (a popular room, asking qn 10000): `current_qn` **250 超清** in every
rendition; `accept_qn` is [10000, 250] for AVC and [250] for HEVC. So 原画 is listed but not
served without login. Renditions offered: FLV, TS and fMP4, each in AVC and HEVC ("minihevc").

BiliKit keeps HLS only and orders the renditions: highest `current_qn` first, then fMP4 HEVC, fMP4
AVC, TS AVC (HEVC in TS and FLV are dropped; AVPlayer can't play them). Every rendition lists one
URL per CDN line (`url_info`, typically 2).

CDN checks (`*.bilivideo.com`, lines `d1--ov-gotcha207` and `…207b`):

- fMP4 AVC playlist: HTTP 200 `application/vnd.apple.mpegurl` with no Referer, no Origin and no
  cookies, with a desktop UA and with an `AppleCoreMedia` UA. `#EXT-X-VERSION:7`, `#EXT-X-MAP` init
  section, 1 s segments, plus custom `#EXT-BILI-AUX` tags (players ignore unknown tags).
- The init section (path relative to the playlist, no query) is `ftyp` + `moov`, sample entry
  `avc1`; a media segment is `moof`/`mdat` fragments (48 KB). The fMP4 HEVC init section uses
  `hvc1`, the sample entry Apple's HLS rules require, plus `mp4a` audio.
- TS playlists on lines `d1--ov-gotcha105` and `…105b` timed out (20 s, no bytes) twice from this
  network. TS stays the last fallback.

Error codes: 60005 = region or copyright block (the player shows "非常抱歉，根据版权方要求，您所在的地区
无法观看本直播"; not seen in testing). `is_locked` = banned room; `encrypted` without
`pwd_verified` = password room.

## Danmaku: `xlive/web-room/v1/index/getDanmuInfo?id=<room>&type=0&web_location=444.8` (WBI)

Fields: `token` (260 characters), `host_list[] {host, port, wss_port, ws_port}` (3 entries, one
host listed twice), `max_delay`, `refresh_rate`, `group`, `business_id`. Socket URL per host:
`wss://<host>:<wss_port>/sub`; the site appends `wss://broadcastlv.chat.bilibili.com:443/sub`.
The site's player falls back to that server with an empty token when `getDanmuInfo` fails;
BiliKit does not (the stream ends with the API error instead).

### Socket protocol (verified 2026-12-02)

Handshake headers sent by BiliKit: `Origin: https://live.bilibili.com`, the desktop UA, `Cookie`
with `buvid3`.

Every packet: 16-byte big-endian header `packet length (UInt32, header included) | header length
(UInt16, 16) | protocol version (UInt16) | operation (UInt32) | sequence (UInt32)`, then the body.
Outgoing packets use version 1 and sequence 1. A WebSocket message may hold several packets, and
the site keeps an incomplete packet's bytes for the next message.

| op | direction | body |
|---|---|---|
| 7 auth | out | JSON `{"uid":0,"roomid":<long id>,"protover":3,"buvid":"<buvid3>","platform":"web","type":2,"key":"<token>"}`; uid is `DedeUserID` when logged in |
| 8 auth reply | in | `{"code":0}`; `-101` means a bad token (fetch a new one) |
| 2 heartbeat | out | right after the auth reply, then every 30 s; body ignored (the site sends the text `[object Object]`, BiliKit nothing) |
| 3 heartbeat reply | in | version 1, 4-byte big-endian popularity (人气), the same number as `POPULARITY_CHANGE` |
| 5 command | in | version 0: one JSON object; version 3: brotli holding several packets; version 2: zlib (RFC 1950) holding several packets |

With `protover` 3 every command batch came as version 3 (brotli). Zlib was not seen; the codec
handles it anyway. The site also sends `support_ack`, `queue_uuid` and `scene` in the auth packet
and then has to acknowledge some messages (op 24); BiliKit leaves those out.

Commands BiliKit turns into events:

| command | event | fields | seen |
|---|---|---|---|
| `DANMU_MSG` (may carry suffixes like `:4:0:2:2:2:0`) | `.danmaku` | `info[0][1]` mode (1 scroll, 4 bottom, 5 top), `info[0][2]` font size, `info[0][3]` colour, `info[0][15].user.base.name`, `info[1]` text, `info[2]` = `[uid, name, …]` | yes |
| `SUPER_CHAT_MESSAGE` | `.superChat` | `data.id`, `price` (yuan), `message`, `time` (seconds pinned), `uinfo.base.name/face` (what the site reads), `user_info.uname/face` (older) | no; fields from the site's code |
| `WATCHED_CHANGE` | `.viewers` | `data.num`, `data.text_large` ("16128.3万人看过") | yes |
| `LIVE` | `.liveStarted` | | no; name from the site's dispatcher |
| `PREPARING`, `CUT_OFF` | `.liveEnded` | | no; names from the site's dispatcher |
| `ROOM_CHANGE` | `.titleChanged` | `data.title` | no; field from memory |

Also seen and ignored: `LIKE_INFO_V3_UPDATE`, `LIKE_INFO_V3_CLICK`, `INTERACT_WORD_V2` (protobuf in
`data.pb`), `STOP_LIVE_ROOM_LIST`, `HOT_ROOM_NOTIFY`, `POPULARITY_CHANGE` (`data.popularity`,
`popularity_text` "132.8万人气"), `ROOM_REAL_TIME_MESSAGE_UPDATE`, `SEND_GIFT_V2`, `NOTICE_MSG`,
`LIVE_MULTI_VIEW_NEW_INFO`.

### What an anonymous connection receives

In a busy esports room (uid 0, token from an anonymous `getDanmuInfo`, `buvid3` sent):

- Sender names and uids are **not** masked: `info[2]` carries the real uid and name (0 of 639
  danmaku in the longest run had uid 0 or `*` in the name).
- No time limit was seen: connections of 40 s, 378 s and 505 s all kept receiving danmaku and
  heartbeat replies until the client closed them. Danmaku per 30 s window over the 505 s run:
  34 29 49 36 49 53 33 18 16 15 104 28 36 21 35 24 59. No `LOG_IN_NOTICE` arrived.
- A token 8 minutes old was still accepted.

## Running the live checks

`cd BiliKit && BILIKIT_LIVE=1 swift test --filter LiveServiceTests` (about 50 s, 18 HTTP requests
and one 15 s socket session). A pacing `URLProtocol` keeps requests one at a time and 2.2 s apart,
and refuses a host for 10 minutes after HTTP 412 or code -352/-412/-799. The area-list check runs
last and is marked as a known issue, because it currently ends in -352: wait 10 minutes before
calling `api.live.bilibili.com` again.
