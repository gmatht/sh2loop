#!/bin/bash
# Byte anchor for fbdev_gpu_batch.
#
# The observable is the device byte stream: the bytes a shell's
# `echo PAYLOAD > /dev/fb0/VERB` puts on the fbdev device, versus the bytes
# the generated C's fb_* dispatches put on the harness software device
# (harness/fbdev-soft). The bash side runs the same program with the device
# root substituted to a writable FIFO-backed software device directory, so
# bash's writes execute for real; the C side keeps /dev/fb0 and is linked
# against the shim. stdout and the exit status are compared too.
#
# Shapes: lifted (a same-verb run became ONE fb_* call carrying the run's
# lines), refused (a break, a different verb, a single write — no merging,
# the calls are unchanged) and transform-disabled / no-match fall-throughs on
# BOTH backends that run here (C and Perl; the Perl backend never lifts fb
# writes, which the fall-through arm asserts).
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CLI=$ROOT/otranspilerl/target/debug/otranspilerl-cli
SOFT=$ROOT/harness/fbdev-soft
D=$(mktemp -d "${TMPDIR:-/tmp}/fbb-anchor.XXXXXX")
PASS=0; FAIL=0

ok()   { echo "PASS $*"; PASS=$((PASS+1)); }
bad()  { echo "FAIL $*"; FAIL=$((FAIL+1)); }

mkdev() {
  mkdir -p "$1"
  mkfifo "$1/fifo"
  for v in blocks overlay overlay_flash; do ln -sf fifo "$1/$v"; done
}

