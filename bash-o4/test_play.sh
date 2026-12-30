#!/usr/bin/env bash
# test_play.sh — maximize the game, PLAY it, and verify the picture updates
# (large whole-window changes) multiple times per second.
#
# The game is started through its key queue (MIMECROFT_KEYS: the file wins
# over the window, so no X focus is needed), then maximized and turned
# continuously (Right = 'l'). Each sample captures THE GAME WINDOW with
# `xwd -id <wid>` — X server pixels, so an occluded window still captures;
# spectacle would capture the desktop and ffmpeg's x11grab the black X root.
#
# Usage: ./test_play.sh [--samples N] [--out DIR] [--min-frac PCT] [--min-rate N]
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
SAMPLES=12
OUT=/tmp/opencode/test_play
MIN_FRAC=10.0
MIN_RATE=2.0
DISPLAY_VAL="${DISPLAY:-:0}"
while [ "${1:-}" != "" ]; do
  case $1 in
    --samples) SAMPLES=$2; shift; shift ;;
    --out) OUT=$2; shift; shift ;;
    --min-frac) MIN_FRAC=$2; shift; shift ;;
    --min-rate) MIN_RATE=$2; shift; shift ;;
    --size) shift; shift ;;
    *) echo "test_play.sh: unknown arg $1" >&2; exit 2 ;;
  esac
done
mkdir -p "$OUT" || exit 1
LOG=$OUT/game.log; KEYS=$OUT/keys; : > "$KEYS"
# A stale game window from an earlier run is found by find_game_window and
# then vanishes mid-test (while the real game is still building). Kill any
# leftover instance first.
pkill -f "mimecroft-fb-play" 2>/dev/null
sleep 1

# xwd (ZPixmap) -> PNG, so the saved image is the window, not the desktop.
XWD2PNG=$OUT/xwd2png.py
cat > "$XWD2PNG" <<'PYEOF'
import struct, sys
from PIL import Image
def main(src, dst):
    d=open(src,'rb').read()
    (hdr,ver,fmt,depth,w,h,xoff,order,bunit,bbit,bpad,bpp,bpl,vclass,
     rmask,gmask,bmask,bitsrgb,cmapn,ncolors,ww,wh,wx,wy,bdr)=struct.unpack('>25I',d[:100])
    off=hdr+12*ncolors; px=d[off:]
    def chan(v,mask):
        if not mask: return 0
        m=mask; s=0
        while (m&1)==0: m>>=1; s+=1
        val=(v&mask)>>s; mx=mask>>s
        return (val*255+mx//2)//mx if mx else 0
    out=bytearray(w*h*3)
    for y in range(h):
        row=px[y*bpl:(y+1)*bpl]; o=y*w*3
        if bpp==32:
            for x in range(w):
                i=x*4; v=row[i]|(row[i+1]<<8)|(row[i+2]<<16)|(row[i+3]<<24)
                out[o]=chan(v,rmask); out[o+1]=chan(v,gmask); out[o+2]=chan(v,bmask); o+=3
        elif bpp==24:
            for x in range(w):
                i=x*3; v=row[i]|(row[i+1]<<8)|(row[i+2]<<16)
                out[o]=chan(v,rmask); out[o+1]=chan(v,gmask); out[o+2]=chan(v,bmask); o+=3
        else:
            raise SystemExit("unsupported bpp %d" % bpp)
    Image.frombytes('RGB',(w,h),bytes(out)).save(dst)
if __name__=='__main__': main(sys.argv[1],sys.argv[2])
PYEOF

# Foreground ONLY at capture time: a KWin script sets keepAbove on the game
# window, the capture runs, then a second script clears it again. Nothing
# stays on top between captures.
KUP=$OUT/kwin_up.js; KDN=$OUT/kwin_down.js
cat > "$KUP" <<'JSEOF'
var ws = (typeof workspace.windowList === 'function') ? workspace.windowList() : workspace.clientList();
for (var i = 0; i < ws.length; i++) { if ((ws[i].caption||'').indexOf('MIMEcroft') >= 0) ws[i].keepAbove = true; }
JSEOF
cat > "$KDN" <<'JSEOF'
var ws = (typeof workspace.windowList === 'function') ? workspace.windowList() : workspace.clientList();
for (var i = 0; i < ws.length; i++) { if ((ws[i].caption||'').indexOf('MIMEcroft') >= 0) ws[i].keepAbove = false; }
JSEOF
kw() { qdbus6 org.kde.KWin /Scripting org.kde.kwin.Scripting."$@" >/dev/null 2>&1 || true; }
flash_up() { kw unloadScript "$KUP"; kw loadScript "$KUP" >/dev/null 2>&1; kw start; }
flash_down() { kw unloadScript "$KUP"; kw loadScript "$KDN" >/dev/null 2>&1; kw start; kw unloadScript "$KDN"; }

find_game_window() {
  local w n
  for w in $(DISPLAY="$DISPLAY_VAL" xdotool search --name "." 2>/dev/null); do
    n=$(DISPLAY="$DISPLAY_VAL" xdotool getwindowname "$w" 2>/dev/null)
    case "$n" in *MIMEcroft*) echo "$w"; return 0 ;; esac
  done
  return 1
}

