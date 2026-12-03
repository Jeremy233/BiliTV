# Brief: library

Build 历史记录, 稍后再看, 收藏夹, the folder page, and login. SPEC 6.7, 6.8, 6.9, 6.16 and 5.4.

## You own
- `BiliTV/BiliTV/Features/Library/` (`HistoryScreen`, `WatchLaterScreen`, `FavoritesScreen`,
  `FolderScreen(id:title:)`)
- `BiliTV/BiliTV/Features/Account/` (`LoginSheet` and what `AccountStore` needs behind its
  published interface; keep the interface in `ARCHITECTURE.md` unchanged)
- `BiliTV/BiliTV/Services/Library/`

## What to build
- History grouped by 今天, 昨天, 更早, with the type menu, "清空" behind a confirmation, device
  and position on each card, resume on select, and "从历史中移除" in the long-press menu with the
  collapse-and-fill behaviour.
- Watch later with "播放全部" (the ordered list goes to the player as a queue), the 全部 / 未看完
  filter, "清除已看完" behind a confirmation, and "移除" in the long-press menu.
- Favourites as two columns: the folder list on the left in two groups (我创建的, 我订阅的合集),
  the selected folder's content on the right with "播放全部" and the sort menu. Moving up and down
  the folder list updates the right side immediately; moving right enters the content, and moving
  left from the first column returns to the same folder. "取消收藏" in the long-press menu.
- Login as SPEC 6.16: the QR code large on a white card, the three steps, live status, automatic
  refresh when the code expires, the welcome moment, then the page underneath reloads. It must also
  work as the logged-out state's action on every page.
- The profile data `AccountStore` exposes (avatar, name, level, membership, coins, counts) for the
  sidebar and the settings account section.
- Destructive actions (clear history, clear watched, remove) are write requests: they are built and
  wired, exercised only against mocks, and listed as unverified against the real service.

## Data
History with filters and deletion, watch later operations, created and subscribed folders, folder
content with sort, account profile: `docs/api/video-library.md`, plus what `BrowseService` and
`InteractService` already provide.

## Launch options to provide
Each screen directly; logged out, loading, empty and error for each; the login sheet in each of its
states (waiting, scanned, expired, success).

## Screenshots required
History with groups and focus on a card, the clear confirmation, watch later with focus on
"播放全部", favourites with focus in the folder list and in the content, the long-press menus, each
login state, and the logged-out state of one page.
