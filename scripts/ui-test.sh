#!/usr/bin/env bash
# Builds the app and the end-to-end tests (BiliTVUITests), runs them in a free simulator of the
# pool, then exports the screenshots the tests attached. Prints one line per test and the
# screenshot directory.
#
#   scripts/ui-test.sh [-only-testing <Class>[/<testMethod>]] [derived-data-dir]
#
#   scripts/ui-test.sh                                   # everything
#   scripts/ui-test.sh -only-testing SmokeTests          # one class
#   scripts/ui-test.sh -only-testing SmokeTests/testGalleryRoute
#
# The derived-data directory defaults to /private/tmp/claude-502/<checkout-folder-name>/dd (the
# same as sim-build.sh). Screenshots land next to it in ui-test-screenshots/<Class>.<test>/<name>.png.
# The build waits for a build slot and the run for a simulator (see sim-common.sh). Exit status is
# xcodebuild's.
set -uo pipefail
source "$(dirname "$0")/sim-common.sh"

only=()
if [ "${1:-}" = "-only-testing" ]; then
  only=(-only-testing "BiliTVUITests/$2")
  shift 2
fi
root="$(cd "$(dirname "$0")/.." && pwd)"
dd="${1:-/private/tmp/claude-502/$(basename "$root")/dd}"
work="$(dirname "$dd")"
result="$work/ui-test.xcresult"
shots="$work/ui-test-screenshots"
log="$work/ui-test.log"
mkdir -p "$dd"

cd "$root/BiliTV" || exit 1
xcodegen generate >/dev/null
rm -rf "$result" "$shots"

lock_take build "$BUILD_SLOTS"; build_lock="$LOCK_DIR"
xcodebuild build-for-testing -project BiliTV.xcodeproj -scheme BiliTV \
  -destination 'generic/platform=tvOS Simulator' -derivedDataPath "$dd" \
  COMPILER_INDEX_STORE_ENABLE=NO ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO >"$log" 2>&1
status=$?
lock_release "$build_lock"
if [ $status -ne 0 ]; then
  grep -E "error:" "$log" | sort -u | head -40
  echo "BUILD FAILED (full log: $log)" >&2
  exit $status
fi

sim_take || exit 1
xcodebuild test-without-building -project BiliTV.xcodeproj -scheme BiliTV \
  -destination "platform=tvOS Simulator,id=$SIM_UDID" -derivedDataPath "$dd" -resultBundlePath "$result" \
  COMPILER_INDEX_STORE_ENABLE=NO ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO \
  ${only[@]+"${only[@]}"} >>"$log" 2>&1
status=$?

grep -E "^Test Case .* (passed|failed)|error:|\*\* TEST" "$log" | sed -E "s|^Test Case '-\[BiliTVUITests\.([A-Za-z0-9_]+) ([A-Za-z0-9_]+)\]'|\1.\2|" | sort -u | head -80

if [ -d "$result" ]; then
  mkdir -p "$shots"
  if xcrun xcresulttool export attachments --path "$result" --output-path "$shots" >/dev/null 2>&1; then
    /usr/bin/python3 - "$shots" <<'PY'
import json, os, re, sys
shots = sys.argv[1]
manifest = os.path.join(shots, "manifest.json")
if os.path.exists(manifest):
    for test in json.load(open(manifest)):
        # "SmokeTests/testGalleryRoute()" -> "SmokeTests.testGalleryRoute"
        name = re.sub(r"\(\)$", "", test.get("testIdentifier", "test")).replace("/", ".")
        folder = os.path.join(shots, name)
        for item in test.get("attachments", []):
            source = os.path.join(shots, item.get("exportedFileName", ""))
            if not os.path.isfile(source):
                continue
            label = re.sub(r"_\d+_[0-9A-F-]{36}(\.\w+)$", r"\1", item.get("suggestedHumanReadableName", item["exportedFileName"]))
            os.makedirs(folder, exist_ok=True)
            os.replace(source, os.path.join(folder, label))
PY
  fi
  echo "screenshots: $shots"
fi
echo "log: $log"
exit $status
