# Discovery endpoints: search, popular, zones, dynamics

Checked 2026-12-02 (Beijing time 12-03) by the `api-discovery` agent. Code:
`BiliKit/Sources/BiliKit/{Search,Popular,Zones,Dynamics}.swift`.

## How this was verified

- **Ground truth for which APIs the site calls:** the scripts of the live pages, fetched once each:
  `www.bilibili.com` (`laputa-home/assets/index-a5f8e5ab.js` and the `channel_list` config embedded
  in the HTML), `/c/douga/` (`channel/assets/index-bedd2c00.js`), `/v/popular/*`
  (`2233-monorepo/popular/static/js/index.2e6a4673.js`), the 全站音乐榜 widget
  (`seed/music/pc-rank-popular/musicPcRankPopular.umd.js`), `search.bilibili.com`
  (`laputa-search/assets/index-d63f1e00.js`), the shared header (`seed/laputa-header/bili-header.umd.js`)
  and `t.bilibili.com` (`2233-monorepo/dyn-home/static/js/index.7c955b98.js`).
- **Responses:** anonymous GET requests, one at a time, at least 2.5 s apart, with a `buvid3` cookie.
  Every anonymous endpoint below has a decoding test on a scrubbed capture
  (`BiliKit/Tests/BiliKitTests/Fixtures/`) and a live check (`*LiveTests.swift`, run with
  `BILIKIT_LIVE=1`). The dynamics endpoints need login: their fixtures are hand-built (see below).
- **Region:** `x/web-interface/zone` placed the network outside mainland China. Bilibili hides
  mainland-only PGC from such networks, so PGC search was checked with titles that are visible abroad
  (凡人修仙传, 人生一串); 进击的巨人 and 名侦探柯南 returned no result at all.

## Common rules

- Host `https://api.bilibili.com` unless noted. Envelope `{code, message, ttl, data}`;
  `pgc/web/rank/list` uses `result` instead of `data` (handled by `Envelope`).
- **`buvid3` is required for anonymous calls.** Without it `x/web-interface/region/feed/rcmd` answered
  HTTP 412 `{"code":-412,"message":"request was banned"}`, and so did the `t.bilibili.com` page. Every
  function here calls `ensureBuvid()` (`x/frontend/finger/spi`) first.
- WBI-signed: `search/type`, `search/all/v2`, `search/square` (via `getSigned`).
- Numbers sometimes arrive as strings (`pub_ts` and `update_num` in the dynamic feed, `play` in some
  search items); list items are decoded one by one, so a malformed item is dropped instead of failing
  the page (`Lenient.Item`).

## Search

| Function | Request | Fields used | Status |
|---|---|---|---|
| `searchVideos(_:order:duration:page:)` | `x/web-interface/wbi/search/type` `search_type=video`, `keyword`, `page`, `order` = `totalrank` 综合排序 / `click` 最多播放 / `pubdate` 最新发布 / `dm` 最多弹幕 / `stow` 最多收藏, `duration` = 0 全部 / 1 <10 min / 2 10–30 / 3 30–60 / 4 >60, `web_location=1430654` | `page`, `numPages`, `result[]`: `type`, `bvid`, `title` (with `<em class="keyword">`), `pic`, `author`, `mid`, `upic`, `play`, `duration` ("11:19", minutes may exceed 59), `pubdate`. 20 per page | verified |
| `searchBangumi(_:page:)` | same, `search_type=media_bangumi` | `result[]`: `season_id`, `media_id`, `title`, `cover`, `areas`, `styles`, `media_score{score,user_count}` (0/0 = not rated), `index_show` ("全12话"), `season_type_name` ("国创"), `badges[].text`. Also `eps[]`, `cv`, `staff`, `desc`, `pubtime` (not used). `result` is absent when nothing matches | verified |
| `searchFilms(_:page:)` | same, `search_type=media_ft` | as above (电影, 电视剧, 纪录片, 综艺) | verified |
| `searchLiveRooms(_:page:)` | same, `search_type=live_room`, `order=online` | `result[]`: `roomid`, `title`, `uname`, `uid`, `uface`, `user_cover` (shown), `cover` (key frame), `online`, `cate_name` (area, with `<em>`), `live_status`, `watched_show{switch,text_large}` when present. 40 per page | verified |
| existing `searchUsers(_:page:)` | same, `search_type=bili_user` | unchanged; still answers in the shape `UserSearchResult` decodes | verified |
| `searchAll(_:)` | `x/web-interface/wbi/search/all/v2` `keyword`, `page=1`, `web_location=1430654` | `numPages`, `top_tlist{video, media_bangumi, media_ft, live_room, bili_user, …}` (counts, capped at 1000), `result[]` = `{result_type, data[]}` groups. Seen: `tips`, `brand_ad`, `esports`, `activity`, `web_game`, `card`, `media_bangumi`, `media_ft`, `bili_user`, `user`, `star`, `video`. **The `video` group mixes in live rooms** (`type: "live_room"`, empty `bvid`); they become `liveRooms`. More videos: `search/type` from page 2, as the site does | verified |
| `searchSuggestions(_:)` | `x/web-interface/suggest` `term`, `highlight=0` | `data.result.tag[].value` | verified |
| `trendingSearches(limit:)` | `x/web-interface/wbi/search/square` `limit=10`, `platform=web` | `data.trending.top_list[]` (pinned, no rank) then `list[]` (rank = position): `keyword`, `show_name`, `icon` | verified |

