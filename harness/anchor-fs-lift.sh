#!/bin/bash
# Byte anchor for fs-lift (`[ A -ef B ]` / `-nt` / `-ot` / `-N` → fs.* nodes).
#
# The lift runs inside the `text-ops` walker, so enabling `fs-lift` ALONE never
# fires it: the controlled pair is `SH2_TRANSFORMS=text-ops` (baseline) vs
# `text-ops,fs-lift` (test). An accepted shape removes the `__sh_samefile` /
# `__sh_mtime_ns` / `__sh_fnewer` helpers and inlines the node's `std` calls,
# so the two emissions DIFFER exactly on accepted shapes; a refused shape
# leaves them byte-identical.
#
# Measured for every shape, in a fresh fixture directory per execution:
#   1. bash vs the generated Rust (rustc): stdout and exit status.
#   2. the baseline emission vs the lifted one: changed = accepted,
#      byte-identical = refused (the expected class is asserted).
# A baseline that already differs from bash is reported, not attributed to the
# lift (the same honesty rule as the fs-cmd-lift anchor).
#
# Shapes (accepted): -ef true/false, -nt, -ot, the missing-operand table
# (`A -nt missing` true, `missing -ot B` true, both missing false), -N
# modified / not, variables in both forms, a double-quoted literal path, a
# single-quoted literal path.
# Refused: `!`, a `-a` chain, a glob operand, `$1`, `${A[0]}`, `-O`, `-G`,
# `-N` with two operands is a MODEL fact (lift(... ["-N",a,b]) is None), but it
# cannot be a shape here: the front end renders `[ -N f g ]`'s text as
# `-N fg` (measured), so a two-token `-N` reaches the lift and is accepted.
# That joining predates this pass (the baseline emits `__sh_fnewer("fg")`), so
# it is recorded, not attributed to the lift.
#
# Go/Zig: no toolchain (`go=none zig=none`); the nodes are declared only by
# the Rust manifest anyway.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CLI=$ROOT/otranspilerl/target/debug/otranspilerl-cli
D=$(mktemp -d "${TMPDIR:-/tmp}/fsl-anchor.XXXXXX")
PASS=0; FAIL=0

ok()  { echo "PASS $*"; PASS=$((PASS+1)); }
bad() { echo "FAIL $*"; FAIL=$((FAIL+1)); }

gen() { # src out transforms
  SH2_TRANSFORMS="$3" OTRANSPILER_ROOT=$ROOT "$CLI" --target rs "$1" > "$2" 2> "$2.err"
}

SETUP='printf a > f; printf b > g; sleep 0.02; touch f; printf c > l; ln -sf f link'

case_() {
  local name=$1 expect=$2 src=$3
  local w=$D/$name; rm -rf "$w"; mkdir -p "$w"
  cp "$src" "$w/p.sh"

  gen "$w/p.sh" "$w/base.rs" text-ops || { bad "$name: baseline emit"; return; }
  gen "$w/p.sh" "$w/pass.rs" text-ops,fs-lift || { bad "$name: lift emit"; return; }

  ( cd "$w" && eval "$SETUP" && bash p.sh > bash.out 2> bash.err </dev/null ); local brc=$?
  local base_ok=1
  if ! ( cd "$w" && rustc "$w/base.rs" -o base.bin 2> base.cc ); then
    base_ok=0
    echo "NOTE $name: the pre-lift baseline does not build (pre-existing; the lift is what compiles it)"
  fi
  ( cd "$w" && rustc "$w/pass.rs" -o pass.bin 2> pass.cc ) || { bad "$name: lift build"; head -3 "$w/pass.cc"; return; }
  local nrc=0
  if [ "$base_ok" = 1 ]; then
    ( cd "$w" && eval "$SETUP" && ./base.bin > base.out 2> base.err </dev/null ); nrc=$?
  fi
  ( cd "$w" && eval "$SETUP" && ./pass.bin > pass.out 2> pass.err </dev/null ); local crc=$?

  local good=1 cls
  if cmp -s "$w/base.rs" "$w/pass.rs"; then cls=refused; else cls=accepted; fi
  [ "$cls" = "$expect" ] || { bad "$name: expected $expect, measured $cls"; good=0; }
  if [ "$cls" = refused ]; then
    cmp -s "$w/base.out" "$w/pass.out" || { bad "$name: refused shape changed behaviour"; good=0; }
  fi
  if [ "$base_ok" = 1 ]; then
    [ "$nrc" = "$crc" ] || { bad "$name: exit baseline=$nrc lift=$crc"; good=0; }
    if cmp -s "$w/bash.out" "$w/base.out" && [ "$brc" = "$nrc" ]; then
      cmp -s "$w/bash.out" "$w/pass.out" || { bad "$name: stdout differs from bash"; good=0; }
      [ "$brc" = "$crc" ] || { bad "$name: exit bash=$brc rust=$crc"; good=0; }
    else
      echo "NOTE $name: baseline already differs from bash (pre-existing)"
    fi
  else
    # no baseline to attribute a divergence to: the lifted build is compared
    # with bash directly
    cmp -s "$w/bash.out" "$w/pass.out" || { bad "$name: stdout differs from bash"; good=0; }
    [ "$brc" = "$crc" ] || { bad "$name: exit bash=$brc rust=$crc"; good=0; }
  fi

  [ $good -eq 1 ] && ok "$name ($cls) rc=$brc out=$(tr '\n' '|' < "$w/pass.out")"
}

