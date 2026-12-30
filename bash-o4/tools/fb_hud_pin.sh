#!/usr/bin/env bash
# fb_hud_pin.sh — pin that a rendered frame contains real HUD pixels.
#
# WHY. The HUD was missing in both GPU and CPU frames, but the old check
# counted any non-black pixel in the top 20% as HUD. Sky pixels passed that
# check, so the missing HUD was not detected.
#
# This pin renders one real first frame with the game binary, then runs the
# HUD/texture checker. The checker counts real HUD colour hits in the HUD
# rows (score/HP/ART labels and the bottom instruction row). It fails when
# those colours are absent.
#
# Usage: tools/fb_hud_pin.sh [game-binary]
#   game-binary   a prebuilt MIMEcroft binary; used when given.
#   BASH_O4_BIN=  compiler to build the game when no binary is given
#                 (default ./target/release/bash-O4).
# Exits 0 on pass, 1 on fail, 2 on setup error.
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2
# Shared build step: one transient link failure under load must not turn the
# corpus red. See tools/fb_build_retry.sh for what is (and is not) retried.
. "$ROOT/tools/fb_build_retry.sh"

# This pin is headless by contract (FB0_DEV=/dev/null, no viewer). A DISPLAY
# in the environment makes the game take the window path and present a black
# frame, which then reads as "no HUD" — an environment verdict, not a render
# one. Drop it before any run.
unset DISPLAY

OUT=$(mktemp -d /tmp/fb-hud-pin.XXXXXX)
trap 'rm -rf "$OUT"' EXIT

