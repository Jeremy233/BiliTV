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
`docs/api/live.md` and the `Live*` files in BiliKit. Anonymous viewers may get lower qualities and
masked names in danmaku: show what the service gives.

## Launch options to provide
The live home; an area; a room by id; a room with the controls visible; the offline state; logged
out; loading and error.

## Screenshots required
Live home with focus on a card, an area page, a room playing with danmaku, the controls visible,
the quality menu open, the channel-surfing banner, and the offline state.
