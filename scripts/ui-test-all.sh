#!/usr/bin/env bash
# Runs every end-to-end test class, spread over the simulator pool: one build, then one test run
# per simulator, each with its share of the classes. For the whole suite before a merge or a
# release; while working on one feature use scripts/ui-test.sh -only-testing <Class>.
#
#   scripts/ui-test-all.sh [derived-data-dir]
#
# Prints one line per test, then the totals. Screenshots land next to the derived-data directory in
# ui-test-screenshots/<Class>.<test>/<name>.png, logs in ui-test-all-<n>.log. Exit status is 0 only
# when every test passed.
set -uo pipefail
source "$(dirname "$0")/sim-common.sh"

root="$(cd "$(dirname "$0")/.." && pwd)"
dd="${1:-/private/tmp/claude-502/$(basename "$root")/dd}"
work="$(dirname "$dd")"
shots="$work/ui-test-screenshots"
mkdir -p "$dd"

cd "$root/BiliTV" || exit 1
xcodegen generate >/dev/null
rm -rf "$shots" "$work"/ui-test-all-*.xcresult "$work"/ui-test-all-*.log

lock_take build "$BUILD_SLOTS"; build_lock="$LOCK_DIR"
xcodebuild build-for-testing -project BiliTV.xcodeproj -scheme BiliTV \
  -destination 'generic/platform=tvOS Simulator' -derivedDataPath "$dd" \
  COMPILER_INDEX_STORE_ENABLE=NO ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO >"$work/ui-test-all-build.log" 2>&1
status=$?
lock_release "$build_lock"
if [ $status -ne 0 ]; then
  grep -E "error:" "$work/ui-test-all-build.log" | sort -u | head -40
  echo "BUILD FAILED (full log: $work/ui-test-all-build.log)" >&2
  exit $status
fi
xctestrun="$(ls "$dd"/Build/Products/*.xctestrun 2>/dev/null | head -1)"
[ -n "$xctestrun" ] || { echo "no .xctestrun file under $dd/Build/Products" >&2; exit 1; }

classes=($(grep -rhoE "class [A-Za-z0-9_]+ *: *BiliTVTestCase" "$root/BiliTV/BiliTVUITests" \
  | sed -E 's/class ([A-Za-z0-9_]+).*/\1/' | sort -u))
shards=$SIM_POOL_SIZE
echo "${#classes[@]} test classes over $shards simulators"

# The classes that play video the whole time share one simulator, one after the other: the
# simulator decodes video in software, and two of them at once starve each other. MotionTests
# opens the player too, and its walks are timed.
playback=() others=()
for class in "${classes[@]}"; do
  case "$class" in
    PlayerTests|LiveRoomTests|SponsorSkipPlayerTests|DanmakuMaskTests|MotionTests) playback+=("$class") ;;
    *) others+=("$class") ;;
  esac
done

for ((shard = 0; shard < shards; shard++)); do
  (
    # A subshell does not inherit the trap that releases locks.
    HELD_LOCKS=()
    trap _release_all_locks EXIT
    only=()
    if [ "$shards" -eq 1 ]; then
      for class in "${classes[@]}"; do only+=(-only-testing "BiliTVUITests/$class"); done
    elif [ "$shard" -eq 0 ]; then
      for class in ${playback[@]+"${playback[@]}"}; do only+=(-only-testing "BiliTVUITests/$class"); done
    else
      for ((i = 0; i < ${#others[@]}; i++)); do
        [ $((i % (shards - 1))) -eq $((shard - 1)) ] && only+=(-only-testing "BiliTVUITests/${others[$i]}")
      done
    fi
    [ ${#only[@]} -gt 0 ] || exit 0
    sim_take || exit 1
    result="$work/ui-test-all-$shard.xcresult"
    xcodebuild test-without-building -xctestrun "$xctestrun" \
      -destination "platform=tvOS Simulator,id=$SIM_UDID" -resultBundlePath "$result" \
      "${only[@]}" >"$work/ui-test-all-$shard.log" 2>&1
    [ -d "$result" ] && export_screenshots "$result" "$shots/.shard-$shard"
  ) &
done
wait

# One screenshot folder for all shards.
for part in "$shots"/.shard-*; do
  [ -d "$part" ] || continue
  for folder in "$part"/*/; do [ -d "$folder" ] && mv "$folder" "$shots/"; done
  rm -rf "$part"
done

results="$(cat "$work"/ui-test-all-[0-9]*.log 2>/dev/null | grep -E "^Test Case .* (passed|failed)" \
  | sed -E "s|^Test Case '-\[BiliTVUITests\.([A-Za-z0-9_]+) ([A-Za-z0-9_]+)\]'|\1.\2|" | sort -u)"
echo "$results" | grep " failed" || true
passed=$(echo "$results" | grep -c " passed" || true)
failed=$(echo "$results" | grep -c " failed" || true)
cat "$work"/ui-test-all-[0-9]*.log 2>/dev/null | grep -E "error:" | grep -v "BLSXPCBacklight" | sort -u | head -40
echo "passed: $passed, failed: $failed"
echo "screenshots: $shots"
echo "logs: $work/ui-test-all-<n>.log"
[ "$failed" -eq 0 ] && [ "$passed" -gt 0 ]
