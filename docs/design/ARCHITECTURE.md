# BiliTV app architecture

How the tvOS app is put together, for whoever adds or changes a screen. It covers the app target
(`BiliTV/BiliTV/`) and its end-to-end tests (`BiliTV/BiliTVUITests/`). The network layer (BiliKit),
the playback proxy (BTRCore) and BiliPlayback are separate Swift packages and are not described here.

The app needs tvOS 26 and is built with XcodeGen: `BiliTV/project.yml` lists folders, not files, so
a new Swift file needs no project change.

## Layout

```
BiliTV/BiliTV/
  App/            the shell: app entry, sidebar, routes, launch options, shared stores
  DesignSystem/   tokens and the components every screen is built from
  Services/       AppServices and one folder per feature domain (protocol + real + mock)
  Features/       one folder per feature, holding its screens and view models
  Resources/      Info.plist, asset catalog
BiliTV/BiliTVUITests/
  Support/        BiliTVTestCase: launch, remote presses, focus assertions, screenshots
  SmokeTests.swift    the shell: focus, sidebar, player, long-press menu, gallery
  LaunchTests.swift   every tab and every -route destination opens
scripts/          sim-build.sh, sim-shot.sh, ui-test.sh
```

| Feature folder | Screens |
| --- | --- |
| `Features/Home` | `HomeScreen` |
| `Features/Following` | `FollowingScreen`, `FollowingListScreen` |
| `Features/Popular` | `PopularScreen` |
| `Features/Zones` | `ZonesScreen`, `ZoneScreen` |
| `Features/Search` | `SearchScreen` |
| `Features/PGC` | `PGCScreen`, `SeasonScreen`, `BangumiFollowScreen` |
| `Features/Live` | `LiveScreen`, `LiveAreaScreen`, `LiveRoomScreen` |
| `Features/Library` | `HistoryScreen`, `WatchLaterScreen`, `FavoritesScreen`, `FolderScreen` |
| `Features/Uploader` | `UploaderScreen`, `CollectionScreen` |
| `Features/VideoDetail` | `VideoDetailScreen` |
| `Features/Player` | `PlayerHost` and the video player behind it |
| `Features/Account` | `LoginSheet` |
| `Features/Settings` | `SettingsScreen` |
| `Features/Gallery` | `GalleryScreen`, every shared component in one place |

Their type names, initialisers and screen identifiers are the contract; change the bodies, keep the
names.

## The shell

`RootView` (`App/RootView.swift`) owns everything that is shared between screens:

- the sidebar, a `TabView` with `.tabViewStyle(.sidebarAdaptable)`;
- one `NavigationStack` per tab, all driven by the app's one `Navigator`;
- the player, presented full screen for `PlayerCoordinator.current`;
- the QR login, presented full screen for `AccountStore.isShowingLogin`;
- the toast overlay.

### Tabs

```swift
enum AppTab: String, CaseIterable, Hashable, Identifiable {
    case search, home, following, popular, zones, pgc, live
    case history, watchLater, favorites, bangumi
    case settings
    var title: String        // 搜索, 首页, 动态 …
    var systemImage: String
}
```

| Tab | Root screen | Screen identifier |
| --- | --- | --- |
| `search` | `SearchScreen()` | `screen.search` |
| `home` | `HomeScreen()` | `screen.home` |
| `following` | `FollowingScreen()` | `screen.following` |
| `popular` | `PopularScreen()` | `screen.popular` |
| `zones` | `ZonesScreen()` | `screen.zones` |
| `pgc` | `PGCScreen()` | `screen.pgc` |
| `live` | `LiveScreen()` | `screen.live` |
| `history` | `HistoryScreen()` | `screen.history` |
| `watchLater` | `WatchLaterScreen()` | `screen.watchLater` |
| `favorites` | `FavoritesScreen()` | `screen.favorites` |
| `bangumi` | `BangumiFollowScreen()` | `screen.bangumi` |
| `settings` | `SettingsScreen()` | `screen.settings` |

Root screens take no arguments and read what they need from the environment. They must not create
their own `NavigationStack`: `RootView` wraps each one in `TabRoot`, which provides the stack and
the shared destinations.

### Navigation

```swift
enum SeasonRef: Hashable, Sendable { case season(Int), episode(Int), media(Int) }

enum Route: Hashable {
    case uploader(mid: Int, name: String)                             // UploaderScreen(mid:name:)
    case videoDetail(bvid: String)                                    // VideoDetailScreen(bvid:)
    case season(SeasonRef)                                            // SeasonScreen(ref:)
    case zone(id: Int, name: String)                                  // ZoneScreen(id:name:)
    case favFolder(id: Int, title: String)                            // FolderScreen(id:title:)
    case collection(mid: Int, id: Int, title: String, isSeries: Bool) // CollectionScreen(mid:id:title:isSeries:)
    case liveArea(parentID: Int, areaID: Int, name: String)           // LiveAreaScreen(parentID:areaID:name:)
    case followingList                                                // FollowingListScreen()
}

@MainActor @Observable final class Navigator {
    var tab: AppTab                              // the tab on screen; set it to switch tabs
    var path: NavigationPath                     // the stack of the tab on screen
    func push(_ route: Route)
    func push<Value: Hashable>(_ value: Value)   // a feature's private destination type
    var top: Route? { get }                      // the route on top of that stack, if a `Route` is
}
```

There is one `Navigator` for the whole app, set in the environment at the app's root, and a push goes
onto the stack of the tab that is showing. It is at the root for a reason: an object set on a tab's
own `NavigationStack` does not reach the screens pushed onto that stack, so a pushed screen could
not push again.

Push from any screen, pushed ones included. Feature code reads the navigator as an optional, which
also keeps previews and views built outside the app working:

```swift
@Environment(Navigator.self) private var navigator: Navigator?
navigator?.push(.uploader(mid: card.ownerMID, name: card.ownerName))
```

`Route` holds the destinations that more than one feature opens. A destination only one feature
uses stays private to it: declare a `Hashable` type, register it with `navigationDestination(for:)`
on the feature's root screen, and push it with `navigator.push(value)`.

Views presented over the tabs (the player, a sheet) reach the same navigator. A push from there lands
on the tab underneath and shows once the cover closes. The player's info tabs are hosting
controllers of their own and get no navigator from the environment: `PlaybackSession` holds it, and
`openUploader(_:)` pushes the uploader's page (unless `top` already is that page) and closes the
player.

### Playback

