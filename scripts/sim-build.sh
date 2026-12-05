#!/usr/bin/env bash
# Builds the app for the tvOS simulator and prints the path of the built .app on the last line.
#
#   scripts/sim-build.sh [derived-data-dir]
#
# The derived-data directory defaults to /private/tmp/claude-502/<checkout-folder-name>/dd, so
# every worktree builds into its own directory. Settings keep the build small: no index store,
# one architecture, no code signing. A clean build takes about 400 MB. Only a few builds run at
# once on this machine; the script waits for a free build slot (see sim-common.sh).
set -euo pipefail
source "$(dirname "$0")/sim-common.sh"

root="$(cd "$(dirname "$0")/.." && pwd)"
dd="${1:-/private/tmp/claude-502/$(basename "$root")/dd}"
log="$dd/../sim-build.log"
mkdir -p "$dd"

cd "$root/BiliTV"
xcodegen generate >/dev/null

lock_take build "$BUILD_SLOTS"
if ! xcodebuild -project BiliTV.xcodeproj -scheme BiliTV -configuration Debug \
    -destination 'generic/platform=tvOS Simulator' -derivedDataPath "$dd" \
    COMPILER_INDEX_STORE_ENABLE=NO ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO \
    -quiet build >"$log" 2>&1; then
  grep -E "error:" "$log" | sort -u | head -40
  echo "BUILD FAILED (full log: $log)" >&2
  exit 1
fi

grep -E "warning:" "$log" | grep -v "^ " | sort -u | head -20 || true
echo "$dd/Build/Products/Debug-appletvsimulator/BiliTV.app"
