#!/bin/bash
# Byte + status anchor for fbdev_gpu_calls (the call-emission rewrite).
#
# The transform replaces a lifted GpuOp with the `fb_*` call the same program
# would make had it named the primitive directly. The observable is still the
# device byte stream (through harness/fbdev-soft) AND the shell status the
# statement leaves:
#
#   echo P > /dev/fb0/blocks   →  fb_blocks(P)         bytes P ++ "\n", status 0
#   echo swap > /dev/fb0/call  →  fb_present()         bytes "swap" ++ "\n", status 0
#
# Refused shapes keep the GpuOp fallback (the original file write), and a
# transform-disabled run leaves the plain write. Every shape runs bash (device
# root substituted to a FIFO-backed device) versus the compiled generated C on
# the harness software device, comparing device bytes, stdout and exit status,
# and again on Perl (which the transform never lifts: it is C-target gated).
#
# STATUS SHAPES. The lifted call's status is 0 (the redirect's). The FALLBACK
# leaves `_sh_rc` stale — measured for any device write without the lift
# (`false; echo x > /dev/fb0/blocks; echo $?` is 1 where bash is 0), and that
# backend gap exists for plain redirects too (`false; echo x > /tmp/f`), so it
# is pre-existing and out of this transform's reach. Status shapes therefore
# compare stdout on the C LIFTED path only; on Perl and on the transform-
# disabled path the mismatch is that known gap and is printed, not scored.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CLI=$ROOT/otranspilerl/target/debug/otranspilerl-cli
SOFT=$ROOT/harness/fbdev-soft
D=$(mktemp -d "${TMPDIR:-/tmp}/fbgc-anchor.XXXXXX")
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

shape() { # name class transforms mode marker src args...
  local name=$1 class=$2 transforms=$3 mode=$4 marker=$5 src=$6; shift 6
  local w=$D/$name; rm -rf "$w"; mkdir -p "$w"
  local bdev=$w/bdev cdev=$w/cdev
  mkdev "$bdev"; mkdev "$cdev"

  sed "s#/dev/fb0#$bdev#g" "$src" > "$w/p.sh"
  dev_run "$bdev" "$w/bashdev" "$w/bashout" "$w/basherr" bash "$w/p.sh" "$@"
  local brc=$RC

  if ! gen c "$src" "$w/p.c" "$transforms"; then bad "$name: C transpile failed"; head -3 "$w/p.c.err"; return; fi
  sed -i "s#/dev/fb0#$cdev#g" "$w/p.c"
  if ! cc "$w/p.c" "$SOFT/fbdev_soft.c" -I"$SOFT" -lm -lgmp -o "$w/bin" 2> "$w/cc"; then
    bad "$name: C did not build"; head -3 "$w/cc"; return
  fi
  dev_run "$cdev" "$w/cdevlog" "$w/cout" "$w/cerr" env FB_SOFT_SINK="$w/sink" "$w/bin" "$@"
  local crc=$RC
  { cat "$w/cdevlog"; cat "$w/sink" 2>/dev/null; } > "$w/cdev.bin"

  local good=1
  same "$name device" "$w/bashdev" "$w/cdev.bin" || good=0
  case "$mode" in
    both|c-only) same "$name stdout" "$w/bashout" "$w/cout" || good=0 ;;
    device-only) ;;
  esac
  [ "$brc" = "$crc" ] || { bad "$name: exit bash=$brc c=$crc"; good=0; }

  local wires presents fallbacks
  wires=$(command grep -c 'fb_blocks(\|fb_overlay(\|fb_overlay_flash(' "$w/p.c")
  presents=$(command grep -c 'fb_present()' "$w/p.c")
  fallbacks=$(command grep -cF "fputc('\\n', _f)" "$w/p.c")
  case "$class" in
    wire-call2) [ "$wires" = 2 ] && [ "$presents" = 0 ] && [ "$fallbacks" = 0 ] \
                 || { bad "$name: wire=$wires present=$presents fallback=$fallbacks, expected 2/0/0"; good=0; } ;;
    wire-call) [ "$wires" = 1 ] && [ "$presents" = 0 ] && [ "$fallbacks" = 0 ] \
                 || { bad "$name: wire=$wires present=$presents fallback=$fallbacks, expected 1/0/0"; good=0; } ;;
    present-call) [ "$wires" = 0 ] && [ "$presents" = 1 ] && [ "$fallbacks" = 0 ] \
                 || { bad "$name: wire=$wires present=$presents fallback=$fallbacks, expected 0/1/0"; good=0; } ;;
    refused|disabled) [ "$wires" = 0 ] && [ "$presents" = 0 ] \
                 || { bad "$name: wire=$wires present=$presents, expected none"; good=0; } ;;
  esac
  if [ -n "$marker" ]; then
    local m; m=$(command grep -cF -- "$marker" "$w/p.c")
    [ "$m" = 1 ] || { bad "$name: marker '$marker' found $m times"; good=0; }
  fi

  # Perl never lifts (the transform is C-target gated): same plain write
  if ! gen perl "$src" "$w/p.pl" "$transforms"; then bad "$name: perl transpile failed"; return; fi
  local pdev=$w/pdev; mkdev "$pdev"
  sed -i "s#/dev/fb0#$pdev#g" "$w/p.pl"
  dev_run "$pdev" "$w/pdev.bin" "$w/pout" "$w/perr" perl "$w/p.pl" "$@"
  local prc=$RC
  same "$name perl-device" "$w/bashdev" "$w/pdev.bin" || good=0
  case "$mode" in
    both) same "$name perl-stdout" "$w/bashout" "$w/pout" || good=0 ;;
    c-only|device-only)       if cmp -s "$w/bashout" "$w/pout"; then :; else
        echo "  note $name: perl stdout $(tr -d '\n' < "$w/pout") vs bash $(tr -d '\n' < "$w/bashout") — known fallback-status gap"
      fi ;;
  esac
  [ "$brc" = "$prc" ] || { bad "$name: exit perl=$prc"; good=0; }
  local pcalls; pcalls=$(command grep -c 'fb_blocks(\|fb_overlay(\|fb_present(' "$w/p.pl")
  [ "$pcalls" = 0 ] || { bad "$name: perl lifted a device call"; good=0; }

  [ $good -eq 1 ] && ok "$name ($class) device=$(od -An -c "$w/cdev.bin" | tr -s ' ' | head -1) stdout=$(tr '\n' ' ' < "$w/cout")"
}

