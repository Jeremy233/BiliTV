# Bilibili Web API notes (BiliKit, P0)

Verified 2026-12-01.

## Source caveat (read first)

`SocialSisterYi/bilibili-API-collect` is **archived and its docs were deleted**: on 2026-01-28 the
maintainer received a lawyer's letter from Bilibili and replaced the repo with a single
`README.md` ("Deprecated", default branch `deprecated`, no `master`). The original doc URLs now 404.

What I verified against instead: the fork `rinnein/bilibili-API-collect` (`master`, last commit
`cfc5fddc`, 2026-01-22 — i.e. the last pre-takedown snapshot). Doc paths below are relative to
that fork's `docs/`. Nothing below was checked against live servers: no request was sent to
bilibili.com while writing this.

Consequences:
- Nobody maintains the docs any more. When Bilibili changes something, we find out from errors,
  not from the docs. Keep error codes / raw bodies visible in logs.
- Bilibili is clearly hostile to API documentation. Keep this a personal client: low request rate,
  no scraping, no redistribution of the API docs.

## Common request rules

- Cookie auth: `SESSDATA` (login), `bili_jct` (CSRF for POSTs), `DedeUserID`, `DedeUserID__ckMd5`, `sid`.
- `Referer: https://www.bilibili.com` and a non-empty desktop UA. Needed by the API (pgc playurl
  gives ≤1080P without Referer) **and by the CDN**: `*.bilivideo.com` / `*.mcdn.bilivideo.cn` media
  URLs return `403` if Referer is not under `.bilibili.com` or UA is empty
  (`video/videostream_url.md` "视频取流说明"). → the BTR proxy must send the same Referer/UA.
- Envelope: `{code, message, ttl, data}`; pgc uses `result` instead of `data`. `code != 0` = error.
  `-101` not logged in, `-352` risk-control, `-400` bad request, `-404` not found.
- `buvid3` cookie: search requires it (see below); not needed by the endpoints BiliKit uses in P0.

## QR login — VERIFIED (`login/login_action/QR.md`)

| step | endpoint | method |
|---|---|---|
| generate | `https://passport.bilibili.com/x/passport-login/web/qrcode/generate` | GET, no params |
| poll | `https://passport.bilibili.com/x/passport-login/web/qrcode/poll?qrcode_key=…` | GET |

- generate → `data.url` (content to put in the QR), `data.qrcode_key` (always 32 chars). QR valid 180 s.
- poll → outer `code` is 0 even when not logged in; the state is in **`data.code`**:
  `86101` not scanned · `86090` scanned, not confirmed · `86038` expired · `0` success.
- On success: cookies arrive via `Set-Cookie` on the poll response (SESSDATA, bili_jct, DedeUserID,
  DedeUserID__ckMd5, sid); `data.url` also carries them as query params (fallback);
  `data.refresh_token` is for cookie refresh (not implemented in P0); `data.timestamp` is ms.
- Old `passport.bilibili.com/qrcode/getLoginUrl` + POST `getLoginInfo` is deprecated. A TV-side
  QR flow (`passport-tv-login/qrcode/auth_code`, appkey-signed) exists; not used.

## WBI signing — VERIFIED (`misc/sign/wbi.md`)

1. `GET https://api.bilibili.com/x/web-interface/nav` → `data.wbi_img.img_url` / `sub_url`.
   Present even when logged out (`code:-101` but `data.wbi_img` still filled). Keys = file name
   without extension. Rotate **daily** → cache and refresh.
2. `mixin_key = (img_key + sub_key)` permuted by `MIXIN_KEY_ENC_TAB`, first 32 chars:
   `46,47,18,2,53,8,23,32,15,50,10,31,58,3,45,35,27,43,5,49,33,9,42,19,29,28,14,39,12,38,41,13,37,48,7,16,24,55,40,61,26,17,0,1,60,51,30,4,22,25,54,21,56,59,6,63,57,62,11,36,20,34,44,52`
3. Add `wts` = unix seconds. Strip `!'()*` from values. Sort by key. Percent-encode like
   `encodeURIComponent` (uppercase hex, space → `%20`, not `+`). `w_rid = md5(query + mixin_key)`.
4. Append `w_rid` and `wts` to the query.

