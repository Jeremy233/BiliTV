# Brief: cast

Find out whether BiliTV can receive casts from the Bilibili phone app, and build it if it can.
SPEC 6.22. This runs after the player is merged.

## You own
- `BiliTV/BiliTV/Features/Cast/` and `BiliTV/BiliTV/Services/Cast/` (new)
- `docs/design/cast-feasibility.md` (your findings)
- The smallest possible hooks in the app's root and in settings

## Step 1: feasibility, before writing the feature
Answer these with evidence and write them down in `docs/design/cast-feasibility.md`:

1. Discovery needs UDP multicast (SSDP). Which entitlement and privacy keys does tvOS require for
   sending and receiving multicast, can an app signed with a free personal team have them, and what
   happens without them? Use Apple's documentation, and prove the behaviour with a minimal test in
   the simulator. State clearly what can only be proven on the real Apple TV.
2. Which protocol does the phone app use to cast to a TV: plain DLNA (the phone sends a media URL),
   Bilibili's own TV protocol on top of it (the phone sends video ids and controls), or both? Work
   only from public descriptions of the protocols and from what you can observe by acting as a
   receiver yourself. Do not copy code from other clients (ATV-Bilibili-demo is GPL-2.0).
3. What would the receiver need to implement, and what cannot be verified without a phone?

If discovery cannot work for an app signed with a free team, stop after step 1 and report. Do not
build a feature that works only sometimes.

## Step 2: the receiver, only if step 1 says it can work
- The device announces itself as "BiliTV" on the local network while the app is in the foreground
  and the setting "允许手机投屏" is on. Nothing listens when the setting is off.
- A cast request plays through `PlayerCoordinator` with BiliTV's own player (danmaku, the quality
  the TV's account is entitled to). When the phone sends only a media URL, play that URL directly.
- The phone's pause, resume, seek, volume (ignore if tvOS does not allow it) and stop are honoured,
  and the receiver reports position and state back so the phone's progress bar follows.
- Requests from outside the local network are refused. No port stays open in the background.

## Verification
- Unit tests for message parsing and for the state machine.
- A controller script on the Mac (kept under `scripts/cast-test/`) that discovers the receiver in
  the simulator, starts a cast, pauses, seeks and stops, with assertions. Run it and report.
- Say exactly what remains to be tested with the user's phone and the real Apple TV, as steps the
  user can follow.
