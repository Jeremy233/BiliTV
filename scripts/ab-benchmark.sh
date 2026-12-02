#!/usr/bin/env bash
# Hourly BTR on/off A/B on the Mac, silent and window-less, to see when Bilibili's overseas
# CDN is slow on a single connection and how much BTR recovers.
#
#   scripts/ab-benchmark.sh [BV] [qn] [hours] [seconds-per-run]
#   defaults: BV19u8BzREBk 126 24 120
#
# Needs a login (`cd BiliKit && swift run bilikit-cli login`) and a release build of bili-play
# (`cd BiliPlayback && swift build -c release --product bili-play`).
# Results: $BILITV_AB_DIR (default ~/Library/Caches/bilitv-ab/<start time>/): one log per run
# plus summary.tsv. Logs stay outside the repo; they contain CDN host names, never signed URLs.
# Stop it: pkill -f ab-benchmark.sh
set -u

BV=${1:-BV19u8BzREBk}
QN=${2:-126}
HOURS=${3:-24}
SECS=${4:-120}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BIN="${BILI_PLAY:-$ROOT/BiliPlayback/.build/release/bili-play}"
OUT="${BILITV_AB_DIR:-$HOME/Library/Caches/bilitv-ab}/$(date +%Y%m%d-%H%M)"
mkdir -p "$OUT"
[ -x "$BIN" ] || { echo "missing $BIN — build it first" >&2; exit 1; }

TSV="$OUT/summary.tsv"
printf 'local_time\tbeijing_time\tbtr\tstartup_s\tplayed_s\tstalls\tstall_time_s\tbuf_min_s\tbuf_avg_s\tresult\n' > "$TSV"
echo "BV=$BV qn=$QN hours=$HOURS seconds=$SECS out=$OUT" > "$OUT/README.txt"

field() { grep -m1 -oE "$1" "$2" | grep -oE '[0-9]+(\.[0-9]+)?' | sed -n "${3:-1}p"; }

for ((h = 0; h < HOURS; h++)); do
  round_start=$(date +%s)
  if (( h % 2 )); then order="on off"; else order="off on"; fi   # alternate to cancel order effects
  for b in $order; do
    ts=$(date +%Y%m%d-%H%M%S)
    log="$OUT/$ts-btr-$b.log"
    # Hard timeout so one hung run can't stall the schedule.
    perl -e 'alarm shift; exec @ARGV' $((SECS + 180)) \
      "$BIN" "$BV" --qn "$QN" --seconds "$SECS" --headless --btr "$b" > "$log" 2>&1
    rc=$?
    startup=$(field 'startup: [0-9.]+' "$log"); startup=${startup:-never}
    played=$(field 'played to: [0-9.]+' "$log")
    stalls=$(field 'stalls: [0-9]+' "$log")
    stime=$(field 'stall time: ~[0-9]+' "$log")
    bmin=$(field 'min [0-9.]+ s' "$log"); bavg=$(field 'avg [0-9.]+ s' "$log")
    result=$([ $rc -eq 0 ] && echo ok || echo "fail($rc)")
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(date '+%F %H:%M')" "$(TZ=Asia/Shanghai date '+%H:%M')" \
      "$b" "$startup" "${played:-}" "${stalls:-}" "${stime:-}" "${bmin:-}" "${bavg:-}" "$result" >> "$TSV"
  done
  # Next round on the hour mark after this one started.
  wait_s=$(( round_start + 3600 - $(date +%s) ))
  (( h < HOURS - 1 && wait_s > 0 )) && sleep "$wait_s"
done
echo "done $(date)" >> "$OUT/README.txt"