- Suggestions: the lead `https://s.search.bilibili.com/main/suggest?term=` still answers (same `result.tag[]`
  at top level) but no page calls it any more; the header and search page call `x/web-interface/suggest`.
- Trending: `search/square` has no `word_type`; the marker is the `icon` image the site shows:
  `…/20221118/…/UF7B1wVKT2.png` 新, `…/20221213/…/lrx9rnKo24.png` 热, `…/20240304/…/0ZVm0aB2HV.png` 首发,
  `…/20251027/…/VaxAnHMq6w.gif` live. The lead `https://s.search.bilibili.com/main/hotword?limit=10`
  (used by the older `hotWords`) still answers and adds `word_type` (4 新, 5 热, 7 live, 8 none, 13 首发),
  but no page calls it any more.
- The site's 直播 tab sends `search_type=live` (rooms and streamers together); `live_room` alone is what
  `searchLiveRooms` needs and is a valid `search_type` in the site's own enum.

## Popular (`https://www.bilibili.com/v/popular/…`)

| Function | Request | Fields used | Status |
|---|---|---|---|
| `popularVideos(page:)` | `x/web-interface/popular` `ps=20`, `pn` | `list[]`: `bvid`, `title`, `pic`, `duration`, `pubdate`, `owner{mid,name,face}`, `stat.view`, `rcmd_reason{content,corner_mark}` (content "百万播放"/"12万点赞"/"" ; corner_mark 0 strong, 1 weak, not used); `no_more` | verified |
| `weeklyIssues()` | `x/web-interface/popular/series/list` | `list[]`: `number`, `subject`, `name` ("2026第401期 11.20 - 11.26"), `status`. Newest first: 400 entries, numbers 1–401, back to 2019-03-22 | verified |
| `weeklyVideos(issue:)` | `x/web-interface/popular/series/one` `number` | `list[]` archives with `rcmd_reason` as a **string**; also `config{number,subject,name,label,stime,etime}`, `reminder` (not used) | verified |
| `mustWatchVideos()` | `x/web-interface/popular/precious` `page_size=100`, `page=1` | `explain`, `list[]` (98) with `achievement`. One page: the site itself treats it as complete | verified |
| `ranking(_:)` videos | `x/web-interface/ranking/v2` `rid=<tid>`, `type=all` | `list[]` (100 archives, same fields as popular), `note` | verified |
| `ranking(_:)` 番剧 | `pgc/web/rank/list` `day=3`, `season_type=1` | `result.list[]`, `result.note` | verified |
| `ranking(_:)` other PGC | `pgc/season/rank/web/list` `day=3`, `season_type=2/3/4/5/7` | `data.list[]`, `data.note` | verified |
| `musicChartIssues()` | `x/copyright-music-publicity/toplist/all_period` `list_type=1` | `list` = object keyed by year → `[{ID, priod, publish_time}]` | verified |
| `musicChart(issueID:)` | `x/copyright-music-publicity/toplist/music_list` `list_id=<ID>` | `list[]`: `music_id`, `music_title`, `singer`, `album`, `rank`, `creation_bvid`, `creation_title`, `creation_cover`, `creation_nickname`, `creation_up`, `creation_duration`, `creation_play` (also `last_rank`, `heat`, `achievements`, `mv_*`, not used). 20 songs | verified |

