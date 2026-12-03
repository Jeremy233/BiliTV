# Brief: player

Build playback for videos and episodes, the video detail page, and settings. SPEC 6.14, 6.15, 6.17,
and the player column of 5.1.

## You own
- `BiliTV/BiliTV/Features/Player/` (the existing player, danmaku, subtitles, statistics and debug
  play code was moved here)
- `BiliTV/BiliTV/Features/VideoDetail/`
- `BiliTV/BiliTV/Features/Settings/`
- The legacy service files that playback depends on: `Services/ServiceProtocols.swift`,
  `Services/RealServices.swift`, `Services/MockServices.swift`, `Services/MockInteractService.swift`,
  `Services/MockDanmakuService.swift`, `Services/MockBrowseService.swift`. Other agents read these
  and do not edit them, so keep existing signatures working. (`Services/MockAuthService.swift`
  belongs to the library brief.)

## What to build
- `PlayerHost` for `.video` and `.episode` requests on the system player, keeping everything that
  works today: accelerated playback through the local proxy, Dolby Vision and HDR switching,
  quality and speed menus, subtitles, danmaku, the statistics overlay, progress reporting.
- Resume with the "从头播放" contextual action; title, subtitle and format tag; now-playing
  metadata so the system shows the title and artwork.
- Control-bar items as SPEC 6.14, including play mode and the sleep timer.
- Chapters through the system chapter UI when the video has them.
- The info panel as custom info tabs of the system player: 简介 (with like, coin, favourite, watch
  later, share, and the long-press triple with its ring), 选集, 相关推荐, 评论 (with time marks
  that seek, and replies), AI 总结. Tabs without data are not shown.
- Danmaku tuned for the living room with the full settings list and filters; danmaku and subtitles
  never overlap; subtitles move up while the control bar is visible.
- The end of a video: the "接下来播放" card with countdown, the queue order of SPEC 6.14, queues
  handed in through `PlayRequest` ("播放全部"), and the related row with "重播" when nothing follows.
- Episodes (`.episode` requests): play through the PGC support in BiliPlayback, skip intro and outro
  when the data exists, next episode automatically, and a clear message when an episode cannot be
  played here. Never work around a restriction.
- Errors with reason and retry; automatic step-down when a quality is unavailable.
- The video detail page (SPEC 6.15), reusing the panel's content.
- Settings (SPEC 6.17). The account section uses `AccountStore`. Settings that other features read
  (danmaku defaults, default quality, autoplay) live in one small observable settings store in your
  folder, persisted in `UserDefaults`.
- Preloading, picture in picture and now-playing metadata (SPEC 6.18). `App/PlayRequest.swift`,
  which holds `PlayerCoordinator`, is the one shared file you may edit: add
  `prewarm(_ request: PlayRequest)` and `cancelPrewarm(_ request: PlayRequest)` to the coordinator
  and change nothing else in it. The integrator connects the lockups' focus-dwell to them
  afterwards, so make them cheap to call and safe to call repeatedly.
- Renew the stream address before it expires on long videos (the first item under "下一步" in
  `TODO.md`).

## Data
Video detail with collection and related videos, player extras (chapters, people watching, the
marked highlight moments, AI summary), comments and replies, and episode playback: see
`docs/api/video-library.md`, `docs/api/pgc.md` and BiliKit. Likes, coins, favourites, follow and
watch later already exist in `InteractService`.

Facts from the API work that shape this brief:
- The old high-energy curve endpoint is gone. The player gets marked highlight moments instead
  (`PlayerExtras.highlights`); show them as the "高能" marks of SPEC 6.14 where the system player
  allows, otherwise as entries in the chapter list.
- Logged-out viewers get three comments plus the pinned one and cannot page further; say so at the
  end of the list with a "扫码登录后查看全部评论" hint.
- The AI summary needs login; hide the tab when it is unavailable.
- For episodes use `BiliPlayer.prepare(epID:season:)` when the season is already loaded, catch
  `PGCPlaybackError` and show its `message`, and report progress with `reportPGCProgress`.
- Prefer the new functions (`videoDetail`, `videoComments`, `commentReplies`, `playerExtras`,
  `watchingNow`, `aiSummary`) over the older `view` and `comments`.

## Launch options to provide
Play a given video or episode directly; open with the info panel on a given tab; jump near the end
to show the next-up card; force an error; open the detail page; open settings.

## Screenshots required
Playing with the control bar visible, danmaku on, subtitles on with the bar visible, each info tab,
the triple ring mid-way, the favourite-folder picker, the next-up card, the end state without a
next item, an episode that cannot be played, the error state, the detail page, and each settings
group.

## What exists
- `Features/Player/PlayerHost.swift` picks the player for a `PlayRequest`: `.video` opens the
  existing `PlayerScreen` (through the older `VideoPlayRequest`), `.episode` shows a placeholder for
  you to replace, and `.live` shows `LiveRoomScreen(roomID:)`, which the live brief builds: keep
  that line as it is.
- Whatever `PlayerHost` shows is identified as `player`; controls inside are `player.<control>`.
- `VideoDetailView` still presents `PlayerScreen` through its own cover. Play through
  `PlayerCoordinator` instead.
- The settings account section reads `account.details` (`AccountProfile`: avatar, level,
  membership, coins, counts) and signs out with `account.signOut()` behind a confirmation.
  `App/AccountStore.swift` is read-only.
- The live brief draws live danmaku with the renderer in `DanmakuOverlay.swift`
  (`DanmakuController`, `DanmakuView`, `DanmakuRenderer`) while you rework it. Keep a way to feed
  the renderer items that arrive in real time, without a video timeline, and describe the
  renderer's public surface in your report so the integrator can connect the two.
- 人像防挡 (SPEC 6.14) and 空降助手 (SPEC 6.20) are built later under their own briefs. Do not
  build them; say in your report where each would attach.
- `SmokeTests.testSelectOpensPlayer` and `testMenuReturnsToTheSameLockup` cover opening and closing
  the player; keep them passing, and change those two methods if an expectation has to change.
- With mocks, playback streams Apple's public HLS sample, so player tests need the network.