mkdir -p "$D/src"
w() { cat > "$D/src/$1.sh"; }

w ef_true <<'SRC'
[ f -ef f ] && echo same || echo diff
SRC
w ef_false <<'SRC'
[ f -ef g ] && echo same || echo diff
SRC
w ef_link <<'SRC'
[ link -ef f ] && echo same || echo diff
SRC
w nt <<'SRC'
[ f -nt g ] && echo newer || echo older
SRC
w ot <<'SRC'
[ g -ot f ] && echo older || echo newer
SRC
w nt_missing <<'SRC'
[ f -nt nope ] && echo newer || echo not
SRC
w ot_missing <<'SRC'
[ nope -ot g ] && echo older || echo not
SRC
w both_missing <<'SRC'
[ nope -nt nope2 ] && echo newer || echo not
SRC
w minus_n_true <<'SRC'
[ -N f ] && echo modified || echo clean
SRC
w minus_n_clean <<'SRC'
touch -a f
[ -N f ] && echo modified || echo clean
SRC
w variables <<'SRC'
A=f
B=g
[ "$A" -ef "$A" ] && echo same || echo diff
[ $A -nt $B ] && echo newer || echo older
[ "${A}" -ef "${A}" ] && echo same || echo diff
SRC
w quoted_paths <<'SRC'
[ "/dev/null" -ef "/dev/null" ] && echo same || echo diff
[ '/dev/null' -ef "/dev/null" ] && echo same || echo diff
SRC
w negated <<'SRC'
[ ! -e f ] && echo no || echo yes
SRC
w and_chain <<'SRC'
[ f -ef f -a -e g ] && echo yes || echo no
SRC
w glob_operand <<'SRC'
[ *.txt -ef g ] && echo same || echo diff
SRC
w positional <<'SRC'
[ "$1" -ef f ] && echo same || echo diff
SRC
w indexed <<'SRC'
A=f
[ "${A[0]}" -ef f ] && echo same || echo diff
SRC
w capital_o <<'SRC'
[ -O /dev/null ] && echo owned || echo not
SRC
w capital_g <<'SRC'
[ -G /dev/null ] && echo owned || echo not
SRC

case_ ef_true        accepted "$D/src/ef_true.sh"
case_ ef_false       accepted "$D/src/ef_false.sh"
case_ ef_link        accepted "$D/src/ef_link.sh"
case_ nt             accepted "$D/src/nt.sh"
case_ ot             accepted "$D/src/ot.sh"
case_ nt_missing     accepted "$D/src/nt_missing.sh"
case_ ot_missing     accepted "$D/src/ot_missing.sh"
case_ both_missing   accepted "$D/src/both_missing.sh"
case_ minus_n_true   accepted "$D/src/minus_n_true.sh"
case_ minus_n_clean  accepted "$D/src/minus_n_clean.sh"
case_ variables      accepted "$D/src/variables.sh"
case_ quoted_paths   accepted "$D/src/quoted_paths.sh"
case_ negated        refused  "$D/src/negated.sh"
case_ and_chain      refused  "$D/src/and_chain.sh"
case_ glob_operand   refused  "$D/src/glob_operand.sh"
case_ positional     refused  "$D/src/positional.sh"
case_ indexed        refused  "$D/src/indexed.sh"
case_ capital_o      refused  "$D/src/capital_o.sh"
case_ capital_g      refused  "$D/src/capital_g.sh"

have_go=no; have_zig=no
command -v go >/dev/null 2>&1 && have_go=$(go version 2>/dev/null | awk '{print $3}')
command -v zig >/dev/null 2>&1 && have_zig=$(zig version 2>/dev/null)
[ "$have_go" = no ] || [ -n "$have_go" ] || have_go=no
[ "$have_zig" = no ] || [ -n "$have_zig" ] || have_zig=no
if [ "$have_go" = no ] && [ "$have_zig" = no ]; then
  echo "NOTE go=none zig=none — no Go/Zig toolchain on this host; those backends were not executed"
fi

echo
echo "ANCHOR passed=$PASS failed=$FAIL"
[ "$FAIL" -eq 0 ]
