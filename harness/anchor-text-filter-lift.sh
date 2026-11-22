#!/bin/bash
# Byte anchor for text-filter-lift (static producer + wc/head/tail/uniq/cut).
#
# The pipeline lift is opt-in, so the controlled pair is
# `SH2_TRANSFORMS=text-ops` (baseline) vs `text-ops,text-filter-lift` (test):
# an ACCEPTED shape emits the TextFilter node instead of the spawn (the two
# emissions differ); a REFUSED shape leaves them byte-identical.
#
# Measured for every shape, in a fresh fixture directory per execution:
#   1. bash vs the generated Rust (rustc): stdout and exit status.
#   2. baseline emission vs the lifted one: changed = accepted,
#      byte-identical = refused (the expected class is asserted).
# A baseline that already differs from bash is reported, not attributed to the
# lift (the same honesty rule as the other anchors).
#
# Accepted: echo | wc, seq A B | head -N, echo | cut -d D -f LIST (either flag
# order), cat PATH | uniq, echo -n | wc -c, printf with an escape, seq N |
# tail -N, words with spaces.
# Refused: an interpreter stage, multi-file head, tail -f, tail -n +M,
# head -c, cut -c, a field range, a two-character delimiter, wc -L, the wc
# operand form, uniq -c, tee, cat with no operand, a one-stage pipeline, a
# dynamic producer word.
#
# Go/Zig: no toolchain (`go=none zig=none`); the node is declared only by the
# Rust manifest anyway.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CLI=$ROOT/otranspilerl/target/debug/otranspilerl-cli
D=$(mktemp -d "${TMPDIR:-/tmp}/tfl-anchor.XXXXXX")
PASS=0; FAIL=0

ok()  { echo "PASS $*"; PASS=$((PASS+1)); }
bad() { echo "FAIL $*"; FAIL=$((FAIL+1)); }

gen() { # src out transforms
  SH2_TRANSFORMS="$3" OTRANSPILER_ROOT=$ROOT "$CLI" --target rs "$1" > "$2" 2> "$2.err"
}

case_() {
  local name=$1 expect=$2 src=$3
  local w=$D/$name; rm -rf "$w"; mkdir -p "$w"
  cp "$src" "$w/p.sh"

  gen "$w/p.sh" "$w/base.rs" text-ops || { bad "$name: baseline emit"; return; }
  gen "$w/p.sh" "$w/pass.rs" text-ops,text-filter-lift || { bad "$name: lift emit"; return; }

  ( cd "$w" && bash p.sh > bash.out 2> bash.err </dev/null ); local brc=$?
  local base_ok=1
  if ! ( cd "$w" && rustc "$w/base.rs" -o base.bin 2> base.cc ); then
    base_ok=0
    echo "NOTE $name: the pre-lift baseline does not build (the spawn path)"
  fi
  ( cd "$w" && rustc "$w/pass.rs" -o pass.bin 2> pass.cc ) || { bad "$name: lift build"; head -3 "$w/pass.cc"; return; }
  local nrc=0
  if [ "$base_ok" = 1 ]; then
    ( cd "$w" && ./base.bin > base.out 2> base.err </dev/null ); nrc=$?
  fi
  ( cd "$w" && ./pass.bin > pass.out 2> pass.err </dev/null ); local crc=$?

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
    cmp -s "$w/bash.out" "$w/pass.out" || { bad "$name: stdout differs from bash"; good=0; }
    [ "$brc" = "$crc" ] || { bad "$name: exit bash=$brc rust=$crc"; good=0; }
  fi

  [ $good -eq 1 ] && ok "$name ($cls) rc=$brc out=$(tr '\n' '|' < "$w/pass.out")"
}

mkdir -p "$D/src"
w() { cat > "$D/src/$1.sh"; }

w echo_wc <<'SRC'
echo hi | wc -l
SRC
w seq_head <<'SRC'
seq 1 10 | head -3
SRC
w echo_cut <<'SRC'
echo a:b | cut -d: -f2
SRC
w cut_flag_order <<'SRC'
echo a:b:c | cut -f 2 -d :
SRC
w cat_uniq <<'SRC'
printf 'x\nx\ny\n' > f
cat f | uniq
SRC
w echo_n <<'SRC'
echo -n hi | wc -c
SRC
w printf_escape <<'SRC'
printf 'a\nb\n' | wc -l
SRC
w seq_tail <<'SRC'
seq 3 | tail -1
SRC
w echo_words <<'SRC'
echo a b c | wc -w
SRC
w awk_stage <<'SRC'
echo hi | awk '{print $1}'
SRC
w head_multi_file <<'SRC'
printf 'a\n' > a; printf 'b\n' > b
seq 1 3 | head -1 a b
SRC
w tail_f <<'SRC'
seq 1 3 | tail -f
SRC
w tail_plus <<'SRC'
seq 1 3 | tail -n +2
SRC
w head_c <<'SRC'
echo hi | head -c 1
SRC
w cut_c <<'SRC'
echo ab | cut -c 1
SRC
w cut_range <<'SRC'
echo a:b:c | cut -d: -f 1-2
SRC
w cut_two_delims <<'SRC'
echo a:b | cut -d:: -f 1
SRC
w wc_L <<'SRC'
echo hi | wc -L
SRC
w wc_operand <<'SRC'
printf 'a\n' > f
echo hi | wc -l f
SRC
w uniq_c <<'SRC'
echo a | uniq -c
SRC
w tee_stage <<'SRC'
echo a | tee f
SRC
w cat_no_operand <<'SRC'
cat | wc -l
SRC
w one_stage <<'SRC'
echo hi
SRC
w dynamic_word <<'SRC'
X=hi
echo $X | wc -l
SRC

case_ echo_wc         accepted "$D/src/echo_wc.sh"
case_ seq_head        accepted "$D/src/seq_head.sh"
case_ echo_cut        accepted "$D/src/echo_cut.sh"
case_ cut_flag_order  accepted "$D/src/cut_flag_order.sh"
case_ cat_uniq        accepted "$D/src/cat_uniq.sh"
case_ echo_n          accepted "$D/src/echo_n.sh"
case_ printf_escape   accepted "$D/src/printf_escape.sh"
case_ seq_tail        accepted "$D/src/seq_tail.sh"
case_ echo_words      accepted "$D/src/echo_words.sh"
case_ awk_stage       refused  "$D/src/awk_stage.sh"
case_ head_multi_file refused  "$D/src/head_multi_file.sh"
case_ tail_f          refused  "$D/src/tail_f.sh"
case_ tail_plus       refused  "$D/src/tail_plus.sh"
case_ head_c          refused  "$D/src/head_c.sh"
case_ cut_c           refused  "$D/src/cut_c.sh"
case_ cut_range       refused  "$D/src/cut_range.sh"
case_ cut_two_delims  refused  "$D/src/cut_two_delims.sh"
case_ wc_L            refused  "$D/src/wc_L.sh"
case_ wc_operand      refused  "$D/src/wc_operand.sh"
case_ uniq_c          refused  "$D/src/uniq_c.sh"
case_ tee_stage       refused  "$D/src/tee_stage.sh"
case_ cat_no_operand  refused  "$D/src/cat_no_operand.sh"
case_ one_stage       refused  "$D/src/one_stage.sh"
case_ dynamic_word    refused  "$D/src/dynamic_word.sh"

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
