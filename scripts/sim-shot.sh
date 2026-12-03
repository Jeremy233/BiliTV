#!/usr/bin/env bash
# Installs a built app in the shared tvOS simulator, launches it with the given arguments, waits,
# takes a 1920x1080 screenshot and terminates the app.
#
#   scripts/sim-shot.sh <BiliTV.app> <out.png> <seconds> -- <launch arguments…>
#
#   app=$(scripts/sim-build.sh | tail -1)
#   scripts/sim-shot.sh "$app" /private/tmp/claude-502/me/home.png 15 -- -useMocks
#   scripts/sim-shot.sh "$app" /private/tmp/claude-502/me/gallery.png 15 -- -useMocks -route gallery
#
# All agents share one simulator, so the script holds a global lock from install to screenshot.
# tvOS shows the sidebar open for about the first ten seconds after launch, then closes it and puts
# focus on the first item of the screen: wait 3-8 seconds to see the open sidebar, 15 or more to see
# the screen with focus in it. Remote presses cannot be sent from this script; use scripts/ui-test.sh
# when you need to move focus or press buttons.
set -euo pipefail
source "$(dirname "$0")/sim-common.sh"

if [ $# -lt 3 ]; then
  echo "usage: scripts/sim-shot.sh <BiliTV.app> <out.png> <seconds> -- <launch arguments…>" >&2
  exit 2
fi
app="$1"; out="$2"; wait_seconds="$3"; shift 3
if [ "${1:-}" = "--" ]; then shift; fi
mkdir -p "$(dirname "$out")"

sim_find
sim_lock
xcrun simctl bootstatus "$SIM_UDID" -b >/dev/null
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")"
xcrun simctl terminate "$SIM_UDID" "$bundle_id" >/dev/null 2>&1 || true
xcrun simctl install "$SIM_UDID" "$app"
xcrun simctl launch "$SIM_UDID" "$bundle_id" "$@" >/dev/null
sleep "$wait_seconds"
xcrun simctl io "$SIM_UDID" screenshot --type=png "$out" >/dev/null 2>&1
xcrun simctl terminate "$SIM_UDID" "$bundle_id" >/dev/null 2>&1 || true
echo "$out"