- PGC ranking item: `rank`, `season_id`, `title`, `cover`, `ss_horizontal_cover`, `new_ep{index_show,cover}`,
  `desc`, `rating` ("9.4分"), `badge`, `badge_info{text}`, `stat{view,follow,series_follow,danmaku}`,
  `icon_font.text` ("15.3亿"), `url`. The page reads `t.cover || t.pic` and `t.pts || t.score`.
- **Ranking tabs.** The page builds its 21 tabs from `channel_list.popular_page_sort` and each entry's
  `tid` / `seasonType` / `route`: 全部 (0), 番剧 (season 1), 国创 (4), 纪录片 (3), 电影 (2), 电视剧 (5),
  综艺 (7), then 动画 1005, 游戏 1008, 鬼畜 1007, 音乐 1003, 舞蹈 1004, 影视 1001, 娱乐 1002, 知识 1010,
  科技数码 1012, 美食 1020, 汽车 1013, 时尚美妆 1014, 体育运动 1018, 动物 1024. **The existing
  `RankingZone.all` no longer matches**: it uses the old ids (1, 3, 129, 4, 36, 188, 234, 223, 160, 211,
  217, 119, 155, 5, 181), has 生活 (gone) and lacks the PGC tabs. `rid=1` still answers, with a different
  list (94 items) from `rid=1005`. Use `RankingTab.all`.
- 全站音乐榜: the widget also calls `toplist/detail?list_id=` (cover, share info), not needed here.

## Zones (分区)

Source: the `channel_list` config embedded in https://www.bilibili.com/ (the popular page reads the same
group from `x/kv-frontend/namespace/data`, appKey 333.1339; not called here). Order is the config's
`sort`. Labels are what the page renders through its i18n table; they equal the config's `name` except
for 1016 (config "户外潮流", page "户外").

| Name | tid | Route (`/c/<route>/`) | | Name | tid | Route |
|---|---|---|---|---|---|---|
| 动画 | 1005 | douga | | 绘画 | 1006 | painting |
| 游戏 | 1008 | game | | 人工智能 | 1011 | ai |
| 鬼畜 | 1007 | kichiku | | 家装房产 | 1015 | home |
| 音乐 | 1003 | music | | 户外 | 1016 | outdoors |
| 舞蹈 | 1004 | dance | | 健身 | 1017 | gym |
| 影视 | 1001 | cinephile | | 手工 | 1019 | handmake |
| 娱乐 | 1002 | ent | | 旅游出行 | 1022 | travel |
| 知识 | 1010 | knowledge | | 三农 | 1023 | rural |
| 科技数码 | 1012 | tech | | 亲子 | 1025 | parenting |
| 资讯 | 1009 | information | | 健康 | 1026 | health |
| 美食 | 1020 | food | | 情感 | 1027 | emotion |
| 小剧场 | 1021 | shortplay | | 生活兴趣 | 1030 | life_joy |
| 汽车 | 1013 | car | | 生活经验 | 1031 | life_experience |
| 时尚美妆 | 1014 | fashion | | 公益 | — | love → `love.bilibili.com` |
| 体育运动 | 1018 | sports | | 超高清 | — | hd → `/blackboard/era/Vp41b8bsU9Wkog3X.html` |
| 动物 | 1024 | animal | | 视频播客 | — | video_podcast → `/blackboard/era/jpyPhRRrMn3fmZ2B.html` |
| vlog | 1029 | vlog | | | | |

- Before 动画 the home list has the PGC channels 番剧 (`/anime/`), 电影, 国创, 电视剧, 综艺, 纪录片 (tid 0).
- 神秘学 (1028, `mysticism`) is in the config but not in `sort`: hidden.
- 公益, 超高清 and 视频播客 have tid 0 and link to special pages: not in `Zone.all`.
- **Sub-zones** (二级分区, tids 2001–2205, e.g. 同人动画 2037) are still in the config, but every zone has
  `config.enableSub: 0`, which makes the zone page drop them, and the feed rejects their ids
  (`from_region=2037` → `{"code":-400,"message":"请求错误"}`). There are no tags either. Videos still carry
  `tidv2` (sub-zone) and `pid_v2` (zone) in the popular lists. So `Zone` has no sub-zones.

