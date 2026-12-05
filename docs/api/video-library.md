# Video detail, comments, uploader space and library endpoints

Network layer for the video page, the player extras, comments, the uploader space and the personal
library (`BiliKit/Sources/BiliKit/{VideoDetail,PlayerExtras,Comments,Space,Library,Account}.swift`).

How this was established, 2026-12-03:

- **Which APIs the site calls**: read from the current web bundles (video page `video.1c844672….js`,
  player `core.9a572421.js`, comments `bili-comments.js`, AI assistant `video-assistant.umd.js`,
  space `fresh-space/index-1a3d92b0.js`, history `history-record/index-d270e984.js`, watch later
  `watchlater/…/374.afee6aad.js`, home `laputa-home/index-e53f4e03.js`, header `bili-header.umd.js`).
- **Live checks**: anonymous GET requests only, one at a time and at least 2.5 s apart, first with
  curl, then from `BiliClient` in `VideoLibraryLiveTests` (`BILIKIT_LIVE=1`). No request carried an
  account cookie. No write endpoint was ever called.
- Final live run (`BILIKIT_LIVE=1 swift test --filter VideoLibraryLiveTests`, 2026-12-03): 8 of 8
  tests passed, 26 requests, every answer code 0 except the six expected -101 of the login-only reads.
- "Verified" below means: the endpoint answered as described to an anonymous client on 2026-12-03.
  "Unverified" means the shape comes from the site's own code or the archived community docs and was
  never seen in a real answer.

All hosts are `https://api.bilibili.com/` unless stated. WBI = signed with `w_rid`/`wts`
(`getSigned`). Anonymous `nav` returned the WBI keys `7cd0849…077c` / `4932caf…ac45` (the same keys
as the documented test vector) and every signed request below was accepted with them.

## Video detail

| endpoint | params | used fields | status |
|---|---|---|---|
| `GET x/web-interface/wbi/view/detail` (WBI) | `bvid`, `platform=web`, `need_view=1` | `View`: `bvid aid cid title pic desc pubdate duration copyright owner{mid name face} stat{view danmaku reply favorite coin share like} pages[]{cid page part duration dimension{width height rotate}} staff[]{mid title name face follower} rights{no_reprint is_stein_gate} honor_reply.honor[]{type desc} argue_info.argue_msg ugc_season{id mid title cover intro ep_count sections[]{id title episodes[]{id aid cid bvid title arc{pic duration pubdate stat.view}}}}`; `Card{follower following}`; `Tags[]{tag_id tag_name tag_type jump_url}`; `Related[]{bvid title pic duration pubdate owner stat.view is_ogv}` | verified (3 videos) |

- One request gives the page: view data, uploader card, tags (`tag_type` `bgm` / `topic` /
  `old_channel`), 40 related videos and the whole 合集 with every episode.
- `copyright`: 1 自制, 2 转载 (docs); a 联合投稿 answered 3. The site shows "未经作者授权，禁止转载" when
  `rights.no_reprint == 1`.
- Honour `type` as the site maps it: 1 入站必刷, 2 每周必看, 3 全站排行榜; 7 (热门收录) was also seen.
- `rights.is_stein_gate == 1` marks a 互动视频.
- Not used: `x/web-interface/archive/related` and `x/tag/archive/tags` (the leads). `view/detail`
  already has both lists; the site refreshes tags with `x/web-interface/view/detail/tag?aid&cid`.

## Player extras

| endpoint | params | used fields | status |
|---|---|---|---|
| `GET x/player/wbi/v2` (WBI) | `aid`, `cid` | `view_points[]{type from to content imgUrl}` (type 1 高能, 2 章节, 3 片头片尾, 4 AI打点), `subtitle.subtitles[]{lan lan_doc subtitle_url type}`, `need_login_subtitle`, `last_play_time` (**ms**), `last_play_cid`, `interaction{graph_version}` (only for 互动视频) | verified (5 videos) |
| `GET x/player/online/total` | `bvid`, `cid` | `total` (string: "6", "1000+"), `show_switch.total` | verified |
| `GET x/web-interface/view/conclusion/get` (WBI) | `bvid`, `cid`, `up_mid` | `data.code` (0 has summary, 1 none, -1 unsupported), `model_result{summary outline[]{title timestamp part_outline[]{timestamp content}}}` | answers -101 anonymously (verified); shape unverified |