```swift
struct PlayRequest: Identifiable, Hashable {
    enum Kind: Hashable {
        case video(bvid: String, page: Int?)
        case episode(epID: Int, seasonID: Int?)
        case live(roomID: Int)
    }
    var kind: Kind
    var title: String
    var cover: URL?
    var startPosition: Double?
    var queue: [PlayRequest]
    var sourceID: String?     // id of the lockup the player zooms out of

    static func video(_ card: VideoCard, queue: [VideoCard] = []) -> PlayRequest
    static func episode(epID: Int, seasonID: Int? = nil, title: String = "", cover: URL? = nil) -> PlayRequest
    static func live(roomID: Int, title: String = "", cover: URL? = nil) -> PlayRequest
}

@MainActor @Observable final class PlayerCoordinator {
    var current: PlayRequest?
    func open(_ request: PlayRequest)   // a video chosen in a list: plays, or pushes its detail page
    func play(_ request: PlayRequest)   // plays, whatever the setting
    func stop()
}
```

```swift
@Environment(PlayerCoordinator.self) private var player
VideoLockup(model: LockupModel(card)) { player.open(.video(card)) }
```

A video lockup in a list calls `open`: 设置 › 播放 › 选择视频后 decides whether that plays the video
or pushes its detail page (`SettingsStore.videoOpening`). `play` is for what asks to play: 播放 on
a detail page, 继续观看, 播放全部, ⏯ on a lockup, the player's own lists. The detail page loads the
video while it is open (`PlaybackProxy.preload`), and `prepare` takes what it loaded.

`RootView` presents `PlayerHost(request:)` for `current`. `PlayerHost` picks the player for the kind:

| Kind | Presented | State |
| --- | --- | --- |
| `.video` | `PlayerScreen` (the existing player) | works |
| `.episode` | a placeholder | to be built with the PGC player |
| `.live` | `LiveRoomScreen(roomID:)` | placeholder, to be built with live |

Whatever `PlayerHost` shows carries the accessibility identifier `player`, and only that: a
`.screenID` on the root of a view shown inside the player is replaced by it.

`PlayRequest.video(_:)` resumes from the card's watch progress. The old per-video request type of
the existing player is now called `VideoPlayRequest`; only `PlayerHost` builds it.

The video player is `AVPlayerViewController`; `PlayerChrome` gives it the transport bar's buttons
and the info panel's tabs. Two things it must not count on:

- tvOS closes a transport-bar menu after any choice in it, whatever the menu asks for
  (`keepsMenuPresented` too), and a menu whose contents are made as it opens
  (`UIDeferredMenuElement`) is left out or shows empty. So 更多 is a button that presents the app's
  own list over the player (`PlayerMorePanel`), where a choice goes back to the list it came from.
- AVKit keeps the `UIAction`s it was given in its toolbar's cells after the items are replaced or
  the player closes. An action holds the session weakly, or every video played stays in memory
  with its picture and its danmaku. The tabs are emptied when the player closes
  (`PanelTabController.release()`) for the same reason.

How an item starts (`PlaybackSession.begin`): the poster stays up until the system player has a
frame and is playing. AVPlayer waits long before starting Bilibili's bursty 4K streams, so once 10 s
are loaded the session starts it with `playImmediately` (the start kicker). That forced start must
not come while the TV changes its display mode for the video (Match Content:
`window.avDisplayManager.isDisplayModeSwitchInProgress`), nor before a frame is ready (3 s at most):
started then, the sound plays alone and the picture joins seconds later, past what was heard. The
session also waits for a switch under way before its own `play()`; one that starts after it is
AVKit's to handle. On the Apple TV (2026-12-10, 40-odd starts from history videos' pages) a resume
seek took 0.3–2 s and the first frame came with the sound, except once: the seek returned unfinished,
and the kicker started playback before a frame was ready. Each start writes lines like
`[Player] start +0.61 s: first frame at 0.00 s, item ready, frame ready` to the console, and in debug
builds to `Library/Caches/player-start.log` (fetch it from the Apple TV with
`xcrun devicectl device copy from --domain-type appDataContainer`). The simulator decodes fast and
switches no display mode, so a start that is late only on the TV shows only there; `-mockHLS <url>`
plays any HLS stream (one served from the Mac, for instance) with the mock data.

### Account

```swift
@MainActor @Observable final class AccountStore {
    private(set) var profile: BiliCredentials?   // nil when signed out
    private(set) var details: AccountProfile?    // avatar, level, membership, coins, counts; nil until loaded
    var isLoggedIn: Bool
    var isShowingLogin: Bool
    func refresh() async
    func requireLogin()          // presents LoginSheet
    func signOut() async
}
```

A screen that needs an account shows `LoginRequiredView()` (its button calls `requireLogin()`). An
action that fails because nobody is signed in calls `account.requireLogin()`. `LoginSheet` closes
itself once the login succeeds; observe `account.isLoggedIn` to reload.

`FollowStore` (`isFollowed(_ mid: Int) -> Bool`, `set(_:followed:)`) holds the uploaders the user
follows, for the "followed" dot on lockups.

### What is in the environment

| Value | How to read it |
| --- | --- |
| services | `@Environment(\.services) private var services` |
| account | `@Environment(AccountStore.self) private var account` |
| player | `@Environment(PlayerCoordinator.self) private var player` |
| follows | `@Environment(FollowStore.self) private var follows` |
| ambient light | `@Environment(AmbientLight.self) private var ambient` |
| navigator | `@Environment(Navigator.self) private var navigator: Navigator?` |

## Services

`AppServices` is one value with a property per service:

```swift
struct AppServices: Sendable {
    // used by the player and the shared actions
    let auth: any AuthService
    let playURL: any PlayURLService
    let proxy: any PlaybackProxy
    let browse: any BrowseService
    let danmaku: any DanmakuService
    let interact: any InteractService
    // one per feature domain
    let home: any HomeService
    let following: any FollowingService
    let popular: any PopularService
    let zones: any ZoneService
    let search: any SearchService
    let uploader: any UploaderService
    let library: any LibraryService
    let pgc: any PGCService
    let live: any LiveService
}
```

Each feature domain has one file, `Services/<Domain>/<Name>Service.swift`, with three declarations:

```swift
protocol ZoneService: Sendable {}                                  // what the screens need
struct RealZoneService: ZoneService { let client: BiliClient }     // BiliKit
struct MockZoneService: ZoneService {}                             // MockCatalog, offline
```

