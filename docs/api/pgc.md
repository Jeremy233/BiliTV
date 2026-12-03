# PGC (番剧影视) endpoints

BiliKit files: `PGCModels.swift`, `PGCBrowse.swift`, `PGCSeason.swift`, `PGCFollow.swift`,
`PGCPlayback.swift`. Playback glue: `BiliPlayer.prepare(epID:selection:)` in BiliPlayback.

All checks were made on **2026-12-02**, anonymously (no cookies), GET only, one request at a time
and at least 2.5 s apart, from a machine **outside mainland China**. Which API each page calls was
read from the live pages' own scripts (channel pages, `bangumi/play/ss…`, `anime/index/`,
`space.bilibili.com/…/bangumi`, the player core). Host is `https://api.bilibili.com/` throughout.

Status legend:
- **verified**: called live, shape decoded by a test on a scrubbed fixture, live check passes.
- **site code**: path, parameters and field names read from the site's current scripts; not
  called with data (needs login), or a write endpoint (never called).

Live checks: `BILIKIT_LIVE=1 swift test --filter PGCLiveTests` (BiliKit) and
`BILIKIT_LIVE=1 swift test --filter PGCPrepareLiveTests` (BiliPlayback). They assume an
overseas network: from mainland China the region-lock checks would fail.

## Channels

`season_type`: 1 番剧, 4 国创, 2 电影, 5 电视剧, 3 纪录片, 7 综艺 (`PGCChannel`).

### Banners: `pgc/page/web/v3` and `pgc/page/web/v2` — verified

| channel | request |
|---|---|
| 番剧, 国创 | `pgc/page/web/v3?name=anime\|guochuang&abtest_key=ogv_channel_page_26_9&abtest_result=1` |
| 电影, 电视剧, 纪录片, 综艺 | `pgc/page/web/v2?name=movie\|tv\|documentary\|variety` |

- The abtest pair is what the site sends for 番剧/国创. Without it the v3 page has no banner
  module (checked). If banners disappear, look for a new key in the channel page script.
- `pgc/page/web/v3?name=movie` (and tv, documentary, variety) answers `modules: []`: those
  channels are still on the v2 page app.
- `data.modules[]`: `style`, `items[]`. Only `style` `web_banner_v4` / `web_banner_v2` is used.
  - v4 item: `title`, `play_title` (tagline), `cover` (16:9, 1600×900), `big_cover` (3:1
    2700×900, unused), `title_logo`, `season_id`, `link`.
  - v2 item: `title`, `sub_title` (tagline), `cover` (about 4:1, 4028×988), `link`
    (`…/bangumi/play/ss…` or `…/ep…`, or a web activity page), `item_id` (operation id).
  - Banners whose link is a web page (activities) are skipped: the TV app can't open them.
- The other modules (rank, hot, feed, timeline, …) are not used; the dedicated endpoints below
  serve those rows.
- Leads not used: `pgc/operation/api/slideshow` (no current page calls it; not called).

### Hot ranking: `pgc/season/rank/web/list` — verified

`pgc/season/rank/web/list?season_type=<1…7>&day=3` → `data.list[]` (100 items):
`season_id`, `title`, `cover`, `ss_horizontal_cover`, `badge`, `badge_info{text,bg_color}`,
`new_ep{index_show}`, `rating` ("9.4分"), `rank`, `stat{view,follow,danmaku,series_follow}`,
`icon_font{text}` (formatted plays, "15.3亿").

Called for season types 1 and 2 (fixture) and 1 and 5 (live check).
`pgc/web/rank/list?season_type=1&day=3` returns the same list under `result` (checked for
type 1); not used.

### Recommended feed — verified

| channel | request |
|---|---|
| 番剧, 国创 | `pgc/page/web/v3/feed?name=anime\|guochuang&coursor=<n>` |
| others | `pgc/page/web/feed?name=movie\|tv\|documentary\|variety&coursor=<n>&new_cursor_status=true` |

