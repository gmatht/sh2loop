#!/usr/bin/env bash
# test_max.sh — start the game (play.sh), wait for the game window and a
# few rendered frames, maximize the window, then capture the game
# window's region (the screen capture is cropped to the window's
# rectangle) and verify it is not blank.
#
# Usage:
#   ./test_max.sh [--size WxH] [--out PNG] [--wait N]
#
# Requires: xdotool, ffmpeg, python3+PIL, DISPLAY (main display).
# No window is activated (no focus stealing): the maximize uses
# xdotool windowsize/windowmove, and the capture is taken from the
# screen region (the game window is mapped there).
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
SIZE=1920x1080
OUT=/tmp/opencode/test_max.png
WAIT=45
DISPLAY_VAL="${DISPLAY:-:0}"

while [ "${1:-}" != "" ]; do
  case $1 in
    --size) SIZE=$2; shift; shift ;;
    --out)  OUT=$2; shift; shift ;;
    --wait) WAIT=$2; shift; shift ;;
    *) echo "test_max.sh: unknown arg $1" >&2; exit 2 ;;
  esac
done

LOG=/tmp/opencode/test_max.log

# Find the game window: any X window whose name contains "MIMEcroft".
find_game_window() {
  local w n
  for w in $(DISPLAY="$DISPLAY_VAL" xdotool search --name "." 2>/dev/null); do
    n=$(DISPLAY="$DISPLAY_VAL" xdotool getwindowname "$w" 2>/dev/null)
    case "$n" in
      *MIMEcroft*) echo "$w"; return 0 ;;
    esac
  done
  return 1
}

# Start the game via play.sh (indefinite — no --fps-live). The game's
# documented scripted-input path is the key queue (MIMECROFT_KEYS): the
# file is read before the window, and the FILE WINS, so starting the game
# needs no X focus at all.
KEYS=/tmp/opencode/test_max_keys.$$
: > "$KEYS"
DISPLAY="$DISPLAY_VAL" MIMECROFT_KEYS="$KEYS" setsid "$HERE/play.sh" --size "$SIZE" > "$LOG" 2>&1 < /dev/null &
GAME_PID=$!

# Wait for the game window (it appears late, after transpile + load; allow
# time for play.sh to rebuild the game if the runtime sources changed).
WID=""
for i in $(seq 1 300); do
  WID=$(find_game_window) && break
  sleep 1
done
if [ -z "${WID:-}" ]; then
  echo "test_max.sh: no game window found"
  kill $GAME_PID 2>/dev/null
  exit 1
fi
echo "test_max.sh: window $WID found"

# Let the menu preview settle.
sleep "$WAIT"

# Start the game through the key queue. Re-append until the log says the
# menu has been left: the menu consumes the key only on its next poll, and
# the game truncates the queue once at startup, so the append must happen
# after the window exists.
printf 'space\n' >> "$KEYS"
for i in $(seq 1 120); do
  command grep -q "loading block textures" "$LOG" && break
  printf 'space\n' >> "$KEYS"
  sleep 1
done
# The texture load runs BEFORE the first game frame and contains no
# rb_present, so the window still shows the last menu card until it is
# done. Wait for "ready." before capturing.
for i in $(seq 1 180); do
  command grep -q "ready\." "$LOG" && break
  sleep 1
done

# Maximize: resize to 3840x2160 and move to origin (no activate).
echo "test_max.sh: maximizing window $WID to 3840x2160"
DISPLAY="$DISPLAY_VAL" xdotool windowsize "$WID" 3840 2160 2>/dev/null
DISPLAY="$DISPLAY_VAL" xdotool windowmove "$WID" 0 0 2>/dev/null
sleep 3

