#!/bin/bash
# Byte anchor for fs-cmd-lift (`rm`/`mkdir`/`touch` → the FsCommand node).
#
# The transform is a TAG-ONLY rewrite: the node's Rust arm reuses the very
# statement renderer that already handled the exec call, so the emitted Rust
# is expected to be BYTE-IDENTICAL with and without the lift. That identity is
# itself the strongest available check that the lift adds no rendering change,
# and it is asserted here. What the anchor measures:
#
#   1. EXECUTION — bash vs the generated Rust (rustc), in the same sandbox,
#      comparing stdout and exit status for every shape. (stderr is not
#      compared: the renderer's diagnostic wording is the NODE's contract,
#      and a pre-existing divergence is recorded below, not claimed fixed.)
#   2. TAG FIDELITY — the Rust emission with the lift is byte-identical to the
#      no-transform emission for every shape, accepted or refused.
#   3. THE LIFT FIRES — on a backend that does NOT declare the node (Perl),
#      forcing the transform through SH2_TRANSFORMS replaces each lifted
#      statement with the backend's "not yet supported" die; a refused shape
#      leaves the Perl emission unchanged. This is the accepted/refused
#      detector, since the Rust text cannot show it.
#
# The shapes: rm -f, rm -rf, rm -d, a plain rm, mkdir -p/-pv/plain, touch with
# one and three operands, the `--` separator; refused: a glob, a variable
# operand, `rm -i`, `mkdir --parents`, no operand, a lone `-`, and the
# non-fs commands (sleep, mktemp, cat).
#
# NOTE pre-existing renderer divergence, measured 2026-11-22 and NOT caused by
# this lift (the emissions are identical with and without it): two mkdir
# statements on an existing directory print the "File exists" diagnostic
# twice in the Rust output where bash prints it once. The renderer is the
# node's existing contract (A1 in the model); this anchor therefore compares
# stdout/status, not stderr.
#
# Go/Zig: no toolchain on this host (`go=none zig=none`); the node is declared
# only by the Rust manifest anyway, so those backends are not executed.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CLI=$ROOT/otranspilerl/target/debug/otranspilerl-cli
D=$(mktemp -d "${TMPDIR:-/tmp}/fsc-anchor.XXXXXX")
PASS=0; FAIL=0

ok()  { echo "PASS $*"; PASS=$((PASS+1)); }
bad() { echo "FAIL $*"; FAIL=$((FAIL+1)); }

gen() { # target src out transforms
  SH2_TRANSFORMS="$4" OTRANSPILER_ROOT=$ROOT "$CLI" --target "$1" "$2" > "$3" 2> "$3.err"
}

# case NAME EXPECT SRC SETUP
#   EXPECT = accepted | refused
case_() {
  local name=$1 expect=$2 src=$3 setup=$4
  local w=$D/$name; rm -rf "$w"; mkdir -p "$w"
  cp "$src" "$w/p.sh"
  [ -n "$setup" ] && ( cd "$w" && eval "$setup" )

  local b
  ( cd "$w" && bash p.sh > bash.out 2> bash.err </dev/null ); local brc=$?

  gen rs "$w/p.sh" "$w/none.rs" nothing || { bad "$name: no-transform Rust emit"; return; }
  gen rs "$w/p.sh" "$w/pass.rs" fs-cmd-lift || { bad "$name: Rust emit"; return; }
  gen perl "$w/p.sh" "$w/none.pl" nothing || { bad "$name: no-transform Perl emit"; return; }
  gen perl "$w/p.sh" "$w/pass.pl" fs-cmd-lift || { bad "$name: Perl emit"; return; }

  # tag fidelity: the Rust text cannot change
  cmp -s "$w/none.rs" "$w/pass.rs" || { bad "$name: the Rust emission changed"; }

  ( cd "$w" && rustc none.rs -o none.bin 2> none.cc ) || { bad "$name: baseline Rust build"; head -3 "$w/none.cc"; return; }
  ( cd "$w" && rustc pass.rs -o pass.bin 2> pass.cc ) || { bad "$name: Rust build"; head -3 "$w/pass.cc"; return; }
  ( cd "$w" && eval "$setup" && ./none.bin > none.out 2> none.err </dev/null ); local nrc=$?
  ( cd "$w" && eval "$setup" && ./pass.bin > pass.out 2> pass.err </dev/null ); local crc=$?

  local good=1
  # the lift must not change behaviour: the two binaries run on the same seed
  cmp -s "$w/none.out" "$w/pass.out" || { bad "$name: lift changed stdout"; diff "$w/none.out" "$w/pass.out" | head -4; good=0; }
  [ "$nrc" = "$crc" ] || { bad "$name: exit none=$nrc rust=$crc"; good=0; }
  # bash parity is asserted where the BASELINE already agrees; a divergence
  # that predates the lift is reported, not attributed to it
  if cmp -s "$w/bash.out" "$w/none.out" && [ "$brc" = "$nrc" ]; then
    cmp -s "$w/bash.out" "$w/pass.out" || { bad "$name: stdout differs from bash"; good=0; }
    [ "$brc" = "$crc" ] || { bad "$name: exit bash=$brc rust=$crc"; good=0; }
  else
    echo "NOTE $name: baseline already differs from bash (pre-existing)"
  fi

  # the firing detector (Perl does not declare the node)
  local markers
  markers=$(command grep -c 'not yet supported by the Perl backend' "$w/pass.pl" || true)
  local cls=refused
  [ "$markers" -gt 0 ] && cls=accepted
  [ "$cls" = "$expect" ] || { bad "$name: expected $expect, measured $cls"; good=0; }
  if [ "$cls" = refused ]; then
    cmp -s "$w/none.pl" "$w/pass.pl" || { bad "$name: refused Perl emission changed"; good=0; }
  fi

  [ $good -eq 1 ] && ok "$name ($cls) rc=$brc out=$(tr '\n' '|' < "$w/pass.out")"
}

