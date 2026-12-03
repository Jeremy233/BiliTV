# Brief: accounts

Add multiple accounts. SPEC 6.20. This runs after the feature screens are merged.

## You own
- `BiliKit/Sources/BiliKit/CookieJar.swift` and `BiliClient.swift` for the smallest change that lets
  one client switch between stored cookie sets (keep every existing call site working)
- `BiliTV/BiliTV/Features/Account/` (account list, add, switch, sign out; `AccountStore` behind its
  published interface, extended as needed)
- The account section of `BiliTV/BiliTV/Features/Settings/`
- `BiliKit/Tests/BiliKitTests/Account*Tests.swift`

## What to build
- One Keychain item per account plus a small index of known accounts (id, name, avatar) and the
  current one. On first launch after the update, the existing single login becomes the first
  account without the user doing anything.
- Add account (the QR sheet logs into a new slot and never overwrites the current one until it
  succeeds), switch, and sign out of one account behind a confirmation. Signing out of the current
  account switches to another one if there is one.
- Switching reloads every screen for the new account: one observable change that all feature
  stores already react to (see how `AccountStore` publishes login changes), with per-account
  caches (follow state, feed models, the Top Shelf snapshot) cleared.
- Cookies stay in the Keychain only. Nothing about an account is written to logs.

## Verification
- Unit tests with in-memory persistence: migration from the single login, add, switch, sign out,
  sign out of the current account, a failed or abandoned login leaves everything unchanged.
- UI tests with mocks: the account list, adding a second account through the mock login, switching
  and seeing the home screen reload with the other account's name, signing out.
- Screenshots of the account section in each state.
