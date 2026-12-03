#!/usr/bin/env bash
# Shared by sim-shot.sh and ui-test.sh: one simulator, used by one script at a time.
# Source this file, then call `sim_lock` and use "$SIM_UDID".

SIM_DEVICE_NAME="Apple TV 4K (4th generation) (at 1080p)"
SIM_LOCK="/private/tmp/claude-502/bilitv-sim.lock"

# Finds the shared simulator and sets SIM_UDID.
sim_find() {
  SIM_UDID="$(xcrun simctl list devices available | grep -F "$SIM_DEVICE_NAME (" | head -1 \
    | grep -oE '[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}' | head -1)"
  if [ -z "$SIM_UDID" ]; then
    echo "simulator \"$SIM_DEVICE_NAME\" not found; install the tvOS simulator runtime in Xcode" >&2
    return 1
  fi
}

# Waits for the global lock and releases it when the calling script exits. A lock older than
# 30 minutes is treated as abandoned.
sim_lock() {
  mkdir -p "$(dirname "$SIM_LOCK")"
  until mkdir "$SIM_LOCK" 2>/dev/null; do
    if [ -d "$SIM_LOCK" ] && [ $(( $(date +%s) - $(stat -f %m "$SIM_LOCK") )) -gt 1800 ]; then
      rmdir "$SIM_LOCK" 2>/dev/null || true
      continue
    fi
    sleep 3
  done
  trap 'rmdir "$SIM_LOCK" 2>/dev/null || true' EXIT
}