Whoever builds a feature adds methods to its protocol, implements them in the real service with
BiliKit, and serves `MockCatalog` data from the mock. `AppServices`, `RealServices` and
`MockServices` already construct all of them, so adding a method touches only the domain's own
file. The shared `browse` and `interact` services hold only what the player and the shared actions
(like, coin, favourite, follow, watch later, comments, the video's detail) need; lists and feeds
belong to the domain services.

Where two parts of the app ask Bilibili for the same thing at nearly the same time, BiliKit sends
one request and both get its answer (`RecentAnswers`): `x/player/wbi/v2`, read for a part's
subtitles, chapters and resume point and again for its person mask, is shared for 10 s; a video's
details, read by 首页's top area, the detail page and the player it opens, for 60 s. The key holds
the signed-in account, so a sign-in or a sign-out asks again; a failure is not kept.

### Mocks

`-useMocks` swaps every service for its mock. The mocks never talk to Bilibili and need no account.
The one thing that still uses the network is mock playback, which streams Apple's public HLS sample.

```swift
enum MockCatalog {
    static let uploaders: [Uploader]                 // mid, name, face, fans
    static let videos: [VideoCard]                   // 24 videos; the first five carry watch progress
    static func videos(_ count: Int, offset: Int = 0, tag: String = "") -> [VideoCard]
    static var history: [VideoCard]
    static let seasons: [PosterModel]                // ids 9000…
    static let liveRooms: [AvatarModel]              // ids 7000…, isLive
}
```

`videos(_:offset:tag:)` repeats the catalog with unique ids, for feeds longer than 24. Mock artwork
needs no files: `mock://cover/<n>` (16:9), `mock://poster/<n>` (2:3) and `mock://avatar/<n>` (1:1) are
drawn by `MockArt`, twelve scenes picked by `n`. `RemoteImage` understands these URLs, so mock models
go through the same views as real ones.

The mock account is signed in ("阿澄", mid 1). Add `-loggedOut` to start signed out.

A feature keeps its mock data in its own files under `Services/<Domain>/`, as an
`extension MockCatalog`; `Services/MockCatalog.swift` itself is shared and stays as it is.

`-state <loading|empty|error>` asks the mocks to simulate a state, so every state of every screen
can be opened directly (`-useMocks -tab history -state empty`). Every mock load starts with the
gate and honours `isEmpty`:

```swift
func followedVideos() async throws -> [VideoCard] {
    try await MockState.gate()        // never returns for loading, throws for error
    return MockState.isEmpty ? [] : MockCatalog.homeFollowing
}
```

## Design system

Everything visual comes from `DesignSystem/`. `-route gallery` shows all of it on one screen.

### Tokens

```swift
Theme.Metrics.screenWidth      // 1920
Theme.Metrics.safeH            // 80, side inset
Theme.Metrics.safeV            // 60, top and bottom inset
Theme.Metrics.gutter           // 40, between columns
Theme.Metrics.rowSpacing       // 72, between rows and between shelves
Theme.Metrics.headerSpacing    // 28, between a section title and its row
Theme.Metrics.coverRadius      // 16
Theme.Metrics.posterRadius     // 16
Theme.Metrics.controlBarTop    // 70, from the top of the safe area to a page's ControlBar
Theme.Metrics.columnWidth(4)   // 410; 5 → 320; 6 → 260
Theme.Palette.accent           // #FB7299
Theme.Palette.primaryText / .secondaryText / .tertiaryText / .surface / .hairline / .placeholder
Theme.Typography.heroTitle / .pageTitle / .section / .cardTitle / .meta / .button / .chip
Theme.Motion.snap / .glide / .fade             // .focus is .snap; nothing bounces
```

Text uses the roles of `Theme.Typography` and no others (SPEC 3.2). They are system text styles, so
Dynamic Type applies; only `chip`, drawn on artwork, has a fixed size.

Motion uses the curves of `Theme.Motion` (SPEC 3.5): `snap` for state changes (a caption making room
under lifted artwork, a selection moving), `glide` for movement (panels coming and going), `fade` for
one piece of content replacing another. The ambient light changes in Core Animation, with times of
its own (`AmbientField.changeDuration`). All are critically damped or eased: nothing in the app
bounces or overshoots.

Colour comes from content. The interface is dark and neutral; the accent marks watched progress, the
one primary button of a screen, and 直播中, nothing else (SPEC 3.1). There is no app-wide tint: a
global tint turns every button label pink.

### Components

| Component | Use |
| --- | --- |
| `ScreenScroll { … }` | The root of every screen in a tab. |
| `RemoteImage(url:maxPixel:onLoad:)` | Any remote artwork. Fills the frame you give it; downsamples and caches. |
| `AmbientBackdrop`, `.ambientBackground(intensity:)` | The screen background: a field of colour from the focused artwork, which follows focus once it has rested 0.6 s. |
| `ControlBar(leading:trailing:)` | The row of a page's controls under the sidebar pill (SPEC 3.6): a segmented control, or a pushed page's title, on the left; menus and actions on the right. The first item of a page that has controls. |
| `HeroBackdrop(url:size:)` | The sharp artwork of a hero area, at the top right behind the hero's text, fading into the light; a new picture fades in over the old. |
| `DriftingImage(image:drifts:scale:shift:period:)` | A picture with linear filtering and an optional slow drift that Core Animation runs. |
| `FocusTracker`, `.tracksFocus(_:in:)`, `.reportsFocus()`, `.onFocusReport(_:)` | Where focus is on a page, without reading its focus state (see "Focus, and what the system does for us"). |
| `BackCatcher(isActive:action:)` | Takes Back for a full-screen cover before a system button or menu in it dismisses the cover. |
| `VideoLockup(model:width:action:)` | A 16:9 video with title, uploader and meta. |
| `PosterLockup(model:width:action:)` | A 2:3 poster for anime, film and TV. |
| `AvatarLockup(model:size:action:)` | A round avatar; draws the live ring when `isLive`. |
| `Lockup(artwork:shape:spokenText:identifier:action:onFocusChange:content:caption:)` | What the three are built on, for a lockup of a feature's own: a button whose label is the artwork alone, with the caption drawn over it (see "Focus, and what the system does for us"). |
| `CoverArtwork(url:size:radius:maxPixel:topLeading:topTrailing:bottomTrailing:progress:dot:ring:onLoad:)` | The artwork of a lockup, drawn by UIKit: picture, chips, progress line, new-episode dot, live ring. |
| `Shelf(_:name:note:items:onShowAll:prefetch:content:)` | A titled horizontal row; lazy when given `prefetch`, which loads every picture of the row as it appears. |
| `LockupGrid(items:columns:onNearEnd:content:)` | A lazy grid, 4, 5 or 6 columns. `eager: true` builds every item with the page (see Focus, below). |
| `SectionHeader(title:note:)` | The title above a row or grid. |
| `GlassSegmented(selection:choices:)` | Segmented picker at the top of a screen. |
| `FilterMenuButton(title:selection:choices:)` | A button that opens a menu to pick one value. |
| `.primaryAction()` | Styles the one primary button of a screen. |
| `SkeletonLockup`, `ShelfSkeleton`, `GridSkeleton` | Loading, in the shape of what is coming. Still: nothing pulses. |
| `EmptyStateView`, `ErrorStateView`, `LoginRequiredView` | Empty, failed, needs an account. |
| `ToastCenter.shared.show(_:systemImage:)` | A short confirmation at the top of the screen. |
| `.videoContextMenu(_:extra:)` | The long-press menu of a video: 稍后再看, 收藏, UP 主页, 查看详情, then the extras, each a `MenuAction(id:title:systemImage:isDestructive:perform:)`. |

The lockup models:

```swift
struct LockupModel {            // VideoLockup
    var id: String              // bvid
    var title: String
    var coverURL: URL?
    var durationText: String?
    var progress: Double?       // 0…1, draws the progress line
    var ownerName: String?
    var ownerFace: URL?
    var meta: String?           // "12.3万 播放", "2 小时前"
    var badge: String?          // top-left tag, neutral
    var badgeIsLive: Bool       // accent-coloured badge, for "直播中" only
    var isFollowed: Bool
    var identifier: String?     // overrides the accessibility identifier, e.g. "live.<roomid>"
    init(_ card: VideoCard, meta: String? = nil, isFollowed: Bool = false)
}
struct PosterModel { var id, title: String; var posterURL: URL?; var subtitle, badge: String?; var progress: Double? }
struct AvatarModel { var id, name: String; var avatarURL: URL?; var subtitle: String?; var isLive: Bool }
```

A typical row and grid:

```swift
ScreenScroll {
    VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) {
        Shelf("继续观看", name: "continue", items: history) { card in
            VideoLockup(model: LockupModel(card)) { player.open(.video(card)) }
                .videoContextMenu(card)
        }
        VStack(alignment: .leading, spacing: Theme.Metrics.headerSpacing) {
            SectionHeader(title: "为你推荐")
            LockupGrid(items: feed.cards) { card in
                VideoLockup(model: LockupModel(card)) { player.open(.video(card)) }
                    .videoContextMenu(card)
                    .onAppear { Task { await feed.loadMore(after: card) } }
            }
        }
        .padding(.horizontal, Theme.Metrics.safeH)
    }
    .padding(.vertical, Theme.Metrics.safeV)
}
.ambientBackground()
.screenID("home")
```

A `Shelf` insets its own title and row, so it goes in the `ScreenScroll` without horizontal padding
and its lockups scroll under the screen edge. A `LockupGrid` needs `Theme.Metrics.safeH` padding.

`FeedModel` (`Services/Paging/FeedModel.swift`) pages a list of `VideoCard`s:
`FeedModel(loader:)`, `cards`, `phase`, `loadIfNeeded()`, `reload()`, `loadMore(after:)`. Its
loader is `(PageToken?) async throws -> (cards: [VideoCard], next: PageToken?)`. `loadMore(after:)`
loads the next page when the card is near the end of the list, so call it as each lockup appears.
A list that pages some other way uses `LockupGrid`'s `onNearEnd`.

### Screens are built on ScreenScroll

The root view of every screen in a tab is a `ScreenScroll`, also when nothing scrolls:

```swift
ScreenScroll {
    VStack(alignment: .leading, spacing: Theme.Metrics.rowSpacing) { … }
        .padding(.vertical, Theme.Metrics.safeV)
}
.ambientBackground()
.screenID("home")
```

tvOS keeps a tab's content clear of the sidebar by insetting it 160pt on the leading side, and
`.ignoresSafeArea()` does not undo that. Only content that is exactly as wide as the screen spills
over the inset and reaches both edges. `ScreenScroll` is a vertical scroll view that gives its
content that width. Anything else at the root, a plain `ScrollView` with flexible content, a `ZStack`
with a background and a scroll view in it, a row of shelves on their own, ends up shifted to the
right and 160pt narrower.

So:

- Backgrounds, artwork behind the content and overlays are modifiers on the `ScreenScroll`
  (`.background { … }`, `.ambientBackground()`, `.overlay { … }`), never siblings of it in a stack.
- A fixed header goes inside the scroll content or in `.safeAreaInset(edge: .top)`.
- The horizontal safe area inside a tab is zero, so content brings its own `Theme.Metrics.safeH`
  margins. The top safe area is 120pt on a tab's root screen (60 plus room for the sidebar's pill)
  and 60pt on a pushed screen; the bottom is 60pt.
