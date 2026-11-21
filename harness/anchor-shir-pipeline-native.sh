#!/bin/bash
# Byte anchor for shir_pipeline_native (the statement-shape rewrite).
#
# The transform turns a statement-position `pipeline(…)` CALL into the
# structured `Pipeline` STATEMENT when every stage is a natively-emulable
# command. Its claim is behavioural: the program's observable output must not
# move, and the form the renderer consumes must stop carrying the shell-runner
# machinery (the C backend's `_sh_pipeline` helper). This anchor measures both:
#
#   1. EXECUTION — bash vs the compiled generated C vs the generated Perl, on
#      stdout and exit status, for every accepted shape (multi-stage, nested,
#      loop body) and every refused shape (non-native stage, non-native
#      producer, redirected pipeline).
#   2. THE REWRITE FIRED — the no-transform emission contains `_sh_pipeline`
#      and the transform emission does not, for each accepted shape; for the
#      refused shapes the two emissions are BYTE-IDENTICAL.
#
# MEASURED, NOT ASSERTED (reported per shape): the Perl renderer still
# reconstructs the pipeline text (`__sh_pipe_run(q{…})`) for some accepted
# shapes, so the runner reduction is a C-side property here. That is a Perl
# renderer gap, recorded in the report, not a rule of this transform.
#
# No shim is needed: these shapes use only file/stdout and the language's own
# builtins, so every backend is executed end to end.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CLI=$ROOT/otranspilerl/target/debug/otranspilerl-cli
D=$(mktemp -d "${TMPDIR:-/tmp}/spn-anchor.XXXXXX")
PASS=0; FAIL=0

ok()  { echo "PASS $*"; PASS=$((PASS+1)); }
bad() { echo "FAIL $*"; FAIL=$((FAIL+1)); }

gen() { # target src out transforms
  SH2_TRANSFORMS="$4" OTRANSPILER_ROOT=$ROOT "$CLI" --target "$1" "$2" > "$3" 2> "$3.err"
}

same() { # label a b
  if cmp -s "$2" "$3"; then return 0; fi
  bad "$1: differ"; echo "  --- $2"; cat "$2"; echo "  --- $3"; cat "$3"
  return 1
}

count() { command grep -cF -- "$2" "$1" || true; }

# case NAME CLASS SRC [extra statements appended]
case_() {
  local name=$1 class=$2 src=$3
  local w=$D/$name; rm -rf "$w"; mkdir -p "$w"
  cp "$src" "$w/p.sh"
  printf 'l1\nl2\nl3\n' > "$w/f.txt"

  local b out
  ( cd "$w" && bash p.sh > bash.out 2> bash.err ); local brc=$?

  if ! gen c "$w/p.sh" "$w/none.c" nothing; then bad "$name: no-transform C emit failed"; return; fi
  if ! gen c "$w/p.sh" "$w/pass.c" shir-pipeline-native; then bad "$name: C emit failed"; return; fi
  ( cd "$w" && cc none.c -lgmp -lm -o none.bin 2> none.cc ) || { bad "$name: none C build"; head -3 "$w/none.cc"; return; }
  ( cd "$w" && cc pass.c -lgmp -lm -o pass.bin 2> pass.cc ) || { bad "$name: pass C build"; head -3 "$w/pass.cc"; return; }
  ( cd "$w" && ./none.bin > none.out 2> none.err ); local nrc=$?
  ( cd "$w" && ./pass.bin > pass.out 2> pass.err ); local crc=$?

  if ! gen perl "$w/p.sh" "$w/pass.pl" shir-pipeline-native; then bad "$name: perl emit failed"; return; fi
  gen perl "$w/p.sh" "$w/none.pl" nothing
  ( cd "$w" && perl pass.pl > perl.out 2> perl.err ); local prc=$?
  ( cd "$w" && perl none.pl > perl_none.out 2> perl_none.err ); local nprc=$?

  local good=1
  same "$name bash-vs-C stdout" "$w/bash.out" "$w/pass.out" || good=0
  [ "$brc" = "$crc" ] || { bad "$name: exit bash=$brc c=$crc"; good=0; }
  same "$name bash-vs-C(no-transform) stdout" "$w/bash.out" "$w/none.out" || good=0
  [ "$brc" = "$nrc" ] || { bad "$name: exit none=$nrc"; good=0; }
  same "$name bash-vs-Perl stdout" "$w/bash.out" "$w/perl.out" || good=0
  [ "$brc" = "$prc" ] || { bad "$name: exit perl=$prc"; good=0; }
  same "$name C(no-transform)-vs-C stdout" "$w/none.out" "$w/pass.out" || good=0

  local nh ph
  nh=$(count "$w/none.c" '_sh_pipeline')
  ph=$(count "$w/pass.c" '_sh_pipeline')
  local pcalls
  pcalls=$(count "$w/pass.pl" '__sh_pipe_run(q{')
  case "$class" in
    accepted)
      [ "$nh" -gt 0 ] || { bad "$name: no-transform C has no _sh_pipeline helper (shape does not exercise the call form)"; good=0; }
      [ "$ph" = 0 ] || { bad "$name: transform C still carries _sh_pipeline ($ph)"; good=0; } ;;
    refused)
      cmp -s "$w/none.c" "$w/pass.c" || { bad "$name: refused shape's C changed"; good=0; }
      [ "$nh" = "$ph" ] || { bad "$name: refused shape's helper count moved $nh -> $ph"; good=0; } ;;
  esac

  [ $good -eq 1 ] && ok "$name ($class) stdout=$(tr '\n' ' ' < "$w/pass.out") helper=$nh->$ph perl-pipe-calls=$pcalls"
}

# ── sources ────────────────────────────────────────────────────────────────
mkdir -p "$D/src"
cat > "$D/src/cat_wc.sh" <<'SRC'
cat f.txt | wc -l
SRC
cat > "$D/src/echo_cat.sh" <<'SRC'
echo x | cat
SRC
cat > "$D/src/cat_grep.sh" <<'SRC'
cat f.txt | grep l2
SRC
cat > "$D/src/seq_tail.sh" <<'SRC'
seq 1 3 | tail -1
SRC
cat > "$D/src/three.sh" <<'SRC'
echo "a b" | tr " " "\n" | wc -l
SRC
cat > "$D/src/nested.sh" <<'SRC'
if true; then cat f.txt | wc -l; fi
SRC
cat > "$D/src/loop.sh" <<'SRC'
for i in 1 2; do echo x | cat; done
SRC
cat > "$D/src/sed.sh" <<'SRC'
echo foo | sed s/a/b/
SRC
cat > "$D/src/head.sh" <<'SRC'
cat f.txt | head -1
SRC
cat > "$D/src/redirect.sh" <<'SRC'
echo x | cat > o.txt
SRC

case_ cat_wc   accepted "$D/src/cat_wc.sh"
case_ echo_cat accepted "$D/src/echo_cat.sh"
case_ cat_grep accepted "$D/src/cat_grep.sh"
case_ seq_tail accepted "$D/src/seq_tail.sh"
case_ three    accepted "$D/src/three.sh"
case_ nested   accepted "$D/src/nested.sh"
case_ loop     accepted "$D/src/loop.sh"
case_ sed      refused  "$D/src/sed.sh"
case_ head     refused  "$D/src/head.sh"
case_ redirect refused  "$D/src/redirect.sh"

echo "ANCHOR pass=$PASS fail=$FAIL  (dir $D)"
[ "$FAIL" -eq 0 ]