| Function | Request | Fields used | Status |
|---|---|---|---|
| `zoneVideos(tid:page:)` | `x/web-interface/region/feed/rcmd` `display_id=<page>`, `request_cnt=15`, `from_region=<tid>`, `device=web`, `plat=30` (no WBI, needs `buvid3`) | `archives[]`: `bvid`, `title`, `cover`, `duration`, `pubdate`, `stat{view,like,danmaku}`, `author{mid,name}` (no face), `goto` ("av"), also `aid`, `cid`, `trackid`, `rec_reason`. `62013` 暂时没有更多内容了 = end (seen at page 200; the page itself stops after 500 rows of 5) | verified |

## Dynamics (动态, need login)

Every request below answers `{"code":-101,"message":"账号未登录"}` anonymously (live checks), which
confirms the paths. **The payloads are unverified**: they come from the `t.bilibili.com` script, the
shape the existing `followedVideos` decodes, and the anonymous `x/polymer/web-dynamic/v1/feed/hot` list
(real envelope, `module_author`, an image post). Check them with a logged-in session.

| Function | Request | Fields used |
|---|---|---|
| `dynamicFeed(_:offset:)` | `x/polymer/web-dynamic/v1/feed/all` `type` = `all` / `video` / `pgc` (the page also has `article`), `timezone_offset=-480`, `platform=web`, `features=itemOpusStyle`, `offset` for later pages | `has_more`, `offset`, `update_baseline`, `items[]`: `id_str`, `visible`, `modules.module_author{mid,name,face,pub_ts,pub_time,pub_action}`, `modules.module_dynamic.major` |
| `newDynamicsCount(_:since:)` | `…/feed/all/update` `type`, `update_baseline` | `update_num` (a string in the hot list) |
| `dynamicPortal()` | `…/portal` `up_list_more=1` | `up_list` = array, or `{items, has_more, offset}` with `up_list_more` (the page handles both): items `{mid, uname, face, has_update, is_reserve_recall}`; `live_users{count, group, items[]{mid, uname, face, room_id, title, jump_url, is_reserve_recall}}`; `my_info` (not used) |
| `followedUploaders(after:)` | `…/uplist` `offset`, `platform=web` | `items`, `has_more`, `offset` |

`major` (verified on the hot list): every sub-key is present and null except the one named by
`major.type`. Kinds used (from the page script; unverified):

- `MAJOR_TYPE_ARCHIVE` → `archive{bvid, title, cover, duration_text, stat{play, danmaku}}` (play is
  pre-formatted, "1.2万"). Item type `DYNAMIC_TYPE_AV`.
- `MAJOR_TYPE_PGC` → `pgc{season_id, epid, title, cover, badge.text}`; the author is the season
  (`AUTHOR_TYPE_PGC`). Item type assumed `DYNAMIC_TYPE_PGC` or `DYNAMIC_TYPE_PGC_UNION`.
- `MAJOR_TYPE_LIVE_RCMD` → `live_rcmd.content`: a JSON **string** (the page also accepts an object) with
  `live_play_info{room_id, title, cover, area_name, online, watched_show.text_large, live_status, link}`.
- `MAJOR_TYPE_LIVE` → `live{id (room), title, cover, desc_first (area), desc_second ("1.2万人看过"),
  live_state}`.
- Skipped: `MAJOR_TYPE_OPUS` / `DRAW` / `ARTICLE` / `NONE`…, `DYNAMIC_TYPE_FORWARD`, `visible: false`.

Not used: `…/live-up` (the header's "正在直播" popover, `items[]{mid, uname, face, link}`), `…/feed/nav`
(header popover), `…/feed/hot` (visitor page), `…/feed/space` (anonymously returns no items).

## Rate limiting seen

- 2026-12-02 20:55 local: HTTP 412 from `api.bilibili.com` (`region/feed/rcmd` without `buvid3`) and
  20:58 from `t.bilibili.com` (page without `buvid3`). Both hosts left alone for 10 minutes; with
  `buvid3` both answered normally afterwards. No -352/-412/-799 otherwise.