Test vector (used in `WBISignerTests`):
- img `7cd084941338484aae1ad9425b84077c`, sub `4932caff0ff746eab6f01bf08b70ac45` → mixin `ea1db124af3c7062474693fa704f4ff8`
- `{foo:114, bar:514, zab:1919810}`, `wts=1702204169` → `w_rid=8f6f2b5b3d485fe1886cec6a0be8c5d4`
- Encoding example: `{foo:'one one four', bar:'五一四', baz:1919810}` → `bar=%E4%BA%94%E4%B8%80%E5%9B%9B&baz=1919810&foo=one%20one%20four`

A missing/wrong signature on a WBI endpoint returns `code:0` with `data: {"v_voucher": …}` (risk
control), not an error code. Treat a `v_voucher`-only payload as failure → invalidate keys, retry once.

## UGC playurl — VERIFIED, path differs from old (`video/videostream_url.md`)

`GET https://api.bilibili.com/x/player/wbi/playurl` (WBI-signed, Cookie SESSDATA).
The old `x/player/playurl` is marked obsolete.

Params: `bvid` or `avid`, `cid` (required), `qn`, `fnval`, `fnver=0`, `fourk`, `platform` (`pc`
default; `html5` = MP4 only, no Referer check), `gaia_source` (only needed **without** SESSDATA),
`try_look=1` (480P+ while logged out), `cur_language` (AI dub).

**qn** (ignored for DASH — DASH returns every quality the account is entitled to):
16 360P · 32 480P · 64 720P · 74 720P60 · 80 1080P · 100 AI-restored (VIP) · 112 1080P+ (VIP) ·
116 1080P60 (VIP) · **120 4K** (VIP, needs `fnval&128` + `fourk=1`) · **125 HDR** (VIP, DASH, `fnval&64`, HEVC only) ·
**126 Dolby Vision** (VIP, DASH, `fnval&512`) · 127 8K (VIP, DASH, `fnval&1024`) · 129 HDR Vivid (APP API only).

**fnval bits** (OR together):
| bit | meaning |
|---|---|
| 1 | MP4 (H.264 only; exclusive with DASH) |
| 16 | DASH |
| 64 | HDR (needs qn 125) |
| 128 | 4K (with `fourk=1`, qn 120) |
| 256 | Dolby audio (Atmos) |
| 512 | Dolby Vision |
| 1024 | 8K |
| 2048 | AV1 |
| 16384 | HDR Vivid (APP only) |

`4048 = 16|64|128|256|512|1024|2048` = "all DASH streams". FLV (`fnval=0`) is gone. BiliKit uses
`fnval=4048&fourk=1&fnver=0&qn=127`.

Codec ids (`codecid`): 7 AVC · 12 HEVC · 13 AV1. Audio ids: 30216 64K · 30232 132K · 30280 192K ·
**30250 Dolby Atmos** · **30251 Hi-Res FLAC**.

Response `data`: `quality, format, timelength (ms), accept_quality[], accept_description[],
video_codecid, support_formats[] {quality, format, new_description, display_desc, codecs[]},
last_play_time, last_play_cid, dash`.

`data.dash`: `duration (s)`, `minBufferTime`/`min_buffer_time`, `video[]`, `audio[]` (null if no
audio track), `dolby {type: 0 none|1 dolby|2 atmos, audio: [stream] | null}`,
`flac {display: bool, audio: stream} | null`.

Stream object (video & audio; every key appears in both camelCase and snake_case):
`id` (qn for video, audio id for audio), `baseUrl`/`base_url`, `backupUrl`/`backup_url` (array),
`bandwidth` (doc says bytes but values are bits/s — treat as **bps**), `mimeType`/`mime_type`,
`codecs` (`avc1.640032`, `hev1.1.6.L150.90`, `av01…`, `mp4a.40.2`, `ec-3`, `fLaC`), `width`,
`height`, `frameRate`/`frame_rate` (**string**, e.g. `"30.303"`), `sar`, `startWithSap`,
`SegmentBase {Initialization, indexRange}` / `segment_base {initialization, index_range}`
(inclusive byte ranges `"0-1159"`, `"1160-2019"`: ftyp+moov, then sidx), `codecid`.
Audio streams have `codecid: 0`, no width/height.

URLs: valid **120 min**; contain `deadline=<unix s>` (expiry) among the signed params
(`upsig`, `uparams`). Same stream has 1 base + usually 2 backup URLs, often on different hosts
(`*.mcdn.bilivideo.cn:4483` PCDN, `upos-sz-mirror*.bilivideo.com`). JSON uses `&` for `&`.
Each m4s is a single fragmented MP4 with one sidx → byte-range access is what BTR needs.