- Anonymous `player/wbi/v2` answers had empty `view_points` for all five videos tried (two of them
  long knowledge-style videos), so chapters were never seen in a real answer; the decoder follows the
  web player's parser (`viewPoints`, the type table above). One video answered
  `need_login_subtitle: true` with an empty track list: subtitles exist but are listed only after login.
- The answer also contains `ip_info` (the caller's IP and city). It is never decoded or stored.
- **High-energy curve**: `https://bvc.bilivideo.com/pbp/data?cid=…` (with and without `r=web`) answers
  HTTP 404, and the current player bundle no longer references it. Not implemented. The web player's
  高能 markers are the type-1 view points, exposed as `PlayerExtras.highlights`.
- The site asks `x/web-interface/view/conclusion/judge?bvid&cid&up_mid` before loading the summary;
  not used.

## Comments

| endpoint | params | used fields | status |
|---|---|---|---|
| `GET x/v2/reply/wbi/main` (WBI) | `oid`=aid, `type=1`, `mode` (3 最热, 2 最新), `pagination_str={"offset":"<next_offset>"}` (`""` first), `plat=1`, `web_location=1315875` | `cursor{is_end all_count pagination_reply.next_offset}`, `replies[]`, `top_replies[]` (pinned), `upper.mid` | verified anonymously |
| `GET x/v2/reply/reply` | `oid`, `type=1`, `root`, `ps`, `pn` | `page{num size count}`, `replies[]`, `root`, `upper.mid` | verified (curl with the site's cookies; `BiliClient` after `ensureBuvid`); -352 once without the cookie |

Reply fields used: `rpid mid ctime like rcount member{mid uname avatar level_info.current_level}
content{message pictures[].img_src} replies[] up_action{like reply} reply_control{is_up_top
is_admin_top time_desc sub_reply_entry_text} card_label[].text_content`.

- **Logged out, `wbi/main` returns only three comments plus the pinned one, with `is_end: true` and
  no `next_offset`**, in both sort modes. Paging past that needs login (unverified).
- `up_action.like` is "UP主觉得很赞"; the site renders it from `card_label[].text_content`. Neither was
  set in any anonymous sample, so `comments-main.json` sets both on one comment by hand.
- Timestamps in text follow the site's pattern `(\d+#)?(\d+[:：]){1,2}\d\d` ("P#mm:ss" jumps to part P).
- `x/v2/reply/reply` answered code 0 to curl (which carried the `buvid3`/`b_nut` cookies the video page
  sets) and **-352 to a cookie-less `BiliClient`** (live run 1). The comment and space functions
  therefore call `ensureBuvid()` first, which fetches the anonymous device id from
  `x/frontend/finger/spi` once per client; the next live run answered 0. Other agents were running
  their own live checks from the same machine during run 1, so the combined request rate may have
  contributed as well.

## Uploader space

| endpoint | params | used fields | status |
|---|---|---|---|
| `GET x/web-interface/card` | `mid`, `photo=true` | `card{mid name face sign level_info.current_level Official.title official_verify.desc vip.label.text attention}`, `space{l_img s_img}` (banner), `following`, `archive_count`, `follower`, `like_num` | verified |
| `GET https://api.live.bilibili.com/room/v1/Room/getRoomInfoOld` | `mid` | `roomStatus` (1 has a room), `liveStatus` (1 live), `roomid`, `title`, `cover` | verified |
| `GET x/v2/medialist/resource/list` | `mobi_app=web`, `type=1`, `biz_id`=mid, `ps=20`, `desc=true`, `sort_field` (1 最新发布, 2 最多播放, 3 最多收藏), `tid=0`, `otype=2`, `with_current=false`, `direction=false`; next page: `oid`=last item's `id` | `media_list[]{id bv_id title cover duration pubtime type upper{mid name face} cnt_info.play}`, `has_more`, `total_count` | verified (all three orders; page 2 by `oid`) |
| `GET x/polymer/web-space/seasons_series_list` | `mid`, `page_num`, `page_size` | `items_lists{page{page_num page_size total} seasons_list[].meta{season_id mid title name cover total description} series_list[].meta{series_id mid name cover total description}}` | verified |
| `GET x/polymer/web-space/seasons_archives_list` | `mid`, `season_id`, `sort_reverse=false`, `page_num`, `page_size` | `archives[]{bvid title pic duration pubdate stat.view}`, `page{page_num page_size total}` | verified |
| `GET x/series/archives` | `mid`, `series_id`, `only_normal=true`, `sort=desc`, `pn`, `ps` | `archives[]` (same shape), `page{num size total}` | verified |

What an anonymous client cannot get (verified 2026-12-03):

| endpoint | anonymous answer |
|---|---|
| `x/space/wbi/acc/info` (WBI, `mid`, `platform=web`, `web_location=1550101`) | **-352** 风控校验失败 |
| `x/space/wbi/arc/search` (WBI, `mid ps pn order platform web_location order_avoided`) | **-352** |
| `x/space/upstat` (total plays and likes) | code 0, `data: {}` |
| `x/relation/followings` | -101 |

- The space page sends these two WBI endpoints browser-fingerprint parameters (`dm_img_list`,
  `dm_img_str`, `dm_cover_img_str`, `dm_img_inter`, or `dm_img_switch=0`) and `w_webid`. BiliKit does
  not fabricate fingerprints, so it builds the space from the endpoints in the first table instead:
  the card has name, avatar, banner, signature, level, 认证, follower/following counts and total likes;
  the live room comes from the live API; the medialist is what the site's own "播放全部" page uses for
  an uploader's videos in the three sort orders. Total plays are not available anonymously.
- `x/relation/stat` (follower/following) and `x/space/navnum` (counts) also answer anonymously; the card
  already has what they would add, so they are not used.
- The newer `x/polymer/web-space/home/seasons_series` (used by the space home tab) has the same shape.
- The medialist `use_pn=true&pn=N` form answered an empty list anonymously; the `oid` cursor form works.

## Personal library (login only)

None of these could be exercised with an account. Read endpoints were called anonymously to confirm
they exist; write endpoints were never called. Shapes come from the site's code named per row.

| endpoint | params | used fields | status |
|---|---|---|---|
| `GET x/web-interface/history/cursor` | `type` (all, archive, live, article), `ps`, `max`, `view_at`, `business` | `cursor{max view_at business}`, `list[]{title cover covers[] uri history{oid epid bvid page part business dt} videos author_name author_face author_mid view_at progress duration badge show_title tag_name kid}` | -101 anonymously; shape unverified (history page) |
| `POST x/v2/history/delete` | `kid=<business>_<kid>`, `csrf` | – | never called (history page) |
| `POST x/v2/history/clear` | `business=` (empty = everything), `csrf` | – | never called (history page) |
| `GET x/v2/history/shadow` | – | `data`: `true` = recording paused | -101 anonymously |
| `POST x/v2/history/shadow/set` | `switch=true` pauses, `false` resumes, `csrf` | – | never called (history page) |
| `POST x/v2/history/toview/del` | `aid`, `csrf` | – | never called (header) |
| `POST x/v2/history/toview/clear` | `clean_type` (0 everything, 1 expired, 2 watched), `csrf` | – | never called (watch-later page) |
| `GET x/v3/fav/folder/created/list` | `up_mid`, `pn`, `ps` | `list[]{id title cover media_count attr mid upper{mid name}}`, `has_more` | anonymous: code 0, empty list for all four accounts tried; shape unverified |
| `GET x/v3/fav/folder/collected/list` | `up_mid`, `pn`, `ps`, `platform=web` | same plus `type` (11 folder, 21 合集) | anonymous: empty; shape unverified |
| `GET x/v3/fav/resource/list` | `media_id`, `pn`, `ps`, `keyword`, `order` (`mtime` 最近收藏, `view` 最多播放, `pubtime` 最近投稿), `type=0`, `tid=0`, `platform=web` | decoded by the existing `FavResourceList` | unverified (no public folder found) |
| `GET x/relation/followings` | `vmid`, `pn`, `ps`, `order=desc`, `gaia_source=main_web`, `web_location=333.1387` | `list[]{mid uname face sign official_verify.desc mtime}`, `total` | -101 anonymously; shape unverified |
| `GET x/web-interface/nav` | – | `mid uname face level_info.current_level money vipStatus vipDueDate (ms) vip_label.text wbi_img` | -101 anonymously (still carries `wbi_img`) |
| `GET x/web-interface/nav/stat` | – | `following follower dynamic_count` | -101 anonymously |
| `POST x/web-interface/feedback/dislike` and `…/dislike/cancel` | `app_id=100`, `platform=5`, `from_spmid=`, `spmid=333.1007.0.0`, `goto=av`, `id`=aid, `mid`=uploader, `track_id`, `feedback_page=1`, `reason_id` (1 内容不感兴趣, 4 不想看此UP主), `csrf` | – | never called (home page) |

- History `type` has no 番剧 value: the site lists videos, 番剧 (`business` `pgc`) and 课程 (`cheese`)
  together under `archive`. `historyEntries(.video)` / `(.bangumi)` filter that list by `business`
  and read up to five server pages to fill one page.
- History `dt` → device, as the history page groups it: 1 3 5 7 12 phone, 4 6 10 13 pad, 2 14 PC,
  11 33 TV, 8 car, anything else other.
- Favourite folder `attr` bit 0 set = private (space favlist page).
- The watch-later page now lists with `GET x/v2/history/toview/web?pn&ps&viewed&key&asc&need_split=1`;
  the existing `watchLater()` uses the older `x/v2/history/toview`, which still exists (-101 anonymously).
- The home page sends "not interested" with the feed item's `track_id`; the existing home-feed decoder
  does not keep `id` (aid) or `track_id` yet.

## Fixtures

`BiliKit/Tests/BiliKitTests/Fixtures/`. Captured answers were trimmed, then every mid, user name,
avatar, signature, comment text, video title and image path was replaced with obviously fake values
(`示例用户N`, mids from 10001, `…/bfs/fixture/…`); VIP due dates were set to 0; `ip_info`, `dm_mask`,
tracking ids and pendants were dropped. Content ids (bvid, aid, cid, rpid, season and series ids) are kept.

| fixture | source |
|---|---|
| `video-detail.json` | captured `view/detail`; one Related entry hand-marked `is_ogv` |
| `video-detail-staff.json` | captured `view/detail` of a 联合投稿 (View, Card only) |
| `player-v2.json` | captured `player/wbi/v2` of a 互动视频; `view_points`, one subtitle track and the resume point added by hand |
| `player-online.json` | captured `online/total` |
| `player-conclusion.json` | hand-written |
| `comments-main.json` | captured `reply/wbi/main` (最热); texts replaced, `up_action` and `card_label` set by hand on one comment |
| `comments-replies.json` | captured `reply/reply` |
| `space-card.json`, `space-live-room.json`, `space-medialist.json`, `space-seasons-series.json`, `space-season-archives.json`, `space-series-archives.json` | captured |
| `library-*.json`, `account-*.json` | hand-written |