- Content that should be centred takes `.frame(maxWidth: .infinity)`; content that should fill the
  screen's height takes `.containerRelativeFrame(.vertical)`.

Every page has the same skeleton (SPEC 3.6). A page with controls starts with its `ControlBar`, which
sits `Theme.Metrics.controlBarTop` below the safe area: 190pt from the top of a tab's root screen,
under the sidebar's pill, and 130pt on a pushed screen. A pushed screen has no pill to name it, so
its title goes at the leading side of its `ControlBar`, in `Theme.Typography.pageTitle`. Then come the
page's rows, `Theme.Metrics.rowSpacing` apart.

In debug builds `.screenID` checks that the screen spans the display and, if not, adds an element
called `layout.inset`; `waitFor("screen.<name>")` fails on it and says where the screen ended up.
Two kinds of screen are exempt and say so with `.screenID("<name>", fullBleed: false)`: a screen
the system lays out itself (the `Form` of `SettingsScreen`, the `.searchable` `SearchScreen`) and a
screen in a full-screen cover (`LoginSheet`). Views inside the player are not in a tab and may have
any root.

### Focus, and what the system does for us

- A lockup is a `Button` with `.buttonStyle(.borderless)` whose label is the artwork alone, which
  carries `.hoverEffect(.highlight)`. tvOS draws the lift, the specular highlight and the glass rim.
  `.buttonBorderShape` sets the shape of the lift (a circle for avatars). The artwork is one UIKit
  view (`CoverArtwork`): to SwiftUI the label is that view, `.hoverEffect` and `.reportsFocus()`,
  and nothing else. What a lockup does as it gains or loses focus (the ambient light, the prewarm of
  a video) runs in `Lockup`'s `onFocusChange`, outside the label.
