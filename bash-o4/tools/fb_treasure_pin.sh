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
# Usage: tools/fb_treasure_pin.sh [binary]
#   binary — a prebuilt MIMEcroft binary; built from MIMEcroft_fb.sh if absent.
# Exits 0 on "== placed N/N ==", 1 on a mismatch (the board is printed).
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2

TOTAL=$(sed -n 's/^TREASURE_TOTAL=\([0-9][0-9]*\).*/\1/p' MIMEcroft_fb.sh | head -n 1)
if [ -z "$TOTAL" ]; then echo "FATAL: no TREASURE_TOTAL= line in MIMEcroft_fb.sh" >&2; exit 2; fi

OUT=$(mktemp -d /tmp/fb-treasure-pin.XXXXXX)
trap 'rm -rf "$OUT"' EXIT

if [ $# -ge 1 ] && [ -x "$1" ]; then
  BIN=$1
else
  # The map prints before the demo loop, so a short frame cap is enough; the
  # trade-off is a copy of the script, differing only in DEMO_FRAMES.
  sed 's/^DEMO_FRAMES=1200/DEMO_FRAMES=120/' MIMEcroft_fb.sh > "$OUT/game.sh"
  echo "== build =="
  ./target/release/bash-O4 --cache-dir "$OUT/cache" -o "$OUT/mimecroft_fb" "$OUT/game.sh" \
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
