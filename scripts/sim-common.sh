#!/usr/bin/env bash
# Shared by sim-build.sh, sim-shot.sh and ui-test.sh. Several checkouts build and test at the same
# time on one machine, so two things are rationed here:
#
#   build slots   at most BUILD_SLOTS xcodebuild builds run at once (memory)
#   simulators    a pool of SIM_POOL_SIZE simulators, each used by one script at a time
#
# Source this file, then:
#
#   lock_take build "$BUILD_SLOTS"; build_lock="$LOCK_DIR"   # waits for a free build slot
#   …build…
#   lock_release "$build_lock"
#
#   sim_take                                                 # waits for a free simulator, sets SIM_UDID
#
# Everything still held is released when the calling script exits. A lock whose owner process is
# gone (a killed run) is taken over, so nothing has to be cleaned up by hand.

SIM_POOL_SIZE="${BILITV_SIM_POOL_SIZE:-3}"
BUILD_SLOTS="${BILITV_BUILD_SLOTS:-3}"
SIM_POOL_PREFIX="BiliTV Pool"
SIM_DEVICE_TYPE="com.apple.CoreSimulator.SimDeviceType.Apple-TV-4K-4th-generation-1080p"
LOCK_ROOT="/private/tmp/claude-502/bilitv-locks"

HELD_LOCKS=()

_release_all_locks() {
  local dir
  for dir in ${HELD_LOCKS[@]+"${HELD_LOCKS[@]}"}; do rm -rf "$dir" 2>/dev/null || true; done
}
trap _release_all_locks EXIT

# Takes the first free lock among "<kind>-1" … "<kind>-<count>", waiting while all are held.
# Sets LOCK_DIR (pass it to lock_release) and LOCK_INDEX (1…count).
lock_take() {
  local kind="$1" count="$2" i dir owner
  mkdir -p "$LOCK_ROOT"
  while true; do
    for ((i = 1; i <= count; i++)); do
      dir="$LOCK_ROOT/$kind-$i"
      if mkdir "$dir" 2>/dev/null; then
        echo $$ >"$dir/pid"
        LOCK_DIR="$dir"; LOCK_INDEX=$i
        HELD_LOCKS+=("$dir")
        return 0
      fi
      owner="$(cat "$dir/pid" 2>/dev/null || true)"
      if [ -n "$owner" ]; then
        # The owner is gone: move its lock away (atomic, so only one waiter succeeds) and try again.
        if ! kill -0 "$owner" 2>/dev/null && mv "$dir" "$dir.dead.$$" 2>/dev/null; then
          rm -rf "$dir.dead.$$"
          i=$((i - 1))
        fi
      elif [ -d "$dir" ] && [ $(( $(date +%s) - $(stat -f %m "$dir" 2>/dev/null || date +%s) )) -gt 60 ]; then
        # No owner recorded for a minute: the run died between creating the lock and signing it.
        rm -rf "$dir"
        i=$((i - 1))
      fi
    done
    sleep 3
  done
}

lock_release() {
  local dir="$1" kept=() held
  rm -rf "$dir" 2>/dev/null || true
  for held in ${HELD_LOCKS[@]+"${HELD_LOCKS[@]}"}; do [ "$held" = "$dir" ] || kept+=("$held"); done
  HELD_LOCKS=(${kept[@]+"${kept[@]}"})
}

# Waits for a free simulator of the pool, creates it on first use, and sets SIM_UDID.
sim_take() {
  lock_take sim "$SIM_POOL_SIZE"
  local name="$SIM_POOL_PREFIX $LOCK_INDEX"
  SIM_UDID="$(_sim_udid "$name")"
  if [ -z "$SIM_UDID" ]; then
    if ! xcrun simctl create "$name" "$SIM_DEVICE_TYPE" >/dev/null 2>&1; then
      echo "cannot create simulator \"$name\"; install the tvOS simulator runtime in Xcode" >&2
      return 1
    fi
    SIM_UDID="$(_sim_udid "$name")"
  fi
  [ -n "$SIM_UDID" ]
}

# Prints the id of the simulator with this name, or nothing. Never fails: callers run under `set -e`.
_sim_udid() {
  xcrun simctl list devices available | grep -F "$1 (" | head -1 \
    | grep -oE '[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}' | head -1 || true
}

# Exports the screenshots a test run attached, as <dir>/<Class>.<test>/<name>.png.
export_screenshots() {  # <result bundle> <directory>
  local result="$1" shots="$2"
  mkdir -p "$shots"
  xcrun xcresulttool export attachments --path "$result" --output-path "$shots" >/dev/null 2>&1 || return 0
  /usr/bin/python3 - "$shots" <<'PY2'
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
PY2
}
