# Briefs for the UI agents

Read in this order:

1. `docs/design/AGENTS.md`: rules that bind every agent.
2. `docs/design/ARCHITECTURE.md`: code layout, shared components and their signatures, services,
   mocks, launch options, build and screenshot commands.
3. `docs/design/SPEC.md`: what to build and how it must look and behave.
4. Your brief in this folder.
5. The API notes under `docs/api/` and the BiliKit sources you call.

Open `docs/design/prototype/index.html` in a browser to see the look and the motion you are matching.

## Rules for every UI agent

- You own only the folders named in your brief. Shared code (`App/`, `DesignSystem/`,
  `Services/AppServices.swift`, the mock catalogue, `Route`) is read-only. If a shared component
  lacks something, compose around it first. If that is impossible, build what you need inside your
  own folder and describe the gap in your report so the integrator can move it into the design
  system afterwards.
- Fill in your services under `Services/<Domain>/`: the protocol, the real implementation on top of
  BiliKit, and a mock implementation with believable fictional data. Every screen must work fully
  with `-useMocks`.
- Every screen handles the loading, empty, error and logged-out states (SPEC 5.3) and can be opened
  directly with launch options, including each state. Add the options you need in your own feature
  code and read them through `LaunchOptions`.
- Focus: set a default focus, restore focus when the user comes back, never trap focus, never show
  a screen with nothing focusable. The simulator cannot be driven with a remote from a script, so
  review your focus layout by reasoning about moves in all four directions from every kind of item.
- System text styles and SF Symbols only. No fixed font sizes. Copy in Simplified Chinese, taken
  from SPEC where SPEC gives it.
- Performance: lazy stacks and grids, covers requested at display size through `RemoteImage`,
  nothing heavy on the main actor while focus moves.
- Glass is for navigation and controls that float over pictures. Content is never glass (SPEC 2).

## Verification every UI agent must do

1. `scripts/sim-build.sh` builds, with no warnings from your files.
2. For each screen and each state: launch it in the simulator through `scripts/sim-shot.sh`, look at
   the screenshot yourself, compare it with SPEC and the prototype, fix what is off, and repeat.
   Keep the final screenshots under your scratch directory and list them in your report.
3. End-to-end tests (SPEC 8.2, mock layer): write UI tests for your screens in
   `BiliTV/BiliTVUITests/<YourFeature>/` using the shared helpers and the identifier convention in
   `ARCHITECTURE.md`. Cover, for every screen: the default focus; where focus lands after a move in
   each of the four directions from representative items; the main flow (select, arrive, go back,
   focus is where it was); every state; the long-press menu. Run them with `scripts/ui-test.sh` and
   make them pass. A failing test is fixed in the app or in the test, never skipped or deleted.
4. Launch once without `-useMocks`, logged out, to your root screen: no crash, and either public
   content or the correct logged-out state.
5. Everything is committed on your branch and `git status` is clean.

The simulator is shared by all agents and only one screenshot run can happen at a time; the script
waits for its turn. Keep each run short. Disk space on this machine is limited: use only the
derived-data directory the build script gives you.