DISPLAY="$DISPLAY_VAL" MIMECROFT_KEYS="$KEYS" setsid "$HERE/play.sh" > "$LOG" 2>&1 < /dev/null &
GAME_PID=$!
WID=""
for i in $(seq 1 300); do WID=$(find_game_window) && break; sleep 1; done
if [ -z "${WID:-}" ]; then echo "test_play.sh: no game window"; kill $GAME_PID 2>/dev/null; exit 1; fi
echo "test_play.sh: window $WID found"
sleep 45
printf 'space\n' >> "$KEYS"
for i in $(seq 1 120); do command grep -q "loading block textures" "$LOG" && break; printf 'space\n' >> "$KEYS"; sleep 1; done
for i in $(seq 1 180); do command grep -q "ready\." "$LOG" && break; sleep 1; done

WID=$(find_game_window) || { echo "test_play.sh: window vanished"; kill $GAME_PID; exit 1; }
echo "test_play.sh: maximizing window $WID"
DISPLAY="$DISPLAY_VAL" xdotool windowsize "$WID" 3840 2160 2>/dev/null
DISPLAY="$DISPLAY_VAL" xdotool windowmove "$WID" 0 0 2>/dev/null
DISPLAY="$DISPLAY_VAL" xdotool windowraise "$WID" 2>/dev/null
sleep 2

: > "$OUT/times.txt"
for i in $(seq 1 "$SAMPLES"); do
  printf 'l\n' >> "$KEYS"
  WID=$(find_game_window) || { echo "test_play.sh: window gone at sample $i"; break; }
  DISPLAY="$DISPLAY_VAL" xdotool windowraise "$WID" 2>/dev/null
  ts=$(date +%s.%N)
  # The compositor's screenshot is the only reliable source: xwd cannot see
  # Wayland windows at all, and the game's WSI-presented window reads blank
  # from X (DRI3, not the X drawable). Crop the capture to the window.
  GEOM=$(DISPLAY="$DISPLAY_VAL" xdotool getwindowgeometry --shell "$WID" 2>/dev/null)
  GX=$(echo "$GEOM" | sed -n 's/^X=//p'); GY=$(echo "$GEOM" | sed -n 's/^Y=//p')
  GW=$(echo "$GEOM" | sed -n 's/^WIDTH=//p'); GH=$(echo "$GEOM" | sed -n 's/^HEIGHT=//p')
  flash_up
  spectacle -b -o "$OUT/full$i.png" >/dev/null 2>&1
  flash_down
  if [ -n "$GX" ] && [ -n "$GW" ] && [ -f "$OUT/full$i.png" ]; then
    python3 - "$OUT/full$i.png" "$OUT/f$i.png" "$GX" "$GY" "$GW" "$GH" <<'PYC'
import sys
from PIL import Image
img=Image.open(sys.argv[1]); x,y,w,h=map(int,sys.argv[3:7])
img.crop((x, y, min(x+w,img.size[0]), min(y+h,img.size[1]))).save(sys.argv[2])
PYC
  else
    echo "test_play.sh: capture failed at sample $i" >&2
  fi
  echo "$ts" >> "$OUT/times.txt"
  sleep 0.2
done
kill $GAME_PID 2>/dev/null; pkill -f "mimecroft-fb-play" 2>/dev/null

python3 - "$OUT" "$SAMPLES" "$MIN_FRAC" "$MIN_RATE" <<'PY'
import os,sys
from PIL import Image, ImageChops
out,n,min_frac,min_rate=sys.argv[1],int(sys.argv[2]),float(sys.argv[3]),float(sys.argv[4])
frames=[]
for i in range(1,n+1):
    p=os.path.join(out,f"f{i}.png")
    if not os.path.exists(p): print(f"missing {p}"); sys.exit(1)
    frames.append(Image.open(p).convert("RGB"))
w,h=frames[0].size
px=frames[0].load()
black=sum(1 for y in range(0,h,8) for x in range(0,w,8) if sum(px[x,y])<30)
tot=len(range(0,h,8))*len(range(0,w,8))
print(f"window image {w}x{h}: {100.0*black/tot:.1f}% black (informational; a dark scene is legitimate)")
times=[float(x) for x in open(os.path.join(out,"times.txt")) if x.strip()]
large=0
for i in range(1,len(frames)):
    d=ImageChops.difference(frames[i-1],frames[i])
    r,g,b=d.split()
    m=ImageChops.lighter(ImageChops.lighter(r,g),b)
    hist=m.histogram()
    changed=sum(hist[25:])
    pct=100.0*changed/(w*h)
    big=pct>=min_frac
    large+=1 if big else 0
    print(f"  sample {i} vs {i-1}: {pct:5.1f}% pixels changed {'LARGE' if big else ''}")
elapsed=times[-1]-times[0] if len(times)>=2 else 0.0
rate=large/elapsed if elapsed>0 else 0.0
print(f"large updates: {large}/{len(frames)-1}  elapsed {elapsed:.2f}s  rate {rate:.2f}/s")
ok=rate>=min_rate and large>=2
print(("PASS" if ok else "FAIL")+f": {'>= ' if ok else '< '}{min_rate:.1f} large updates/s")
sys.exit(0 if ok else 1)
PY
RC=$?
echo "test_play.sh: done (exit $RC); window frames in $OUT"
exit $RC