(`coursor` is the site's spelling.) `data`: `coursor` (next cursor), `has_next` (bool), `items[]`.
- v3: `items[].sub_items[]`, each `card_style` `v_card` (a season) or `rank` (a nested
  ranking card, skipped). Cursor 0 returns the same 28 cards as the page's feed module.
- v2: `items[]` are the cards directly.
- Card fields: `season_id`, `episode_id`, `season_type`, `title`, `sub_title`, `cover`
  (vertical), `hover{img (16:9), text[] (tags)}`, `rating` ("9.4"), `stat{view}`. There is no
  episode-state field: the last hover tag starting with 更新至 / 全 is used.
- Checked: anime (v3) and movie (v2). tv, documentary and variety use the same endpoint per the
  v2 page script; not called.

## Timetable: `pgc/web/timeline` — verified

`pgc/web/timeline?types=1|4&before=6&after=6` → `result[]` (13 days):
`date` ("12-3"), `date_ts` (Beijing midnight), `day_of_week` (1 = Monday), `is_today`,
`episodes[]`: `season_id`, `episode_id` (0 for a delayed entry), `title`, `pub_index`
("第22话"), `pub_time` ("17:00"), `pub_ts`, `published` (0/1), `cover`, `ep_cover`, `delay`,
`delay_index` ("第1282话"), `delay_reason` ("数码修复，本周停更").

Checked for types 1 and 4. From outside mainland China the lists are short (region-filtered).

## Index — verified

`pgc/season/index/condition?season_type=<t>&type=1` → `data.filter[]{field, name,
values[]{keyword, name}}`, `data.order[]{field, name, sort}` (`sort` "0,1" = both directions,
"0" = descending only). The site sends `type=1`; `type=0` answers different labels and lacks
the 开播时间 order.

Orders for 番剧: 3 追番人数, 0 更新时间, 4 最高评分, 2 播放数量, 5 开播时间. Other channels differ
(e.g. 电影 has 6 上映时间), so the UI should use the orders returned for its channel.

`pgc/season/index/result?season_type=<t>&st=<t>&type=1&order=<field>&sort=0|1&page=<n>&pagesize=20[&<filter field>=<keyword>…]`
→ `data{has_next (0/1), num, size, total, list[]}`; item: `season_id`, `season_type`,
`title`, `subTitle`, `cover`, `badge`, `badge_info`, `index_show`, `score`, `order` (the sort
metric, "553.9万追番"), `first_ep{ep_id}`. Leaving a filter out gives the same result as sending
its "-1" default (checked).

## Season detail — verified

`pgc/view/web/season?season_id=<id>` or `?ep_id=<id>` → `result`. Fields used:
`season_id`, `media_id`, `type` (season_type), `title`, `jp_title`, `cover`, `bkg_cover`,
`evaluate`, `rating{score,count}` (absent while unrated), `stat{views, danmakus, favorites
(追番 count), coins, likes, reply, share, follow_text}`, `publish{is_finish, is_started,
pub_time_show}`, `new_ep{desc}`, `areas[]{name}`, `styles[]` (strings), `staff`, `actors`,
`status`, `rights{is_preview}`, `payment{price, tip}`, `user_status{login, follow,
follow_status, pay, progress{last_ep_id, last_time}}`,
`episodes[]` and `section[]{id, title, episodes[]}`, `seasons[]` (siblings: `season_id`,
`season_title`, `season_type`, `cover`, `horizontal_cover_169`, `horizontal_cover_1610`,
`badge_info`, `new_ep{index_show}`, `icon_font{text}`).

Episode: `ep_id`/`id`, `aid`, `bvid`, `cid`, `title`, `long_title`, `show_title`, `cover`,
`duration` (ms), `badge`, `badge_info`, `status`, `rights{area_limit}` (1 = region-locked
here), `pub_time`, `skip{op{start,end}, ed{start,end}}` (seconds; 0/0 = not marked).

Checked with ss28621 (region-locked here, has skip marks), ss45189 (大会员 documentary with
sections and siblings), ss261320 (announced film: `publish.is_started` 0, no episodes, a PV
section), ss218526 (¥6 film, `status` 8, `payment.price` "6.0") and by `ep_id=8379987`.

Notes:
- Region-locked seasons still answer normally; their episodes have `rights.area_limit` 1 and
  `badge_info.text` 受限 (while `badge` keeps 会员 / 付费).
- `user_status.progress` is only sent to logged-in users: unverified.
- The season page itself now server-renders `pgc/view/web/simple/season` (no episodes); its
  script also references `pgc/view/web/ep/list`, `ep/page` and this full view. The full view is
  used here because one request carries everything.

`pgc/review/user?media_id=<id>` → `result.media.season_id` (verified; used by
`pgcSeason(mediaID:)`, two requests).

`pgc/season/web/related/recommend?season_id=<id>` → `data.season[]`: `season_id`,
`season_type`, `title`, `subtitle`, `cover`, `badge`, `badge_info`, `new_ep{index_show}`,
`icon_font{text}` (verified). `data.relates[]` was empty and is not used.

## Follow list and follow actions — site code

`x/space/bangumi/follow/list?vmid=<mid>&type=1|2&follow_status=0|1|2|3&pn=<n>&ps=24&playform=web`
(type 1 追番, 2 追剧; status 0 all, 1 想看, 2 在看, 3 看过) → `data{list[], total}`; item fields
read by the space site: `season_id`, `season_type`, `season_type_name`, `title`,
`translated_title`, `summary`, `cover`, `badge_info{text,bg_color}`, `new_ep{index_show}`,
`follow_status`, `progress`, `areas`, `both_follow`.
- Anonymous call for an official account's list: `53013 用户隐私设置未公开` (verified, fixture).
- A filled list was never seen: the decoding test uses a hand-built payload.

Writes (POST form with `csrf` = `bili_jct`, never called):
- `pgc/web/follow/add`, `pgc/web/follow/del`: `season_id`.
- `pgc/web/follow/status/update`: `season_id`, `status` (1 想看, 2 在看, 3 看过).

## Playback

### `pgc/player/web/playurl` (v1) — verified

`pgc/player/web/playurl?ep_id=<id>&qn=127&fnval=4048&fnver=0&fourk=1&from_client=BROWSER&drm_tech_type=2`
(no WBI; Referer `https://www.bilibili.com`). This is `fetchPGCPlayURL(epID:)`;
`pgcPlayURL(episodeID:)` sends the same request and checks the answer.

Answers seen:

| case | answer |
|---|---|
| free (ep8379987, a trailer) | code 0, `result` with `dash`, `is_preview` 0, `status` 2, `is_drm` false; ≤480P (qn 32) when logged out |
| 大会员 (ep7374594) | code 0, `is_preview` 1, `status` 13, `error_code` 6002105, `type` "MP4", 6-minute preview in `durl`/`durls`, no `dash` |
| region-locked (ep285987) | code `6002003` "抱歉您所在地区不可观看！" (older docs say -10403) |
| not out yet (timetable ep6645877) | code `-404` "啥都木有", same as a missing episode |

Fields used for the check: `is_preview`, `is_drm`, `status`. `PGCPlaybackError` mapping:
`6002003` → regionLocked; `-10403` → by message (地区 → regionLocked, 会员 →
membershipRequired); `is_drm` true → drmProtected; `is_preview` 1 → membershipRequired when
`status` is 6, 7 or 13, otherwise paymentRequired. `-404` and other codes stay `BiliError`.
Not seen live (no such episode reachable from here): a paid preview, a DRM answer, `-10403`;
covered by tests on hand-built answers.

Episode `status`: 2 free; 6, 7, 13 are what the web player treats as 大会员 content (its
account-thaw check); 8 was seen on a ¥6 film. Other values are treated as paid (unverified).

"Not yet published" can't come from the playurl (it says -404): `PGCSeason.unavailableReason`
gives it from `publish.is_started`, and timetable entries carry `isPublished`.

The site's player calls `pgc/player/web/v2/playurl` (streams under `result.video_info`; the
overseas server-rendered answer for ep285987 was code 0 with `play_check.play_detail`
"PLAY_NONE" and a `plugins[{name:"AreaLimitPanel"}]` entry). Not used.

`BiliPlayer.prepare(epID:)` = this playurl, then `pgc/view/web/season?ep_id=` for the title,
aid and cid, then BTRCore. Live check: ep8379987 prepared to an HLS master (BTR pass-through).

### Progress: `x/click-interface/web/heartbeat` — site code, never called

POST form: `aid`, `cid`, `epid`, `sid`, `type` 4 (剧集), `sub_type` (season_type), `dt` 2,
`play_type` 0, `played_time` (seconds), `csrf`. The web player additionally WBI-signs copies of
the numbers as `w_*` query parameters; they are not sent.

## Fixtures

`BiliKit/Tests/BiliKitTests/Fixtures/pgc-*.json`: real answers from 2026-12-02, lists trimmed,
signed media URLs (which also carry the client IP as `oi=`) replaced by placeholders
(`upos-sz-example.bilivideo.com`, `deadline=0`, `upsig=REDACTED`), the uploader block of season
answers replaced by a fake one, tracking fields dropped. No answer contained account data (all
were anonymous).