# Re-find the window (it may have been recreated) and get its geometry.
WID=$(find_game_window) || { echo "test_max.sh: window vanished"; kill $GAME_PID; exit 1; }
GEO=$(DISPLAY="$DISPLAY_VAL" xdotool getwindowgeometry --shell "$WID" 2>/dev/null)
X=$(echo "$GEO" | sed -n 's/^X=//p')
Y=$(echo "$GEO" | sed -n 's/^Y=//p')
GW=$(echo "$GEO" | sed -n 's/^WIDTH=//p')
GH=$(echo "$GEO" | sed -n 's/^HEIGHT=//p')
if [ -z "$X" ] || [ -z "$GW" ]; then
  echo "test_max.sh: could not get window geometry"
  kill $GAME_PID
  exit 1
fi
echo "test_max.sh: window geometry X=$X Y=$Y W=$GW H=$GH"

# Screen size.
read -r SW SH < <(DISPLAY="$DISPLAY_VAL" xdotool getdisplaygeometry 2>/dev/null)
if [ -z "${SW:-}" ]; then
  echo "test_max.sh: could not get screen size"
  kill $GAME_PID
  exit 1
fi

# Raise the game window (XRaiseWindow — no focus change) so it is not
# obscured by other windows, then capture the screen and crop to the
# window rectangle.
#
# The capture uses spectacle: ffmpeg's x11grab reads the X root window,
# which is black on this composited session, while spectacle captures the
# real screen. The game window is maximized to the primary screen at 0,0,
# where the spectacle image is 1:1 with the X coordinates.
DISPLAY="$DISPLAY_VAL" xdotool windowraise "$WID" 2>/dev/null
sleep 1
echo "test_max.sh: capturing screen ${SW}x${SH} and cropping to the window region"
TMP=$(mktemp /tmp/opencode/test_max_screen.XXXXXX.png)
if command -v spectacle >/dev/null 2>&1; then
  spectacle -b -o "$TMP" >/dev/null 2>&1
else
  DISPLAY="$DISPLAY_VAL" ffmpeg -y -f x11grab -video_size "${SW}x${SH}" \
    -i "${DISPLAY_VAL}+0,0" -frames:v 1 "$TMP" > /tmp/opencode/test_max_ffmpeg.log 2>&1
fi
if [ ! -s "$TMP" ]; then
  echo "test_max.sh: capture failed"; kill $GAME_PID; exit 1
fi

# Crop to the window region and analyze (black% + top-right 99x99).
python3 - "$TMP" "$OUT" "$X" "$Y" "$GW" "$GH" <<'PY'
import sys
from PIL import Image
src, dst = sys.argv[1], sys.argv[2]
x, y, w, h = int(sys.argv[3]), int(sys.argv[4]), int(sys.argv[5]), int(sys.argv[6])
img = Image.open(src).convert("RGB")
# Crop to the window rectangle, clamped to the image bounds.
box = (x, y, min(x + w, img.size[0]), min(y + h, img.size[1]))
img = img.crop(box)
w, h = img.size
img.save(dst)
total = w * h
black = sum(1 for p in img.getdata() if sum(p[:3]) < 30)
pct = 100.0 * black / total
print(f"test_max: captured window region {w}x{h}, black {pct:.1f}%")
fail = pct > 80
if w >= 99 and h >= 99:
    corner = [img.getpixel((px, py)) for py in range(h - 99, h) for px in range(w - 99, w)]
    cblack = sum(1 for p in corner if sum(p[:3]) < 30)
    print(f"test_max: top-right 99x99 of window: black {cblack}/{len(corner)} ({100*cblack/len(corner):.1f}%)")
    if cblack == len(corner):
        print("FAIL: top-right 99x99 of the window is entirely black")
        fail = True
if fail:
    print("FAIL: window appears blank")
    sys.exit(1)
print("PASS: window is not blank")
PY
RC=$?

# Stop the game.
kill $GAME_PID 2>/dev/null
pkill -f "mimecroft-fb-play" 2>/dev/null
rm -f "$TMP" "$KEYS"
echo "test_max.sh: done (exit $RC)"
exit $RC