## PGC (bangumi/film) playurl — VERIFIED (`bangumi/videostream_url.md`)

`GET https://api.bilibili.com/pgc/player/web/playurl` — Cookie, Referer required for >1080P,
**no WBI**. Params: `ep_id` or `cid`, plus `avid`/`bvid`, `qn`, `fnval`, `fnver`, `fourk`,
`session`, `from_client=BROWSER`, `drm_tech_type=2`. Response root is **`result`** (not `data`);
`result` carries the same `dash` object plus `is_drm`, `vip_type`, `vip_status`, `has_paid`, `type`.
`is_drm: true` content is out of scope (non-goal).

## view (bvid → cid) — VERIFIED (`video/info.md`)

`GET https://api.bilibili.com/x/web-interface/view?bvid=…` (also `…/wbi/view`, WBI-signed).
Non-WBI path still documented; BiliKit uses it. `data.cid` = first page; `data.pages[] {cid, page,
part, duration, dimension{width,height,rotate}}`. Errors: 62002 invisible, 62004 under review,
62012 owner-only. Alternative: `x/player/pagelist?bvid=…`.

## nav (login + VIP) — VERIFIED (`login/login_info.md`)

`GET https://api.bilibili.com/x/web-interface/nav`. `data.isLogin`, `mid`, `uname`, `face`,
`vipStatus` (0/1), `vipType` (0 none, 1 monthly, 2 annual+), `vipDueDate` (ms), `vip_label`,
`wbi_img`. Logged-out: `code -101`, data partially filled.

## Not implemented in P0 — paths verified for later

| feature | endpoint | notes |
|---|---|---|
| home rcmd | `GET x/web-interface/wbi/index/top/feed/rcmd` | WBI; `fresh_type`, `ps` (≤30), `fresh_idx`, `fresh_idx_1h`, `brush`, `fetch_row`, `y_num`, `web_location=1430650`, `feed_version=V8` (`video/recommend.md`) |
| dynamic feed | `GET x/polymer/web-dynamic/v1/feed/all` | Cookie; `type` (all/video/pgc/article), `offset`, `update_baseline`, `features`; new-check: `…/feed/all/update` (`dynamic/all.md`) |
| search | `GET x/web-interface/wbi/search/all/v2`, `…/wbi/search/type` | WBI **and** `buvid3` cookie, Referer `.bilibili.com`; `keyword`, `search_type` (video, media_bangumi, media_ft, …), `page` (`search/search_request.md`) |
| history | `GET x/web-interface/history/cursor` | Cookie; `max`, `business`, `view_at`, `type`, `ps` ≤30. Old `x/v2/history` deprecated (`historytoview/history.md`) |
| danmaku | `GET x/v2/dm/web/seg.so` **or new `x/v2/dm/wbi/web/seg.so` (WBI)** | protobuf; `type=1`, `oid=cid`, `pid=avid`, `segment_index` (6-min segments). APP: `x/v2/dm/list/seg.so` (`danmaku/danmaku_proto.md`) |
| danmaku blocklist | `GET x/dm/filter/user` | Cookie (-101 without). `data.rule[]` = `{id, mid, type (0 keyword / 1 regex / 2 user midHash), filter, comment, ctime, mtime}`; `rule` is `null` when empty (verified live 2026-12). Elem field 6 `midHash` = CRC32(uid) hex |

All hosts are `https://api.bilibili.com/` unless stated.

## Differences vs. the brief

- Docs repo gone (see top); verified from a fork snapshot.
- `x/player/wbi/playurl`: as briefed. Old `x/player/playurl` obsolete.
- view has a WBI variant `x/web-interface/wbi/view`; unsigned `x/web-interface/view` still listed.
- dm: a WBI variant `x/v2/dm/wbi/web/seg.so` exists next to `x/v2/dm/web/seg.so`.
- rcmd path is `x/web-interface/wbi/index/top/feed/rcmd` (WBI).
- search paths are under `x/web-interface/wbi/search/...` and need `buvid3`.
- history path is `x/web-interface/history/cursor`.
- pgc playurl envelope uses `result`; also has a `v2` variant (`pgc/player/web/v2/playurl`, from
  memory, *not* in the snapshot — not verified).
- QR poll state is `data.code`, not outer `code`.
- `bandwidth` is documented as bytes but is bits/second in practice.