# ── sources ────────────────────────────────────────────────────────────────
cat > "$D/blocks.sh" <<'SRC'
echo "x" > /dev/fb0/blocks
SRC
cat > "$D/pair.sh" <<'SRC'
echo "o" > /dev/fb0/overlay
echo "f" > /dev/fb0/overlay_flash
SRC
cat > "$D/swap.sh" <<'SRC'
echo swap > /dev/fb0/call
SRC
cat > "$D/swaprc.sh" <<'SRC'
false
echo swap > /dev/fb0/call
echo "rc=$?"
SRC
cat > "$D/blocksrc.sh" <<'SRC'
false
echo "x" > /dev/fb0/blocks
echo "rc=$?"
SRC
cat > "$D/clear.sh" <<'SRC'
echo "clear" > /dev/fb0/call
SRC
cat > "$D/depth.sh" <<'SRC'
echo "1" > /dev/fb0/depthmask
SRC
cat > "$D/uniform.sh" <<'SRC'
echo "1" > /dev/fb0/uniform/1f/uCamYaw
SRC
cat > "$D/param.sh" <<'SRC'
echo "$1" > /dev/fb0/blocks
SRC
cat > "$D/disabled.sh" <<'SRC'
false
echo swap > /dev/fb0/call
echo "rc=$?"
SRC

CALLS=fbdev-gpu,fbdev-gpu-calls
shape blocks   wire-call    "$CALLS" both        'fb_blocks("x")'        "$D/blocks.sh"
shape pair     wire-call2   "$CALLS" both        'fb_overlay_flash("f")' "$D/pair.sh"
shape param    wire-call    "$CALLS" both        'fb_blocks('            "$D/param.sh" one
shape swap     present-call "$CALLS" both        'fb_present()'          "$D/swap.sh"
shape swaprc   present-call "$CALLS" c-only      'fb_present()'          "$D/swaprc.sh"
shape blocksrc wire-call    "$CALLS" c-only      'fb_blocks("x")'        "$D/blocksrc.sh"
shape clear    refused      "$CALLS" both        ''                      "$D/clear.sh"
shape depth    refused      "$CALLS" both        ''                      "$D/depth.sh"
shape uniform  refused      "$CALLS" both        ''                      "$D/uniform.sh"
shape disabled disabled     dead-store-elim device-only ''              "$D/disabled.sh"

echo "ANCHOR pass=$PASS fail=$FAIL  (dir $D)"
[ "$FAIL" -eq 0 ]
