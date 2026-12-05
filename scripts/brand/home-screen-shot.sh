#!/usr/bin/env bash
# Installs a built app in a free simulator of the pool and takes a 1920x1080 screenshot of the Home
# Screen, to see the app icon among the others. The app is not launched, so the Home Screen stays in
# front. Focus stays where it was: moving it to the icon needs the remote (a UI test).
#
#   app=$(scripts/sim-build.sh | tail -1)
#   scripts/brand/home-screen-shot.sh "$app" /tmp/home.png
set -euo pipefail
source "$(dirname "$0")/../sim-common.sh"

if [ $# -ne 2 ]; then
  echo "usage: scripts/brand/home-screen-shot.sh <BiliTV.app> <out.png>" >&2
  exit 2
fi
app="$1"; out="$2"
mkdir -p "$(dirname "$out")"

# Called in a tested context: with `set -e` active, sim_take stops at its lookup instead of creating
# a pool simulator that does not exist yet.
sim_take || { echo "no simulator from the pool" >&2; exit 1; }
xcrun simctl bootstatus "$SIM_UDID" -b >/dev/null
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")"
xcrun simctl terminate "$SIM_UDID" "$bundle_id" >/dev/null 2>&1 || true
xcrun simctl install "$SIM_UDID" "$app"
# Give the Home Screen time to pick up the new icon.
sleep 4
xcrun simctl io "$SIM_UDID" screenshot --type=png "$out" >/dev/null 2>&1
echo "$out"
