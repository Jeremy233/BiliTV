# Briefs for the UI agents

Read in this order:

1. `docs/design/AGENTS.md`: rules that bind every agent.
2. `docs/design/ARCHITECTURE.md`: code layout, shared components and their signatures, services,
   mocks, launch options, build, screenshot and test commands. It is the contract; read all of it.
3. `docs/design/SPEC.md`: what to build and how it must look and behave.
4. Your brief in this folder.
5. The API notes under `docs/api/` and the BiliKit sources you call.

Open `docs/design/prototype/index.html` in a browser to see the look and the motion you are matching.
Launch the app with `-useMocks -route gallery` to see every shared component as it is built.

## What already exists

The shell works: sidebar, one navigation stack per tab, routes, the player cover, the login cover,
toasts, the design system, mock data and artwork, and end-to-end tests that drive the remote. Your
screens exist as placeholders or simple first versions under the type names in `ARCHITECTURE.md`.
Replace the bodies; keep the type names, initialisers and screen identifiers, because the shell and
the other agents' code refer to them.

## Who owns what

Eight agents build at the same time and their branches are merged afterwards. A file edited by two
agents is a merge conflict, so ownership is strict.

- You own only the folders named in your brief.
- Read-only for you: `App/`, `DesignSystem/`, `Services/AppServices.swift`,
  `Services/MockCatalog.swift`, `Services/MockState.swift`, `Services/Paging/`, the service files
  another brief owns, `BiliTVUITests/Support/`, `scripts/`, `project.yml`, `Info.plist`, the asset
  catalogue, and the three packages (BiliKit, BTRCore, BiliPlayback).
- If a shared component lacks something, compose around it first. If that is impossible, build what
  you need inside your own folder and describe the gap in your report, so the integrator can move
  it into the design system afterwards. Do not copy a shared component to change it slightly.
- If BiliKit lacks an endpoint your screens need, add it in a new file
  `BiliKit/Sources/BiliKit/<YourFeature>Extras.swift` with a decoding test on a scrubbed fixture
  (AGENTS.md rules apply). Never edit an existing BiliKit file; report a bug in one instead and
  work around it in your service.
- `Route`, `AppTab`, `PlayRequest` and `LaunchOptions` are fixed. A destination only your feature
  opens is a private `Hashable` type registered on your root screen (`ARCHITECTURE.md`,
  "Navigation"). Your own launch arguments are read with `LaunchOptions.value(_:)` and
  `LaunchOptions.flag(_:)` in your feature code.
- A shared test in `SmokeTests.swift` or `LaunchTests.swift` may fail because you replaced a
  placeholder. If the test is right, fix the app. If its expectation is out of date, change only the
  test method about your screen and list it under "Changes outside my ownership".

## Rules for every UI agent

- Services: fill in the protocol, the real implementation on top of BiliKit, and the mock in
  `Services/<Domain>/`. Mock data is believable and fictional, lives in your own files as an
  `extension MockCatalog`, and uses `mock://` artwork. Where a BiliKit model has no public
  initialiser, return your own small model from the service so the mock can build it.
- States: every screen handles loading, empty, error and logged-out (SPEC 5.3). With mocks they are
  opened by `-state loading`, `-state empty`, `-state error` and `-loggedOut`: start every mock
  load with `try await MockState.gate()` and return nothing when `MockState.isEmpty`.
- Layout: the root of every screen in a tab is a `ScreenScroll` with `.screenID("<name>")`; a
  different root ends up shifted 160pt to the right. Never start a repeat-forever animation from
  `onAppear` (use `TimelineView`): it silently stops neighbouring views from showing focus. Both
  are explained in `ARCHITECTURE.md`; both cost the foundation work hours.
- Focus: set a default focus, restore focus when the user comes back, never trap focus, never show
  a screen with nothing focusable. Give every row `.focusSection()`.
- System text styles and SF Symbols only. No fixed font sizes except chips drawn on artwork. Copy
  is Simplified Chinese, taken from SPEC where SPEC gives it.
- Colour comes from the content. The accent is for progress, the one primary action of a screen,
  and "直播中". Badges on artwork are neutral.
- Glass is for navigation and controls that float over pictures. Content is never glass (SPEC 2).
- Performance: lazy stacks and grids, covers requested at display size through `RemoteImage`,
  nothing heavy on the main actor while focus moves.
- Commit early and often, in small commits that build. Work can be interrupted at any moment, and
  only committed work is safe.

## Verification every UI agent must do

1. `scripts/sim-build.sh` builds, with no warnings from your files.
2. Look at your work. For each screen and each state, take a screenshot with `scripts/sim-shot.sh`
   or from a test with `attachScreenshot`, open the picture, compare it with SPEC and the
   prototype, fix what is off, and repeat. A passing test with a wrong picture is still wrong.
3. End-to-end tests (SPEC 8.2, mock layer) in `BiliTV/BiliTVUITests/<YourFeature>/`, subclassing
   `BiliTVTestCase`. For every screen cover: the default focus; where focus lands after a move in
   each of the four directions from representative items; the main flow (select, arrive, go back,
   focus is where it was); every state; the long-press menu. A failing test is fixed in the app or
   in the test, never skipped or deleted.
4. Run only your own test classes while you work
   (`scripts/ui-test.sh -only-testing <Class>`). Before you finish, also run
   `-only-testing LaunchTests` and `-only-testing SmokeTests` once. Never run the whole suite
   without `-only-testing`: the integrator does that.
5. Launch once without `-useMocks`, logged out, to your root screen: no crash, and either public
   content or the correct logged-out state. Follow the request pacing in AGENTS.md.
6. Everything is committed on your branch and `git status` is clean.

Builds and simulators are rationed across agents: the scripts wait for a free build slot and a free
simulator on their own, so a command may sit for some minutes before it starts. Do not work around
the wait, do not boot or create simulators yourself, and keep each run short. Use only the
derived-data directory the scripts give your checkout.
