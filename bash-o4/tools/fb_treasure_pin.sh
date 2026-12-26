#!/usr/bin/env bash
# fb_treasure_pin.sh — pin how many treasures MIMEcroft places at level start.
#
# print_map_once prints the board once per run, one `?` per treasure cell, so
# the board IS the placed count. The level places `$TREASURE_TOTAL` (10) — but
# copy-propagation used to fold `$TREASURE_TOTAL` through `$TREASURE` (7) when
# its HashSet iterated the shorter name first, the loop guard became
# `"$pt_t" -lt "7_TOTAL"`, and that build placed 7 and could never be finished.
# No frame check can see it: the treasure cells are not in frame 1.
#
# Usage: tools/fb_treasure_pin.sh [game-binary]
#   game-binary      a prebuilt MIMEcroft binary; the count is read from it.
#   BASH_O4_BIN=...  the compiler to build the game with when no binary is
#                    given (default ./target/release/bash-O4). The gate hands
#                    it the binary under test, so the fold that produces the
#                    board is the one being tested.
# Exits 0 on "== placed N/N ==", 1 on a mismatch (the board is printed).
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2
# Shared build step: one transient link failure under load must not turn the
# corpus red. See tools/fb_build_retry.sh for what is (and is not) retried.
. "$ROOT/tools/fb_build_retry.sh"

TOTAL=$(sed -n 's/^TREASURE_TOTAL=\([0-9][0-9]*\).*/\1/p' MIMEcroft_fb.sh | head -n 1)
if [ -z "$TOTAL" ]; then echo "FATAL: no TREASURE_TOTAL= line in MIMEcroft_fb.sh" >&2; exit 2; fi

OUT=$(mktemp -d /tmp/fb-treasure-pin.XXXXXX)
trap 'rm -rf "$OUT"' EXIT

if [ $# -ge 1 ] && [ -x "$1" ]; then
  BIN=$1
else
  COMPILER=${BASH_O4_BIN:-./target/release/bash-O4}
  [ -x "$COMPILER" ] || { echo "FATAL: no compiler at $COMPILER (build it, or set BASH_O4_BIN)" >&2; exit 2; }
  # The script as it ships: the map prints before the demo loop, and `--demo`
  # quits on its own 10 s wall clock (DEMO_FRAMES is only the safety cap), so
  # the run is short without editing the game to shorten it.
  echo "== build ($COMPILER) =="
  fb_build_retry "$COMPILER" "$OUT/cache" "$OUT/mimecroft_fb" MIMEcroft_fb.sh "$OUT/build.log" \
    || { echo "FATAL: build failed" >&2; exit 2; }
  BIN=$OUT/mimecroft_fb
fi

: > "$OUT/keys"
echo "== run =="
MIMECROFT_KEYS="$OUT/keys" timeout -k 5 600 "$BIN" --view 320x240 --demo \
  < /dev/null > "$OUT/run.log" 2>&1
RUN_RC=$?

# The board rows are the only `  …` lines made purely of cell glyphs.
BOARD=$(command grep -E '^  [.?#@]+$' "$OUT/run.log" || true)
if [ -z "$BOARD" ]; then
  echo "FATAL: no board printed (rc=$RUN_RC) — tail of the log:" >&2
  tail -n 20 "$OUT/run.log" >&2
  exit 2
fi

PLACED=$(printf '%s\n' "$BOARD" | tr -cd '?' | wc -c)

if [ "$PLACED" -eq "$TOTAL" ]; then
  echo "== placed $PLACED/$TOTAL =="
  exit 0
fi

echo "FAIL: placed $PLACED treasures, expected $TOTAL (rc=$RUN_RC)" >&2
printf '%s\n' "$BOARD" >&2
exit 1