if [ $# -ge 1 ] && [ -x "$1" ]; then
  BIN=$1
else
  COMPILER=${BASH_O4_BIN:-./target/release/bash-O4}
  [ -x "$COMPILER" ] || { echo "FATAL: no compiler at $COMPILER (build it, or set BASH_O4_BIN)" >&2; exit 2; }
  echo "== build ($COMPILER) =="
  fb_build_retry "$COMPILER" "$OUT/cache" "$OUT/mimecroft_fb" MIMEcroft_fb.sh "$OUT/build.log" \
    || { echo "FATAL: build failed" >&2; exit 2; }
  BIN=$OUT/mimecroft_fb
fi

FRAME=$OUT/frame.ppm
echo "== render =="
FB0_DEV=/dev/null MIMECROFT_NATIVE=0 FB0_GEOM=320x240 \
  MIMECROFT_EXAMPLES="$PWD/examples" SH2_FB_CPU_ONLY=1 \
  timeout -k 5 120 "$BIN" --first-frame "$FRAME" < /dev/null > "$OUT/run.log" 2>&1
RUN_RC=$?
if [ ! -s "$FRAME" ]; then
  echo "FATAL: no frame written (rc=$RUN_RC)" >&2
  tail -n 20 "$OUT/run.log" >&2
  exit 2
fi

echo "== check (dumped PPM, default pixels path) =="
out=$(python3 "$ROOT/tools/check_frame_hud_tex.py" "$FRAME" 2>&1)
rc=$?
printf '%s\n' "$out"
if [ $rc -ne 0 ]; then
  echo "FAIL: HUD/texture check failed for rendered frame" >&2
  exit 1
fi
hits=$(printf '%s\n' "$out" | sed -n 's/.*hud_colour_hits=\([0-9][0-9]*\).*/\1/p' | head -n 1)
echo "== hud pin: dumped frame PASS (hud_colour_hits=${hits:-?}) =="

# The presented frame file (what a viewer / play.sh watches) must carry the
# HUD too. The old pixels present wrote world-only RFB_ROWS to RFB_PATH, so
# the dump passed while the file had 0 HUD pixels. Render again with
# FB0_DEV=a regular file and count strict HUD colours in the raw BGRX file.
echo "== render (default pixels path, presented file) =="
FB0_DEV="$OUT/frame.bin" MIMECROFT_NATIVE=0 FB0_GEOM=320x240 \
  MIMECROFT_EXAMPLES="$PWD/examples" SH2_FB_CPU_ONLY=1 \
  timeout -k 5 120 "$BIN" --first-frame "$OUT/frame2.ppm" < /dev/null > "$OUT/run2.log" 2>&1
if [ ! -s "$OUT/frame.bin" ]; then echo "FATAL: no presented frame file" >&2; exit 2; fi
file_hits=$(python3 - "$OUT/frame.bin" <<'PYEOF'
import sys
data=open(sys.argv[1],'rb').read(); w,h=320,240
colors=[(242,217,76),(89,229,102),(153,191,242),(178,178,178),(140,242,242),(115,217,217),(242,153,76),(217,217,217)]
def px(x,y):
 j=(y*w+x)*4; return (data[j+2],data[j+1],data[j])
c=sum(1 for y in list(range(int(h*0.04),int(h*0.16)))+list(range(int(h*0.88),int(h*0.99))) for x in range(w) if any(abs(px(x,y)[0]-t[0])<=35 and abs(px(x,y)[1]-t[1])<=35 and abs(px(x,y)[2]-t[2])<=35 for t in colors))
print(c)
PYEOF
)
echo "presented-file hud_colour_hits=$file_hits"
if [ "${file_hits:-0}" -le 40 ] 2>/dev/null; then echo "FAIL: presented frame file has no HUD (<=40 hits)" >&2; exit 1; fi

# Negative control: --first-frame-3d has no HUD by design. The strict checker
# must FAIL on it. If it passes, detection is broken (sky counted as HUD).
echo "== negative control (--first-frame-3d must fail) =="
FB0_DEV=/dev/null MIMECROFT_NATIVE=0 FB0_GEOM=320x240 \
  MIMECROFT_EXAMPLES="$PWD/examples" SH2_FB_CPU_ONLY=1 \
  timeout -k 5 120 "$BIN" --first-frame-3d "$OUT/frame3d.ppm" < /dev/null > "$OUT/run3.log" 2>&1
if python3 "$ROOT/tools/check_frame_hud_tex.py" "$OUT/frame3d.ppm" >"$OUT/neg.log" 2>&1; then
  echo "FAIL: negative control passed (checker would not catch a missing HUD)" >&2
  cat "$OUT/neg.log" >&2; exit 1
fi
echo "negative control correctly rejected a HUD-less frame"

# Blocks path (GPU when available): HUD must also be present.
echo "== render (blocks path) =="
FB0_DEV="$OUT/blocks.bin" MIMECROFT_NATIVE=0 FB0_GEOM=320x240 MIMECROFT_DRAW=blocks \
  MIMECROFT_EXAMPLES="$PWD/examples" SH2_FB_GPU=1 SH2_FB_PARITY=1 \
  SH2_FB_GPU_LIB="$PWD/target/release/libbash_o4.so" \
  timeout -k 5 120 "$BIN" --first-frame "$OUT/blocks.ppm" < /dev/null > "$OUT/run4.log" 2>&1
if [ ! -s "$OUT/blocks.ppm" ]; then echo "FATAL: no blocks frame written" >&2; tail -n 20 "$OUT/run4.log" >&2; exit 2; fi
bout=$(python3 "$ROOT/tools/check_frame_hud_tex.py" "$OUT/blocks.ppm" 2>&1) || { echo "$bout"; echo "FAIL: blocks HUD/texture check failed" >&2; exit 1; }
printf '%s\n' "$bout"
bhits=$(printf '%s\n' "$bout" | sed -n 's/.*hud_colour_hits=\([0-9][0-9]*\).*/\1/p' | head -n 1)
echo "== hud pin: PASS (dump hud_colour_hits=${hits:-?}, file hud_colour_hits=$file_hits, blocks hud_colour_hits=${bhits:-?}) =="
exit 0
