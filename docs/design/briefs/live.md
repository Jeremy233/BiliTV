# Brief: live

Build 直播. SPEC 6.13.

## You own
- `BiliTV/BiliTV/Features/Live/` (`LiveScreen`, `LiveAreaScreen(parentID:areaID:name:)`,
  `LiveRoomScreen(roomID:)`)
- `BiliTV/BiliTV/Services/Live/`

## What to build
- `LiveScreen`: the shelf of followed streamers who are live (hidden when logged out or empty), the
  parent-area row, the endless recommended grid, and the live card (cover, "直播中" mark, title,
  streamer avatar and name, area, viewer count).
- `LiveAreaScreen`: sub-area row and grid.
- `LiveRoomScreen`: starts playing on entry with `AVPlayer` on the HLS stream the API layer
  returns, including any headers the CDN needs. Live streams do not go through the accelerated
  proxy. Controls that hide themselves: the streamer capsule with the follow button, title and
  viewer count, and the glass buttons for danmaku, quality and line. Switching quality or line
  keeps the room open.
- Real-time danmaku from the socket client in BiliKit, drawn with the existing danmaku renderer in
  `Features/Player/` (read it, use its public surface as it is, and do not edit it; if it cannot
  take a live feed, wrap it or draw a minimal scrolling layer in your folder and say so). Super
  chats appear as a pinned capsule for five seconds. Reconnect quietly.
- Channel surfing: with the controls hidden, up and down switch to the previous and next room of
  the list the user came from, with the glass banner naming the target. The request carries that
  list; a room opened from elsewhere has no neighbours and the keys do nothing.
- Streamer offline, room missing, or stream restricted: the explanatory state with recommendations
  from the same area.
- The screen must not sleep the display while playing, and must stop the stream and the socket when
  it closes.

## Data
`docs/api/live.md` and the `Live*` files in BiliKit.

Facts from the API work that shape this brief:
- Area room lists (`liveRooms`) are refused by risk control (-352) for logged-out clients, and it
  is not known whether a logged-in client passes. The site gets through with a page-issued
  risk-control token; replaying that token is not allowed here. So: the live home works from
  `liveRecommended` and `liveFollowed`; selecting an area tries `liveRooms` and, when refused, shows
  an explanatory state with the code ("分区列表暂时无法获取") instead of an empty grid.
- Logged-out viewers get 超清 at most even though 原画 is listed. Compare the returned quality
  with the requested one and mark higher ones "登录后可用".
- Stream URLs expire after about an hour. On a playback failure try the next line (`urls`), then
  the next variant, then fetch `livePlayInfo` again, before showing an error.
- The CDN needed no special headers in testing; do not add private header keys to AVPlayer unless a
  line refuses.
- Danmaku names are not masked for logged-out viewers and the connection has no time limit.
- Super chat, stream start and end, and title change events were never seen live; decode them
  defensively and cover them with mock data.
- `liveFollowed` needs login and its shape is unverified: show the error state with its code if it
  fails to decode, and make sure the rest of the live home still works.

## Launch options to provide
The live home; an area; a room by id; a room with the controls visible; the offline state; logged
out; loading and error.

## Screenshots required
Live home with focus on a card, an area page, a room playing with danmaku, the controls visible,
the quality menu open, the channel-surfing banner, and the offline state.

## What exists
- Placeholders for all three screens are in `Features/Live/LiveScreens.swift`.
- `LiveRoomScreen(roomID:)` is shown by `PlayerHost` inside the player cover when something calls
  `player.play(.live(roomID:title:cover:))`. There is no `Navigator` in there, its identifier is
  `player`, and its controls are `player.<control>`.
- For channel surfing, whoever opens a room puts the neighbouring rooms in the request's `queue`.
  Read them from `@Environment(PlayerCoordinator.self)` (`current?.queue`) and switch rooms inside
  the room screen's own state. Do not call `play` again to switch: that would present the cover anew.
- A live card is a `VideoLockup` whose model has `identifier: "live.<roomid>"`, `badge: "直播中"`
  and `badgeIsLive: true`; build your own card only if the lockup cannot show what SPEC asks.
- The player brief is reworking the danmaku renderer at the same time. Keep everything that touches
  it in one adapter file of yours, so the integrator can reconnect it in one place.