- The caption (title, uploader, meta) is drawn over the button, outside its label (`Lockup` in
  `DesignSystem/Lockups.swift`). Keep what is inside the label of a focusable button small: at every
  move of focus SwiftUI marks everything inside every focusable button on the page as changed and
  checks it again (`ViewGraph.setFocusedItem`), the buttons that neither gained nor lost focus
  included. A move costs in proportion to the buttons alive on the page times what their labels
  hold, so rows are lazy and build only the lockups in view (`Shelf` with `prefetch`, `LockupGrid`).
  Not the first row of 首页: it swaps its whole content (换一批), and lazy, the card with focus went
  with the old content before the new first card was built, and focus was left nowhere
  (`HomeTests.testRecommendationsLeading`). The caption cannot read `\.isFocused` out
  there: the artwork reports focus (`.reportsFocus()`), the lockup hears it (`.onFocusReport`) and
  keeps it in a `LockupFocus`, which only the caption reads, so a move runs the bodies of two
  captions and no others.
- The button is as large as the whole lockup all the same, caption included: it is the lockup's
  background, with the artwork at the top of its label. Focus scrolls the page by the frame of the
  focused item. With a button only as tall as its artwork, each row scrolled the page less, and Down
  from the live shelf of 首页 stopped short of the grid, whose first row had not been built yet
  (`HomeTests.testFocusPathDownAndUp`).
- Nothing may appear above focus. A row that arrives after the rows below it are on screen pushes
  them down, focus with them, and the page jumps. 首页 shows a section only once every section
  above it has loaded (`HomeModel.plan`); one that takes longer than 5 s is left out, and comes in
  when focus is next in the first row (`HomeTests.testLateShelvesHoldWhatIsBelowThem`,
  `testShelvesLaterThanThePageWaitsComeInAtTheTop`).
- A lockup reports to `AmbientLight` when it gains focus. The light follows once focus has rested
  0.6 s (`Theme.Motion.ambientDelay`) and takes 1.6 s to change, so skimming along a row leaves the
  room as it is.
- The caption steps down while its artwork is lifted (`Theme.Metrics.liftOffset`), animated with
  `Theme.Motion.focus` so it moves with the system lift.
- Focus is the system's lift, tilt and highlight and nothing else. No glow, sweep or dimming of our
  own, and no live blur that changes with focus: the Apple TV draws the interface at 4K, and every
  such effect cost it frames on each move. The ambient light is a field of twelve colours sampled
  from the cover ahead of time (`ImagePipeline.ambientColours(for:)`), all covers evened to one
  brightness, so no cover makes the room flash. Core Animation draws it (`AmbientFieldView`): a
  picture of 32 × 18 pixels stretched over the screen, replaced thirty times a second while the
  light changes. Two ways of changing it cost frames, and anything else that changes over the whole
  screen will cost the same. As a SwiftUI `MeshGradient` with animated colours, the light was drawn
  again at 4K on the main thread for every frame of every change. As an animation of the layer's
  contents in the render server, the whole 4K screen was composed again sixty times a second for
  1.6 s, and a move of focus during that took a frame longer; steps from the main thread wait
  while a move of focus keeps it busy.
- Never read a `@FocusState`, or its binding, in any view or modifier body (`.onChange(of: focus)`,
  `focus.wrappedValue == id`, a computed property a body uses). Wherever the read is, the view that
  declares the focus state then runs its body on every move of focus, and with it every child that
  holds a closure: on the home screen that was 45 lockups and 21 menus a move, about 11 ms of each
  move on the Apple TV. Do not read it in closures either (a Task, an action, a timer): once no
  body reads it, a closure gets the value from the owner's last body run, not where focus is now,
  and the live room hid its controls under an open menu that way. Keep the focus state only to
  move focus (`.focused(_:equals:)`, `.defaultFocus`, setting it). To know or react to focus, use a
  `FocusTracker` (`DesignSystem/FocusTracker.swift`): items carry `.tracksFocus(value, in: tracker)`,
  the page reacts in `tracker.onMove`, and `tracker.current` says where focus is. Give a page's
  `onMove` with `.onFocusMove(in: tracker) { old, new in … }`, which sets it while the page is on
  screen and clears it after: a closure that names the page's state holds the page, the tracker is
  that state, and a page that set `onMove` itself stayed in memory after every visit. The lockups report
  by themselves; a button of a page's own reports with `.reportsFocus()` on its label. A decoration
  that moves with an item's lift keeps a flag of its own, set with `.onFocusReport { … }` on the item.
  What must change on screen with focus reads a flag that `onMove` sets only when it changes.
- The page scrolls by focus alone. Do not `scrollTo` when focus moves: a second animation runs over
  the system's and the page lurches. To bring the page back to the top, move focus there.
- Measure motion on the Apple TV, not in the simulator, which draws with the Mac's GPU. With
  `-framePacing` the app counts late frames and moves of focus (`FramePacingProbe`), and a debug
  build also notes where the main thread was during each late frame (`MainThreadSampler`).
  `MotionTests` and `MotionAfterUseTests` walk focus with `-useMocks`, so that nothing reaches
  Bilibili, and print when each walk began and ended (`MOTIONMARK`); `testShortWalk` is the one to
  compare two builds with. "Lost per move" below is the time of the late frames of a walk beyond
  16.7 ms each, divided by its moves. Environment variables of the test run: `BILITV_ARGS` adds
  launch arguments, `BILITV_WAKE` presses Home first, for an Apple TV that has gone to sleep.
  A walk should press and wait, not ask: every question a test asks of the screen (`hasFocus`,
  `exists`, a `where` on an element) makes the app describe its whole screen to the test on the main
  thread, about 200 ms in the simulator, and that shows as late frames that a person never sees.
  The stacks name it: run-loop callouts into code loaded after launch, writing to the log.
  The simulator still finds long waits on the main thread, such as the system player's: opening
  it the first time waited about 1.3 s in AVKit, and taking its tabs and player away as it closes
  (`PlayerChrome.tearDown()`) 0.25–0.6 s; leaving them for it to drop as it went made that 4 s.
- What a move of focus costs on the Apple TV (A12, 4K), measured on 2026-12-04 with a walk of 4 rows
  of 12 `VideoLockup`s with covers, in main-thread time lost per move: about 7–9 ms in a plain
  `NavigationStack`, 11 ms inside a `TabView` with `.tabBarOnly`, and 21–23 ms inside the
  `.sidebarAdaptable` `TabView` the app uses. The sidebar and the lockups' focus effect together
  cost about 11 ms a move; neither costs much alone (plain buttons in the sidebar: 2 ms), and
  hiding the sidebar's pill does not help. The home screen lost about 28 ms a move after the focus
  fixes (45 before). The user chose to keep the sidebar for now; moving to the top tab bar would need
  the twelve destinations folded into about seven.