mkdir -p "$D/src"
cat > "$D/src/rm_f.sh" <<'SRC'
rm -f a b
echo rc=$?
[ -e a ] && echo present || echo absent
SRC
cat > "$D/src/rm_rf.sh" <<'SRC'
rm -rf dir
echo rc=$?
[ -e dir ] && echo present || echo absent
SRC
cat > "$D/src/rm_d.sh" <<'SRC'
rm -d empty
echo rc=$?
[ -e empty ] && echo present || echo absent
SRC
cat > "$D/src/rm_plain.sh" <<'SRC'
rm gone.txt
echo rc=$?
SRC
cat > "$D/src/mkdir_p.sh" <<'SRC'
mkdir -p a/b
echo rc=$?
[ -d a/b ] && echo yes || echo no
SRC
cat > "$D/src/mkdir_pv.sh" <<'SRC'
mkdir -pv d
echo rc=$?
SRC
cat > "$D/src/mkdir_plain.sh" <<'SRC'
mkdir d
echo rc=$?
[ -d d ] && echo yes || echo no
SRC
cat > "$D/src/touch_one.sh" <<'SRC'
touch f
echo rc=$?
[ -e f ] && echo yes || echo no
SRC
cat > "$D/src/touch_three.sh" <<'SRC'
touch a b c
echo rc=$?
[ -e a ] && [ -e b ] && [ -e c ] && echo yes || echo no
SRC
cat > "$D/src/separator.sh" <<'SRC'
rm -- f
echo rc=$?
[ -e f ] && echo present || echo absent
SRC
cat > "$D/src/glob.sh" <<'SRC'
rm g*.txt
echo rc=$?
SRC
cat > "$D/src/dynamic.sh" <<'SRC'
for f in a b; do rm "$f"; done
echo rc=$?
SRC
cat > "$D/src/unmodelled_flag.sh" <<'SRC'
rm -i gone.txt
echo rc=$?
SRC
cat > "$D/src/long_flag.sh" <<'SRC'
mkdir --parents d
echo rc=$?
SRC
cat > "$D/src/no_operand.sh" <<'SRC'
rm
echo rc=$?
SRC
cat > "$D/src/lone_dash.sh" <<'SRC'
rm -
echo rc=$?
SRC
cat > "$D/src/sleep.sh" <<'SRC'
sleep 0
echo rc=$?
SRC
cat > "$D/src/mktemp.sh" <<'SRC'
mktemp -d >/dev/null
echo rc=$?
SRC
cat > "$D/src/cat.sh" <<'SRC'
cat f
echo rc=$?
SRC

FIX='printf x > a; printf x > b; printf x > f; printf x > gone.txt; mkdir dir; mkdir empty; printf x > g1.txt; printf x > g2.txt'
case_ rm_f            accepted "$D/src/rm_f.sh"          "$FIX"
case_ rm_rf           accepted "$D/src/rm_rf.sh"         "$FIX"
case_ rm_d            accepted "$D/src/rm_d.sh"          "$FIX"
case_ rm_plain        accepted "$D/src/rm_plain.sh"      "$FIX"
case_ mkdir_p         accepted "$D/src/mkdir_p.sh"       "$FIX"
case_ mkdir_pv        accepted "$D/src/mkdir_pv.sh"      "$FIX"
case_ mkdir_plain     accepted "$D/src/mkdir_plain.sh"   "$FIX"
case_ touch_one       accepted "$D/src/touch_one.sh"     "$FIX"
case_ touch_three     accepted "$D/src/touch_three.sh"   "$FIX"
case_ separator       accepted "$D/src/separator.sh"     "$FIX"
case_ glob            refused  "$D/src/glob.sh"          "$FIX"
case_ dynamic         refused  "$D/src/dynamic.sh"       "$FIX"
case_ unmodelled_flag refused  "$D/src/unmodelled_flag.sh" "$FIX"
case_ long_flag       refused  "$D/src/long_flag.sh"     "$FIX"
case_ no_operand      refused  "$D/src/no_operand.sh"    "$FIX"
case_ lone_dash       refused  "$D/src/lone_dash.sh"     "$FIX"
case_ sleep           refused  "$D/src/sleep.sh"         "$FIX"
case_ mktemp          refused  "$D/src/mktemp.sh"        "$FIX"
case_ cat             refused  "$D/src/cat.sh"           "$FIX"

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
