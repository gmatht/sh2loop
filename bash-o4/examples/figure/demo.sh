#!/usr/bin/env bash
# demo.sh — build figure.sh with bash-O4 and dump deterministic frame sheets.
#
#   ./demo.sh                     evidence into examples/figure/evidence
#   ./demo.sh --out /tmp/fig      choose another output directory
#   ./demo.sh --driver ../../target/release/bash-O4
#   ./demo.sh --no-png            leave the PPMs only
#
# No window is opened: the program draws through fb_open/fb_tris and writes
# P6 PPMs with fb_dump_ppm, the project's headless fb0 path.
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)      # bash-o4/
OUT=$HERE/evidence
DRIVER=""
PNG=1

while [ "${1:-}" != "" ]; do
  case $1 in
    --out)    OUT=$2; shift; shift ;;
    --driver) DRIVER=$2; shift; shift ;;
    --no-png) PNG=0; shift ;;
    -h|--help)
      sed -n '2,13p' "$0"; exit 0 ;;
    *) echo "demo.sh: unknown argument $1" >&2; exit 2 ;;
  esac
done

if [ "$DRIVER" = "" ]; then
  if [ -x "$ROOT/target/release/bash-O4" ]; then
    DRIVER=$ROOT/target/release/bash-O4
  else
    DRIVER=$ROOT/target/debug/bash-O4
  fi
fi
[ -x "$DRIVER" ] || { echo "demo.sh: no bash-O4 at $DRIVER" >&2; exit 1; }

mkdir -p "$OUT" || exit 1
BIN=$OUT/figure
echo "driver: $DRIVER"
echo "build : $DRIVER -o $BIN $HERE/figure.sh"
"$DRIVER" -o "$BIN" "$HERE/figure.sh" || exit 1

# 5 phases per cycle. turn (non-cyclic) spans 0..90 deg; walk/crawl span
# 0..0.8 of the loop; walkturn spans 0..0.8 with the yaw ramp.
run() {
  name=$1; shift
  echo "render: $BIN $* --out $OUT/$name.ppm"
  "$BIN" "$@" --out "$OUT/$name.ppm" || exit 1
  if [ "$PNG" -eq 1 ] && command -v pnmtopng >/dev/null 2>&1; then
    pnmtopng "$OUT/$name.ppm" > "$OUT/$name.png" 2>/dev/null || true
  fi
}

run walk     --anim walk     --frames 5
run crawl    --anim crawl    --frames 5
run turn     --anim turn     --frames 5
run walkturn --anim walkturn --frames 5
run poses    --pose 30       # neutral pose at the default 3/4 view
run flash    --anim walk --frames 5 --flash   # muzzle flash decays over the sheet

# Determinism: same params, same bytes. Re-run the walk sheet and compare.
"$BIN" --anim walk --frames 5 --out "$OUT/.walk-again.ppm" >/dev/null 2>&1 || exit 1
if cmp -s "$OUT/walk.ppm" "$OUT/.walk-again.ppm"; then
  echo "determinism: walk.ppm == walk-again.ppm (byte-identical)"
else
  echo "determinism: MISMATCH between two identical runs" >&2
  exit 1
fi
rm -f "$OUT/.walk-again.ppm"
( cd "$OUT" && sha256sum *.ppm > SHA256SUMS )
echo
echo "frames in $OUT:"
ls -l "$OUT"/*.ppm "$OUT"/*.png 2>/dev/null