- The same for the whole of 首页 with mocks (hero, three shelves, the grid; a debug build, so the
  numbers are larger than the ones above), measured on 2026-12-06 with `testShortWalk`, lost per
  move in the first rows and in the grid: 94 and 62 ms at the commit before this work; 79 and 72 with
  the light as an animation in the render server; 64–69 and 56–60 with the captions out of the
  labels; 58–64 and 38–41 with the light changing in steps; 37–40 and 31–32 with the artwork one
  UIKit view; 26–32 and 21–28 with the rows under the first lazy. Two runs of one build differ by about 4 ms. A
  release build measured within a few milliseconds of a debug one: the time is in SwiftUI and the
  render server, not in the app's code. Of what is left, found by switching things off before the
  last two steps: the captions' answer to focus (the step down and the title turning white) was 13
  and 10 ms, the drift of the hero picture 8 ms in the first rows. In the first rows about a third
  of the late frames' time the main thread is idle: the render server is the slower one there.
- Give every row of a screen `.focusSection()` (`Shelf` and `LockupGrid` have it), so Down reaches
  the next row even when nothing is straight below the focused item.
- Focus can only move to a view that is built, and a lazy stack or grid builds its items only as
  the page scrolls near them. The page scrolls after focus, and pressed quickly Down outruns it: a
  lazy grid under tall rows (首页's hero and shelves, the search results' shelves) stopped focus in
  its first row, because the rows below were not built yet. `LockupGrid(eager: true)` builds all its
  items with the page, and loads more and prefetches as items come into view
  (`onScrollVisibilityChange`), not as they are built. A grid at the top of its page keeps up lazily
  (`QuickInputTests` flicks Down with `pressQuickly` and compares with the same presses made slowly).
  A lazy grid can also let go of the focused item: when Back took the page to its top, the item
  scrolled off with its row, focus went with it, and nothing had focus (分区's tiles from the sixth
  row, the search results from the third). 分区's 32 tiles are laid out by `EagerColumns`, and the
  search results' and 直播's grids are `eager`.
- 首页's grid stays lazy, and a Down flicked from the top of 首页 can stop in the grid's first rows.
  Built whole, the endless feed kept everything it had scrolled past: in the simulator five pages,
  a cover for each video, took the app from 294 to 904 MB (a lazy grid levels off near 583, mostly
  the image cache; measure with `footprint -p <pid>` on the simulator's app process while a UI test
  scrolls). On the Apple TV it also scrolled worse, measured on 2026-12-05 with `MotionTests` and
  `-framePacing` (XCUITest adds main-thread work after every press, so only the comparison counts):
  deep into the grid and back, 210 ms of main-thread time lost per move built whole against 167
  lazy, the worst frame 412 ms against 302; the usual browse, 113 against 106.
- Never start a repeat-forever animation from `onAppear` (a pulsing skeleton, a spinning ring).
  When such a view is replaced soon after it appears, the animation leaks into the views that
  replace it: they look normal but never show focus, although the system has focused them. Loading
  placeholders are still. Endless motion that must exist, such as the slow drift of a hero picture,
  runs in Core Animation (`DriftingImage`) and gives the main thread no work. It is not free: the
  render server composes the picture's part of the screen again for every frame, and moves of
  focus near it take longer (see the measurements above). A `TimelineView`
  redraws on the main thread 30 times a second: what it moves stutters, and UI tests never see the
  app idle while one is on screen.
- Nothing grows into the player. It fades in over the page in a quarter of a second
  (`PlayerEntrance`) and fades out on the way back, with focus on the lockup that opened it.
- Scrolled content passes under a `navigationTitle`, because `ScreenScroll` does not clip. Screens
  draw their title as the first item of the scroll content instead.
- Glass is for the layer above content: the sidebar, pickers, menus, toasts, buttons over artwork.
  Lockups and text never sit on glass.

### How the remote behaves in the shell

Measured in the tvOS 27.2 simulator. Back is partly ours (SPEC 4); the rest is the system's.

- At launch the sidebar is open with focus on the current tab. After about ten seconds without input
  it closes and focus moves to the first item of the screen. Right does the same at once.
- Left from the first column opens the sidebar. Up and Down move in it without switching tabs;
  Select switches to the focused tab and puts focus in its content.
- Back (Menu) goes up one level per press, never out of the app by surprise (SPEC 4): it closes a
  menu or a panel; pops a pushed screen, with focus back on the item that opened it; below the top of
  a page, brings focus back to the top first; from the top, opens the sidebar; in the sidebar of any
  tab but 首页, switches to 首页 (`RootView`); and only in 首页's sidebar leaves the app.
- Back pressed on a system control in a full-screen cover (a glass button, a menu) skips SwiftUI's
  `onExitCommand`, because those controls are UIKit underneath, and dismisses the cover. Where Back
  must mean something else there (hide the controls, turn down a card), a back catcher on the cover
  takes the press first (`BackCatcher`).
- In the player the first Menu hides the playback controls and the second closes the player. Focus
  returns to the lockup that opened it.
- Holding Select on a lockup opens its menu.

## Adding a screen

1. Put it in `Features/<Feature>/`. If it replaces a placeholder, keep the type name and initialiser.
2. Make its root a `ScreenScroll` (see "Screens are built on ScreenScroll"). End its body with
   `.screenID("<name>")`, and `.ambientBackground()` if it shows artwork.
3. Build it from the components above. Design the four states besides "loaded": loading (skeletons
   in the shape of what is coming), empty, failed, needs an account.
4. Get data through the feature's service in `Services/<Domain>/`. Add the method to the protocol,
   to the real service and to the mock.
5. To reach it: a root screen is already in the sidebar; a shared destination is a `Route` case; a
   private destination is the feature's own `navigationDestination`.
6. Make it reachable from a launch argument if it is not already (`-tab`, `-route`, or a feature
   argument read with `LaunchOptions.value(_:)`), so it can be screenshotted and tested.
7. Write an end-to-end test for it (below) and run it.

## Launch options

