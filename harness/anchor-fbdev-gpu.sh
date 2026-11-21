#!/bin/bash
# Byte anchor for fbdev_gpu (the device-write lift).
#
# The observable is the device byte stream: the bytes a shell's
# `echo PAYLOAD > /dev/fb0/VERB` puts on the device, versus the bytes the
# generated C puts there — through the lifted `fb_*` dispatch, through the
# GpuOp fallback write, or through the plain file write when the shape is
# refused. The bash side runs the same program with the device root
# substituted to a FIFO-backed software device; the C side has the emitted
# path substituted to a directory and is linked against the harness software
# device (harness/fbdev-soft), whose `fb_*` primitives write payload + "\n"
# to FB_SOFT_SINK. stdout and the exit status are compared too.
#
# Shape classes:
#   lifted  — the write became a GpuOp: either the C call (`fb_blocks(...)`)
#             or, for a verb with no fb_* primitive, the GpuOp fallback
#             (`fputs(...); fputc('\n', _f)` — the terminator is the point).
#   refused — the shape is not a device line this pass can name (printf,
#             an echo option, an interpolated path): no fb_* call, no
#             fallback marker, the plain write still byte-identical.
#   disabled — SH2_TRANSFORMS=dead-store-elim: the lift never runs.
#
# The EMPTY payload shape is included: `echo "" > /dev/fb0/blocks` is one
# "\n" line on the device (the defect the batch rung measured).
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CLI=$ROOT/otranspilerl/target/debug/otranspilerl-cli
SOFT=$ROOT/harness/fbdev-soft
D=$(mktemp -d "${TMPDIR:-/tmp}/fbg-anchor.XXXXXX")
PASS=0; FAIL=0

ok()  { echo "PASS $*"; PASS=$((PASS+1)); }
bad() { echo "FAIL $*"; FAIL=$((FAIL+1)); }

mkdev() { # devdir — one fifo, every verb path a symlink to it
  mkdir -p "$1"
  mkfifo "$1/fifo"
  for v in blocks overlay overlay_flash depthmask call; do ln -sf fifo "$1/$v"; done
  mkdir -p "$1/uniform/1f"
  ln -sf ../../fifo "$1/uniform/1f/uCamYaw"
}

start_dev() { # devdir log -> pid  (collector: own stdout NOT the pipe)
  : > "$2"
  ( while :; do cat "$1/fifo" >> "$2" 2>/dev/null; done ) >/dev/null 2>&1 &
  echo $!
}

stop_dev() { # pid
  sleep 0.1
  pkill -P "$1" 2>/dev/null
  kill "$1" 2>/dev/null
  wait "$1" 2>/dev/null
  return 0
}

dev_run() { # devdir log out err cmd...
  local dev=$1 log=$2 out=$3 err=$4; shift 4
  local rp; rp=$(start_dev "$dev" "$log")
  "$@" > "$out" 2> "$err"; RC=$?
  stop_dev "$rp"
}

gen() { # target src out [transforms]
  SH2_TRANSFORMS="${4:-}" OTRANSPILER_ROOT=$ROOT "$CLI" --target "$1" "$2" > "$3" 2> "$3.err"
}

same() { # label a b
  if cmp -s "$2" "$3"; then return 0; fi
  bad "$1: differ"; echo "  --- $2"; od -An -c "$2" | head -3; echo "  --- $3"; od -An -c "$3" | head -3
  return 1
}

# c_bytes <dir> <sink> -> file with the device bytes + the shim's stream
c_bytes() {
  { find "$1" -type f | sort | while read -r f; do cat "$f"; done; cat "$2" 2>/dev/null; } > "$3"
}