# Collector: a cat per writer generation, reopened until the run is over.
# Its OWN stdout must not be the $(...) pipe, or the command substitution
# waits for a process that never exits.
start_dev() { # devdir log -> pid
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

c_run() { # sink out err bin args...
  local sink=$1 out=$2 err=$3 bin=$4; shift 4
  FB_SOFT_SINK=$sink "$bin" "$@" > "$out" 2> "$err"; RC=$?
}

gen() { # target src -> out
  OTRANSPILER_ROOT=$ROOT "$CLI" --target "$1" "$2" > "$3" 2> "$3.err"
}

build_c() { # src bin
  gen c "$1" "$1.c" || return 1
  cc "$1.c" "$SOFT/fbdev_soft.c" -I"$SOFT" -lm -lgmp -o "$2" 2> "$1.cc"
}

same_file() { # label a b
  if cmp -s "$2" "$3"; then return 0; fi
  bad "$1: files differ"; echo "  --- $2"; od -An -c "$2" | head -4; echo "  --- $3"; od -An -c "$3" | head -4
  return 1
}

# one lifted/refused shape: original source for the C, substituted for bash
shape() { # name kind calls pattern src_bash src_c args...
  local name=$1 kind=$2 calls=$3 pattern=$4 bsrc=$5 csrc=$6; shift 6
  local dev=$D/$name.dev
  mkdev "$dev"
  sed "s#/dev/fb0#$dev#g" "$bsrc" > "$D/$name.bash.sh"
  dev_run "$dev" "$D/$name.bashdev" "$D/$name.bashout" "$D/$name.basherr" \
      bash "$D/$name.bash.sh" "$@"
  local brc=$RC
  if ! build_c "$csrc" "$D/$name.bin"; then bad "$name: C did not build"; head -5 "$D/$name.cc"; return; fi
  c_run "$D/$name.cdev" "$D/$name.cout" "$D/$name.cerr" "$D/$name.bin" "$@"
  local crc=$RC
  local good=1
  same_file "$name device" "$D/$name.bashdev" "$D/$name.cdev" || good=0
  same_file "$name stdout" "$D/$name.bashout" "$D/$name.cout" || good=0
  [ "$brc" = "$crc" ] || { bad "$name: exit bash=$brc c=$crc"; good=0; }
  local n; n=$(command grep -c 'fb_blocks(\|fb_overlay(\|fb_overlay_flash(' "$csrc.c")
  [ "$n" = "$calls" ] || { bad "$name: $n fb_ calls, expected $calls"; good=0; }
  if [ -n "$pattern" ]; then
    local m; m=$(command grep -cF -- "$pattern" "$csrc.c")
    [ "$m" = 1 ] || { bad "$name: payload marker '$pattern' found $m times"; good=0; }
  fi
  # the Perl backend never lifts fb writes: the rewritten path is C-only
  gen perl "$csrc" "$D/$name.pl" || { bad "$name: perl transpile failed"; good=0; }
  [ "$(command grep -c 'fb_blocks(\|fb_overlay(' "$D/$name.pl")" = 0 ] \
      || { bad "$name: perl unexpectedly lifted an fb write"; good=0; }
  [ $good -eq 1 ] && ok "$name ($kind) device=$(od -An -c "$D/$name.cdev" | tr -s ' ' | head -1)"
}

# fall-through: nothing recognizes the substituted device path; every backend
# performs the plain write to the software device directory.
fallthrough() { # name transforms src args...
  local name=$1 transforms=$2 src=$3; shift 3
  local dev=$D/$name.dev
  mkdev "$dev"
  sed "s#/dev/fb0#$dev#g" "$src" > "$D/$name.run.sh"
  dev_run "$dev" "$D/$name.bashdev" "$D/$name.bashout" "$D/$name.basherr" bash "$D/$name.run.sh" "$@"
  local brc=$RC
  SH2_TRANSFORMS=$transforms OTRANSPILER_ROOT=$ROOT "$CLI" --target c "$D/$name.run.sh" > "$D/$name.c" 2>"$D/$name.c.err" \
      || { bad "$name: C transpile failed"; return; }
  cc "$D/$name.c" "$SOFT/fbdev_soft.c" -I"$SOFT" -lm -lgmp -o "$D/$name.bin" 2>"$D/$name.cc" \
      || { bad "$name: C did not build"; head -5 "$D/$name.cc"; return; }
  dev_run "$dev" "$D/$name.cdev" "$D/$name.cout" "$D/$name.cerr" "$D/$name.bin" "$@"
  local crc=$RC
  SH2_TRANSFORMS=$transforms OTRANSPILER_ROOT=$ROOT "$CLI" --target perl "$D/$name.run.sh" > "$D/$name.pl" 2>"$D/$name.p.err" \
      || { bad "$name: perl transpile failed"; return; }
  dev_run "$dev" "$D/$name.pdev" "$D/$name.pout" "$D/$name.perr" perl "$D/$name.pl" "$@"
  local prc=$RC
  local good=1
  same_file "$name device" "$D/$name.bashdev" "$D/$name.cdev" || good=0
  same_file "$name perl-device" "$D/$name.bashdev" "$D/$name.pdev" || good=0
  same_file "$name stdout" "$D/$name.bashout" "$D/$name.cout" || good=0
  same_file "$name perl-stdout" "$D/$name.bashout" "$D/$name.pout" || good=0
  [ "$brc" = "$crc" ] && [ "$brc" = "$prc" ] || { bad "$name: exit bash=$brc c=$crc perl=$prc"; good=0; }
  local n; n=$(command grep -c 'fb_blocks(\|fb_overlay(' "$D/$name.c")
  [ "$n" = 0 ] || { bad "$name: $n fb_ calls with the path unrecognized"; good=0; }
  n=$(command grep -c 'fb_blocks(\|fb_overlay(' "$D/$name.pl")
  [ "$n" = 0 ] || { bad "$name: $n fb_ calls in perl"; good=0; }
  [ $good -eq 1 ] && ok "$name ($transforms) bash=c=perl device=$(od -An -c "$D/$name.cdev" | tr -s ' ' | head -1)"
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
cat > "$D/liftnl.sh" <<'SRC'
echo "a
b" > /dev/fb0/blocks
echo "c" > /dev/fb0/blocks
SRC
cat > "$D/break.sh" <<'SRC'
echo "bg" > /dev/fb0/blocks
echo middle
echo "hud" > /dev/fb0/blocks
SRC
cat > "$D/verbs.sh" <<'SRC'
echo "t" > /dev/fb0/blocks
echo "u" > /dev/fb0/overlay
SRC
cat > "$D/single.sh" <<'SRC'
echo "only" > /dev/fb0/blocks
SRC
cat > "$D/nomatch.sh" <<'SRC'
echo "n1" > /dev/fb0/blocks
echo "n2" > /dev/fb0/overlay
SRC

shape lift3   lifted  1 'fb_blocks("bg\nblk\nhud")' "$D/lift3.sh" "$D/lift3.sh"
shape lift2   lifted  1 ""                          "$D/lift2.sh" "$D/lift2.sh" one two
shape liftnl  lifted  1 'fb_blocks("a\nb\nc")'      "$D/liftnl.sh" "$D/liftnl.sh"
shape break   refused 2 'fb_blocks("bg")'           "$D/break.sh" "$D/break.sh"
shape verbs   refused 2 'fb_overlay("u")'           "$D/verbs.sh" "$D/verbs.sh"
shape single  refused 1 'fb_blocks("only")'         "$D/single.sh" "$D/single.sh"
fallthrough nomatch  ""              "$D/nomatch.sh"
fallthrough disabled dead-store-elim "$D/nomatch.sh"

# Measured, NOT a batch shape: `echo "" > /dev/fb0/blocks` is not lifted to a
# GpuOp by fbdev-gpu, so its echo terminator is lost by the lift's fallback
# write. That is upstream of this pass (the batch has no GpuOp to merge); the
# model still covers empty payloads in a run. Reproduced with the batch pass
# off: SH2_TRANSFORMS=fbdev-gpu emits fputs("", ...) for the empty word.
echo "NOTE empty-payload write is a fbdev-gpu lift gap, not a batch shape"
echo "ANCHOR pass=$PASS fail=$FAIL  (dir $D)"
[ "$FAIL" -eq 0 ]