| Argument | Effect |
| --- | --- |
| `-useMocks` | Mock services and the mock catalog; no network. |
| `-loggedOut` | With `-useMocks`: start signed out. |
| `-state <loading\|empty\|error>` | With `-useMocks`: every mock load stays loading, returns nothing, or fails. |
| `-tab <case>` | Start on that tab, an `AppTab` raw value: `-tab popular`. |
| `-route gallery` | Open the component gallery. |
| `-route uploader:<mid>` | Open an uploader. |
| `-route video:<bvid>` | Open a video's detail screen. |
| `-route play:<bvid>` | Play a video. |
| `-route season:<id>` | Open a season. |
| `-route zone:<id>` | Open a zone. |
| `-route live:<roomid>` | Open a live room. |
| `-route login` | Show the QR login. |
| `-gallerySection <1…6>` | With `-route gallery`: scroll to a section. |
| `-settingsPage <page>` | With `-tab settings`: open a settings page, one of `home`, `playback`, `sponsorSkip`, `danmaku`, `subtitles`, `network`, `about`, `licenses`, `debugPlay`. |
| `-homeLayout <spec>` | 首页's sections for this launch, not saved: in order, separated by commas, `~` before one that is off (`following,resume,~watchLater,live,recommended`), or `default`. With `-useMocks` the layout is never saved. |
| `-homeSlowShelves <seconds>` | With `-useMocks`: 关注更新, 稍后再看 and 正在直播 arrive this much later. |
| `-homePatience <seconds>` | How long 首页 waits for a section before it shows the ones below without it (5 s). |
| `-<defaults key> <value>` | Sets a stored setting for this launch only, without saving it (UserDefaults' argument domain): `-settings.cdnMode custom`. |
| `-framePacing` | Counts late frames and moves of focus and writes them to `Library/Caches/frame-pacing.json` (`FramePacingProbe`), for measuring motion on the Apple TV. A debug build also writes the main thread's call stacks during late frames to `Library/Caches/frame-stacks.bin` (`MainThreadSampler`). |

`-route` opens its destination on top of the starting tab. Features read their own arguments with
`LaunchOptions.value("-name")` and `LaunchOptions.flag("-name")`. The older debug arguments
(`-autoplay <bvid>`, `-qn <n>`, `-page <n>`, `-probe <bvid>`) still work in debug builds.

## Building and screenshots

Several checkouts build and test on this machine at once, so the scripts ration two things
(`scripts/sim-common.sh`): at most three builds run at the same time, and there is a pool of three
simulators ("BiliTV Pool 1…3", Apple TV 4K at 1080p), each used by one script at a time. A script
waits for a free build slot or simulator, so a run can take a while to start; it never needs a
simulator name or id from you. Keep one derived-data directory per checkout (the default is
`/private/tmp/claude-502/<checkout-folder-name>/dd`).

```sh
# Build for the simulator. Prints errors only; the last line is the path of BiliTV.app.
app=$(scripts/sim-build.sh /private/tmp/claude-502/<agent>/dd | tail -1)

# Install, launch with arguments, wait, save a 1920x1080 screenshot, quit.
scripts/sim-shot.sh "$app" /private/tmp/claude-502/<agent>/home.png 15 -- -useMocks
scripts/sim-shot.sh "$app" /private/tmp/claude-502/<agent>/popular.png 15 -- -useMocks -tab popular
scripts/sim-shot.sh "$app" /private/tmp/claude-502/<agent>/gallery.png 15 -- -useMocks -route gallery
```

`sim-shot.sh` cannot press buttons. Wait 15 seconds and the screenshot shows the screen with the
sidebar closed and focus on its first item; wait 3 to 8 and it shows the open sidebar. For anything
that needs the remote, write a test and use its screenshots.

A device build that needs no signing, to check that the app compiles for a real Apple TV:

```sh
cd BiliTV && xcodegen generate && xcodebuild -project BiliTV.xcodeproj -scheme BiliTV \
  -destination 'generic/platform=tvOS' -derivedDataPath /private/tmp/claude-502/<agent>/dd \
  CODE_SIGNING_ALLOWED=NO -quiet build
```

A clean simulator build leaves about 400 MB in the derived-data directory.

## End-to-end tests

`BiliTVUITests` drives the real app in the simulator the way a person does: it launches it with mock
data, presses remote buttons, and checks what has focus and what is on screen. Every screen gets one.

### Writing a test

Subclass `BiliTVTestCase` in `BiliTV/BiliTVUITests/<Feature>Tests.swift`:

```swift
import XCTest

final class HistoryTests: BiliTVTestCase {
    func testHistoryPlaysAVideo() {
        launch(tab: "history")                 // -useMocks -tab history
        waitFor("screen.history")
        enterContent()                         // focus leaves the sidebar
        XCTAssertTrue(focusedIdentifier.hasPrefix("video."))
        attachScreenshot("history")
        press(.select)
        waitFor("player")
        closePlayer()
    }
}
```

| Helper | What it does |
| --- | --- |
| `launch(tab:route:extra:mocks:)` | Launches with `-useMocks` (unless `mocks: false`), `-tab`, `-route` and any extra arguments. |
| `press(_:times:)` | Presses `.up`, `.down`, `.left`, `.right`, `.select`, `.menu` or `.playPause`, and waits for focus to settle after each press. |
| `longPressSelect(seconds:)` | Holds Select. |
| `settle(_:)` | Waits for animations or loading. |
| `enterContent()` | Moves focus from the sidebar into the screen, waiting for the screen to have something to focus. Does nothing if focus is already there. |
| `waitForFocus(timeout:)` | Waits until something has focus. |
| `openSidebar()` | Presses Left until focus is on a sidebar tab. |
| `closePlayer()` | Presses Menu until the player is gone. |
| `waitFor(_:timeout:)` | Waits for the element with this identifier and returns it. For a `screen.<name>` it also fails if the screen does not span the display (its root is not a `ScreenScroll`). |
| `waitForDisappearance(of:timeout:)` | Waits for it to go away. |
| `element(_:)` | The element with this identifier, of any type. |
| `focusedIdentifier` | Identifier of what has focus now (`tab.<case>` for a sidebar tab). |
| `assertFocused(_:)` | Fails unless that identifier has focus. |
| `attachScreenshot(_:)` | Saves a named screenshot with the test, always kept. |
| `app` | The `XCUIApplication`, for queries the helpers do not cover. |

Launch with mocks. Tests must not depend on the network or on an account.

### Identifiers

Tests find things by accessibility identifier. These are stable; changing one means changing tests.

| Identifier | What | Set by |
| --- | --- | --- |
| `screen.<name>` | The root of a screen | `.screenID("<name>")` |
| `layout.inset` | Debug builds only: a screen that does not span the display | `.screenID` |
| `tab.<case>` | A sidebar tab, `<case>` an `AppTab` raw value | `RootView` |
| `shelf.<name>` | A shelf | `Shelf(_:name:…)` |
| `video.<bvid>` | A video lockup | `LockupModel` |
| `season.<id>` | A poster lockup | `PosterModel` |
| `user.<mid>` | An avatar lockup | `AvatarModel` |
| `live.<roomid>` | A live room | `AvatarModel` with `isLive`, or `LockupModel.identifier` |
| `menu.<item>` | An item of the video menu: `menu.watchLater`, `menu.favorite`, `menu.uploader`, `menu.detail`, and `menu.<id>` for a `MenuAction` | `.videoContextMenu` |
| `toast` | The toast | `ToastOverlay` |
| `player` | Whatever `PlayerHost` shows: the video player, the episode player, a live room | `RootView` |

Screen names in use: the twelve tab names, plus `uploader`, `collection`, `videoDetail`, `season`,
`pgcIndex`, `pgcTimetable`, `zone`, `favFolder`, `followingList`, `liveArea`, `login`, `gallery`, the
settings pages `settingsHome`, `settingsPlayback`, `settingsDanmaku`, `settingsSubtitles`, `settingsNetwork`,
`settingsAbout`, `settingsLicenses`, `settingsDebugPlay`, `settingsChoices`, and `sponsorSkip`.

Controls with identifiers of their own:

- 首页: `home.hero`, `home.heroTitle`, `home.firstRow`, `home.login`, `home.recommendations` (the
  grid), the rows `shelf.resume`, `shelf.following`, `shelf.watchLater`, `shelf.live`,
  `shelf.recommended`, their trailing cards `home.resumeAll`, `home.followingAll`,
  `home.watchLaterAll`, `home.liveAll`, `home.recommendedShuffle`, and the states `home.loading`,
  `home.empty`, `home.error`.
- 设置: `settings.account`, `settings.following` or `settings.signIn`, `settings.signOut`, one row per
  page (`settings.home`, `settings.playback`, `settings.sponsorSkip`, `settings.danmaku`, `settings.subtitles`,
  `settings.network`, `settings.about`), and inside the pages `settings.quality`, `settings.codec`,
  `settings.home.<section>` with `.up` and `.down` for its arrows, `settings.home.reset`,
  `settings.audio`, `settings.autoplay`, `settings.resumeHint`, `settings.danmaku.enabled`,
  `settings.danmakuMask`, `settings.subtitles.enabled`, `settings.network.enabled`,
  `settings.version`, `settings.licenses`, `settings.stats`, `settings.debugPlay`,
  `settings.debugPlay.bvid`, `settings.debugPlay.play`; 空降助手 has `sponsorSkip.enabled`,
  `sponsorSkip.mode.<mode>` and `sponsorSkip.category.<category>`.
- The QR login: `login.qr`, `login.status`, `login.refresh`, `login.retry`, `login.cancel`,
  `login.welcome`, `login.account`, `login.done`, `login.signOut`. Views inside the player have no
screen name; their controls are `player.<control>`.

The components set their identifiers themselves; a screen only adds `.screenID`. A lockup's id is
whatever its model's `id` is, so two lockups for the same video on one screen share an identifier;
`focusedIdentifier` still tells them apart from other videos. Give any other control a test needs
an identifier of the form `<screen>.<control>`, as `settings.account` has. A system control without
one (a segment of a picker) is found by label, with care: the sidebar's tabs stay in the element
tree while the sidebar is closed, so `app.buttons["稍后再看"]` finds the sidebar tab of that name.

Two nested views that both use `.accessibilityElement(children: .contain)` on the same content
collapse into one element, and the outer identifier wins. That is why `.screenID` goes on a screen's
root once, and why nothing inside the player has a screen name.

### Running

```sh
scripts/ui-test.sh /private/tmp/claude-502/<agent>/dd                                  # everything
scripts/ui-test.sh -only-testing SmokeTests /private/tmp/claude-502/<agent>/dd         # one class
scripts/ui-test.sh -only-testing SmokeTests/testGalleryRoute /private/tmp/claude-502/<agent>/dd
```

The script regenerates the project, builds the app and the tests, runs them in a free simulator of
the pool, and prints one line per test (`SmokeTests.testGalleryRoute passed (8.9
seconds).`), then the screenshot directory and the full log. It exits with xcodebuild's status.
Use the same derived-data directory as `sim-build.sh`; the build is shared.

Screenshots attached with `attachScreenshot(_:)` are exported to
`<derived-data parent>/ui-test-screenshots/<Class>.<test>/<name>.png`. Each run replaces the
previous run's screenshots. Look at them: a passing test with a broken picture is still broken.

The tests also run on an Apple TV, which is the only place to measure motion and the only way to
run them on a Mac without a tvOS simulator runtime: `xcodebuild build-for-testing` for the device,
then `test-without-building` with the `.xctestrun` file it wrote, and `BILITV_WAKE` set in that
file's `EnvironmentVariables` so that a sleeping Apple TV is woken first. A test takes about 18
seconds there. On a device the tests use the settings the app has stored: one that takes a default
for granted fails where the owner changed it, and a test that changes a setting and fails halfway
leaves it changed.

### What the scripted remote can and cannot do

`SmokeTests` covers the shell. `LaunchTests` opens every tab and every `-route` destination, moves
focus into each, and attaches a screenshot of each: after a change to the shell or to a shared
component, its screenshot folder is a picture of the whole app.

Works, checked by `SmokeTests`:

- Up, Down, Left, Right, Select, Menu and Play/Pause presses.
- Holding Select (`longPressSelect`): opens the long-press menu of a lockup; its items are found
  by `menu.<item>`.
- Reading focus: `hasFocus` is reported for lockups, buttons and sidebar tabs.
- Opening the sidebar, switching tabs, opening and closing the player.

Does not work or is not available:

- Touch-surface gestures. `XCUIRemote` has button presses only, so swipes, the click-wheel scrub
  gesture and the parallax tilt of a focused item cannot be driven.
- Holding a direction for accelerated scrolling. Press repeatedly (`press(.down, times: 6)`).
- Pressing as fast as a person in a hurry. The scripted remote waits for the app to go idle after
  each press, which spaces presses about 0.24 s apart on the Apple TV; `pressQuickly(.down, times: 4)`
  switches that wait off (a private method of XCTest, found by name) and sends them back to back.
- The Siri, TV, volume and power buttons.
- Text entry in the system keyboard: move focus over the on-screen keys and press Select, or pass
  the text in with a launch argument.
- Motion. A screenshot is one frame; whether a transition looks right still needs a person.
- Real video output. With mocks the player streams Apple's public HLS sample, and the simulator
  shows no Dolby Vision; player tests check the player's interface, not the picture.

Two things to know when writing tests:

- A sidebar tab's identifier is on a button inside the focused cell. `focusedIdentifier` and
  `assertFocused` handle that; a raw `hasFocus` query on `tab.home` is false.
- While the sidebar is open the screen behind it is disabled but still exists, so `waitFor("screen.home")`
  succeeds before focus is in the content. Call `enterContent()` before pressing direction buttons.
