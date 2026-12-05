# Working rules for agents building BiliTV

Several agents work on this repository in parallel. Read this file first, then your task brief.
The design spec is `docs/design/SPEC.md`. The approved interactive prototype is
`docs/design/prototype/index.html` (open it in a browser; arrow keys, Enter, Esc, Space).

## Your workspace

- You were given one git worktree (a directory) and one branch. Work only there. Do not touch the
  main checkout, other worktrees, or any branch other than yours. Never push. Never run `git config`.
- Commit to your branch in small commits that build, with plain-English messages. Do not amend or
  rebase commits that are not yours.
- You own the files listed in your brief. If a change outside them is unavoidable, make the smallest
  possible change and list it under "Changes outside my ownership" in your report. Never reformat
  files you do not own.
- Scratch files, downloaded responses and build output go under
  `/private/tmp/claude-502/<your-agent-name>/`, never into the repository.

## Privacy and safety

A pre-commit hook enforces part of this. Do not bypass it with `--no-verify`.

- Never commit cookies, tokens, Apple team IDs, absolute home paths, or raw API responses. Fixtures
  must be scrubbed: replace mids, names, avatars and signed CDN URLs with obviously fake values.
- Talk to Bilibili anonymously and read-only: GET requests only, one at a time, at least 2 seconds
  apart. Save each response under your scratch directory and reuse it instead of fetching again.
  If you get HTTP 412, or code -352, -412 or -799, stop calling that host for 10 minutes and say so
  in your report.
- Never send a POST or any other write request to Bilibili. Write endpoints (like, coin, follow,
  favourite, delete history and so on) are implemented from documentation, never exercised, and
  listed as unverified in your report.
- Do not copy code from other Bilibili clients. ATV-Bilibili-demo is GPL-2.0, which is incompatible
  with this project's GPL-3.0. Ideas are fine, code is not.
- Do not read the Keychain, browser data, or any file outside this repository and your scratch
  directory.
- Content limits stay as they are: never work around DRM, region locks, membership or paid content.
  When the service refuses, show the user why.

## Code conventions

- Follow the style of the file next to you.
- BiliKit: one feature per file, `extension BiliClient` with public async functions, private
  `Decodable` DTOs mapped to small public `Sendable` models, errors as `BiliError`. Tolerate missing
  and null fields, numbers sent as strings, and both snake_case and camelCase keys: the JSON is
  inconsistent. Never let one bad list item fail the whole page.
- BiliKit builds in Swift 6 language mode. Everything public is `Sendable`.
- No new third-party dependencies.
- Do not edit `Package.swift`, `project.yml`, `Info.plist` or the asset catalog unless your brief
  says you own them.
- User-facing strings are Simplified Chinese. Code comments and commit messages are English.
- No dead code, no speculative options, no TODO comments without an owner. Small and readable wins.

## Verifying your work

- Network layer: `swift build` and `swift test` in the package directory must pass. Decoding tests
  use scrubbed fixtures under `BiliKit/Tests/BiliKitTests/Fixtures/`. Checks against the real
  service run only when the environment variable `BILIKIT_LIVE=1` is set, so the normal test run
  stays offline.
- App: see "Building and screenshots" and "End-to-end tests" in `docs/design/ARCHITECTURE.md`.
- Claim only what you checked. For each claim in your report, say how it was verified: a test name,
  a command and its result, or a screenshot path. List what you could not verify.

## Report format (your final message)

1. What was built: files and public API.
2. Evidence: commands run and their results.
3. Unverified or known-broken items.
4. Changes outside my ownership.
5. Questions and suggestions for the integrator.