shape() { # name class transforms marker src args...
  local name=$1 class=$2 transforms=$3 marker=$4 src=$5; shift 5
  local w=$D/$name; rm -rf "$w"; mkdir -p "$w"
  local bdev=$w/bdev cdev=$w/cdev
  mkdev "$bdev"; mkdev "$cdev"

  sed "s#/dev/fb0#$bdev#g" "$src" > "$w/p.sh"
  dev_run "$bdev" "$w/bashdev" "$w/bashout" "$w/basherr" bash "$w/p.sh" "$@"
  local brc=$RC

  if ! gen c "$src" "$w/p.c" "$transforms"; then bad "$name: C transpile failed"; head -3 "$w/p.c.err"; return; fi
  # the transform's decision is already made; move the path to an observable dir
  sed -i "s#/dev/fb0#$cdev#g" "$w/p.c"
  if ! cc "$w/p.c" "$SOFT/fbdev_soft.c" -I"$SOFT" -lm -lgmp -o "$w/bin" 2> "$w/cc"; then
    bad "$name: C did not build"; head -3 "$w/cc"; return
  fi
  dev_run "$cdev" "$w/cdevlog" "$w/cout" "$w/cerr" env FB_SOFT_SINK="$w/sink" "$w/bin" "$@"
  local crc=$RC
  { cat "$w/cdevlog"; cat "$w/sink" 2>/dev/null; } > "$w/cdev.bin"

  local good=1
  same "$name device" "$w/bashdev" "$w/cdev.bin" || good=0
  same "$name stdout" "$w/bashout" "$w/cout" || good=0
  [ "$brc" = "$crc" ] || { bad "$name: exit bash=$brc c=$crc"; good=0; }

  local calls fallbacks
  calls=$(command grep -c 'fb_blocks(\|fb_overlay(\|fb_overlay_flash(' "$w/p.c")
  fallbacks=$(command grep -cF "fputc('\\n', _f)" "$w/p.c")
  case "$class" in
    lifted-call)  [ "$calls" = 1 ] || { bad "$name: $calls fb_ calls, expected 1"; good=0; } ;;
    lifted-fall)  [ "$calls" = 0 ] && [ "$fallbacks" = 1 ] \
                    || { bad "$name: calls=$calls fallbacks=$fallbacks, expected 0/1"; good=0; } ;;
    refused|disabled) [ "$calls" = 0 ] && [ "$fallbacks" = 0 ] \
                    || { bad "$name: calls=$calls fallbacks=$fallbacks, expected 0/0"; good=0; } ;;
  esac
  if [ -n "$marker" ]; then
    local m; m=$(command grep -cF -- "$marker" "$w/p.c")
    [ "$m" = 1 ] || { bad "$name: marker '$marker' found $m times"; good=0; }
  fi

  # the Perl backend never lifts a device write: same plain write, no fb_ call
  if ! gen perl "$src" "$w/p.pl" "$transforms"; then bad "$name: perl transpile failed"; return; fi
  local pdev=$w/pdev; mkdev "$pdev"
  sed -i "s#/dev/fb0#$pdev#g" "$w/p.pl"
  dev_run "$pdev" "$w/pdev.bin" "$w/pout" "$w/perr" perl "$w/p.pl" "$@"
  local prc=$RC
  same "$name perl-device" "$w/bashdev" "$w/pdev.bin" || good=0
  same "$name perl-stdout" "$w/bashout" "$w/pout" || good=0
  [ "$brc" = "$prc" ] || { bad "$name: exit perl=$prc"; good=0; }
  local pcalls; pcalls=$(command grep -c 'fb_blocks(\|fb_overlay(' "$w/p.pl")
  [ "$pcalls" = 0 ] || { bad "$name: perl lifted an fb write"; good=0; }

  [ $good -eq 1 ] && ok "$name ($class) device=$(od -An -c "$w/cdev.bin" | tr -s ' ' | head -1)"
}

# ── sources ────────────────────────────────────────────────────────────────
cat > "$D/lift3.sh" <<'SRC'
echo "bg"  > /dev/fb0/blocks
echo "blk" > /dev/fb0/blocks
echo "hud" > /dev/fb0/blocks
SRC
cat > "$D/lift2.sh" <<'SRC'
echo "$1" > /dev/fb0/blocks
echo "$2" > /dev/fb0/blocks
SRC
cat > "$D/empty.sh" <<'SRC'
echo "" > /dev/fb0/blocks
SRC
cat > "$D/depth.sh" <<'SRC'
echo "1" > /dev/fb0/depthmask
SRC
cat > "$D/uniform.sh" <<'SRC'
echo "1" > /dev/fb0/uniform/1f/uCamYaw
SRC
cat > "$D/printf.sh" <<'SRC'
printf 'x' > /dev/fb0/blocks
SRC
cat > "$D/opt.sh" <<'SRC'
echo -n > /dev/fb0/blocks
SRC
cat > "$D/interp.sh" <<'SRC'
DEV=/dev/fb0
echo "y" > $DEV/blocks
SRC

# lifted through the C call
shape lift3   lifted-call ""          'fb_blocks("bg\nblk\nhud")' "$D/lift3.sh"
shape lift2   lifted-call ""          ''                         "$D/lift2.sh" one two
shape empty   lifted-call ""          'fb_blocks("")'            "$D/empty.sh"
# lifted, no fb_* primitive for the verb: the GpuOp fallback writes the line
shape depth   lifted-fall ""          ''                         "$D/depth.sh"
shape uniform lifted-fall ""          ''                         "$D/uniform.sh"
# refused by the lift: the plain write is still byte-identical
shape printf  refused     ""          ''                         "$D/printf.sh"
shape opt     refused     ""          ''                         "$D/opt.sh"
shape interp  refused     ""          ''                         "$D/interp.sh"
# the transform is disabled entirely
shape disabled disabled   dead-store-elim ''                     "$D/lift3.sh"

echo "ANCHOR pass=$PASS fail=$FAIL  (dir $D)"
[ "$FAIL" -eq 0 ]
