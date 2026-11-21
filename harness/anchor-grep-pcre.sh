#!/bin/bash
# Byte anchor for grep_pcre (`grep -P 'PCRE'` → `grep -E 'ERE'`).
#
# The transform's claim has two halves:
#
#   1. EXECUTION — the rewritten program, run by the real `grep` on the real
#      input, must print the same bytes and exit with the same status as
#      bash running the original `grep -P`. This anchor runs bash, the
#      compiled C backend and the generated Perl backend and compares stdout,
#      stderr-class failures and exit status for every accepted shape.
#   2. THE REWRITE FIRED — for an accepted shape the emission's grep flag word
#      carries `E` and no longer carries `P`, the pattern slot is the
#      translated text, the operands survive and a source `--` separator is
#      still in front of the pattern. For a refused shape the pass and the
#      no-transform emission are BYTE-IDENTICAL (the call is left alone).
#
# The shapes cover the measured edges: class escapes, `-o`, `\w`/`\W`,
# possessive `a*+`, atomic `(?>a)b`, `-c`/`-v`/`-i`/`-q`, a `$pat` variable,
# the repaired `--`-separated dash pattern, lookbehind under `-o` (refused
# bare), lazy quantifiers (refused), a back-reference (refused), `\b`
# (refused), `-e` multi-pattern (refused) and a non-matching pattern.
#
# Go/Zig: this repository has no Go or Zig toolchain on this host (`go=none
# zig=none`); those backends are therefore not executed here, and nothing is
# claimed compile-only. C and Perl are both executed end to end.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CLI=$ROOT/otranspilerl/target/debug/otranspilerl-cli
D=$(mktemp -d "${TMPDIR:-/tmp}/gp-anchor.XXXXXX")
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

has_e_flag() { # emission file — a flag word carrying E (either renderer)
  command grep -qE $'["\x27]-[-A-Za-z]*E[-A-Za-z]*["\x27]' "$1"
}
has_p_flag() { # emission file — a flag word carrying P (either renderer)
  command grep -qE $'["\x27]-[-A-Za-z]*P[-A-Za-z]*["\x27]' "$1"
}

# case NAME EXPECT SRC
#   EXPECT = accepted | refused
case_() {
  local name=$1 expect=$2 src=$3
  local w=$D/$name; rm -rf "$w"; mkdir -p "$w"
  cp "$src" "$w/p.sh"
  printf 'a1\nb2\nab\n-x\nfoo\nABC\naab\n' > "$w/f.txt"

  local b
  ( cd "$w" && bash p.sh > bash.out 2> bash.err ); local brc=$?

  if ! gen c "$w/p.sh" "$w/none.c" nothing; then bad "$name: no-transform C emit failed"; return; fi
  if ! gen c "$w/p.sh" "$w/pass.c" grep-pcre; then bad "$name: C emit failed"; return; fi
  if ! gen perl "$w/p.sh" "$w/none.pl" nothing; then bad "$name: no-transform Perl emit failed"; return; fi
  if ! gen perl "$w/p.sh" "$w/pass.pl" grep-pcre; then bad "$name: Perl emit failed"; return; fi

  ( cd "$w" && cc none.c -lgmp -lm -o none.bin 2> none.cc ) || { bad "$name: none C build"; head -3 "$w/none.cc"; return; }
  ( cd "$w" && cc pass.c -lgmp -lm -o pass.bin 2> pass.cc ) || { bad "$name: pass C build"; head -3 "$w/pass.cc"; return; }
  ( cd "$w" && ./none.bin > none.out 2> none.err ); local nrc=$?
  ( cd "$w" && ./pass.bin > pass.out 2> pass.err ); local crc=$?
  ( cd "$w" && perl none.pl > perl_none.out 2> perl_none.err ); local nprc=$?
  ( cd "$w" && perl pass.pl > perl.out 2> perl.err ); local prc=$?

  local good=1 cls
  same "$name bash-vs-C stdout" "$w/bash.out" "$w/pass.out" || good=0
  [ "$brc" = "$crc" ] || { bad "$name: exit bash=$brc c=$crc"; good=0; }
  same "$name bash-vs-Perl stdout" "$w/bash.out" "$w/perl.out" || good=0
  [ "$brc" = "$prc" ] || { bad "$name: exit bash=$brc perl=$prc"; good=0; }
  same "$name bash-vs-C(no-transform) stdout" "$w/bash.out" "$w/none.out" || good=0
  [ "$brc" = "$nrc" ] || { bad "$name: exit none=$nrc"; good=0; }
  same "$name bash-vs-Perl(no-transform) stdout" "$w/bash.out" "$w/perl_none.out" || good=0
  [ "$brc" = "$nprc" ] || { bad "$name: exit perl-none=$nprc"; good=0; }

  if cmp -s "$w/none.c" "$w/pass.c" && cmp -s "$w/none.pl" "$w/pass.pl"; then
    cls=refused
  else
    cls=accepted
  fi
  [ "$cls" = "$expect" ] || { bad "$name: expected $expect, measured $cls"; good=0; }

  case "$cls" in
    accepted)
      has_e_flag "$w/pass.c" || { bad "$name: C emission has no E flag word"; good=0; }
      has_e_flag "$w/pass.pl" || { bad "$name: Perl emission has no E flag word"; good=0; }
      has_p_flag "$w/pass.c" && { bad "$name: C emission still carries P"; good=0; }
      has_p_flag "$w/pass.pl" && { bad "$name: Perl emission still carries P"; good=0; }
      ;;
    refused)
      cmp -s "$w/none.c" "$w/pass.c" || { bad "$name: refused C emission changed"; good=0; }
      cmp -s "$w/none.pl" "$w/pass.pl" || { bad "$name: refused Perl emission changed"; good=0; }
      ;;
  esac

  [ $good -eq 1 ] && ok "$name ($cls) rc=$brc out=$(tr '\n' '|' < "$w/pass.out")"
}

# ── sources ────────────────────────────────────────────────────────────────
mkdir -p "$D/src"
cat > "$D/src/digit_filter.sh" <<'SRC'
grep -P '\d+' f.txt
SRC
cat > "$D/src/only_matching.sh" <<'SRC'
grep -oP '\w+' f.txt
SRC
cat > "$D/src/not_word.sh" <<'SRC'
grep -P '\W' f.txt
SRC
cat > "$D/src/possessive.sh" <<'SRC'
grep -P 'a*+b' f.txt
SRC
cat > "$D/src/atomic.sh" <<'SRC'
grep -P '(?>a)b' f.txt
SRC
cat > "$D/src/count.sh" <<'SRC'
grep -cP '\d' f.txt
SRC
cat > "$D/src/invert.sh" <<'SRC'
grep -vP '\d' f.txt
SRC
cat > "$D/src/case.sh" <<'SRC'
grep -iP 'abc' f.txt
SRC
cat > "$D/src/quiet.sh" <<'SRC'
grep -qP '\d' f.txt; echo rc=$?
SRC
cat > "$D/src/dash_pattern.sh" <<'SRC'
grep -P -- -x f.txt
SRC
cat > "$D/src/var_pattern.sh" <<'SRC'
pat='\d+'
grep -P "$pat" f.txt
SRC
cat > "$D/src/non_match.sh" <<'SRC'
grep -P '\d\d\d\d' f.txt
SRC
cat > "$D/src/lookbehind_o.sh" <<'SRC'
grep -oP '(?<=a)b' f.txt
SRC
cat > "$D/src/lazy.sh" <<'SRC'
grep -P 'a+?b' f.txt
SRC
cat > "$D/src/backref.sh" <<'SRC'
grep -P '(a)\1' f.txt
SRC
cat > "$D/src/boundary.sh" <<'SRC'
grep -P '\bfoo\b' f.txt
SRC
cat > "$D/src/multi_pattern.sh" <<'SRC'
grep -P -e '\d' -e 'x' f.txt
SRC

case_ digit_filter      accepted "$D/src/digit_filter.sh"
case_ only_matching     accepted "$D/src/only_matching.sh"
case_ not_word          accepted "$D/src/not_word.sh"
case_ possessive        accepted "$D/src/possessive.sh"
case_ atomic            accepted "$D/src/atomic.sh"
case_ count             accepted "$D/src/count.sh"
case_ invert            accepted "$D/src/invert.sh"
case_ case              accepted "$D/src/case.sh"
case_ quiet             accepted "$D/src/quiet.sh"
case_ dash_pattern      accepted "$D/src/dash_pattern.sh"
case_ var_pattern       accepted "$D/src/var_pattern.sh"
case_ non_match         accepted "$D/src/non_match.sh"
case_ lookbehind_o      refused  "$D/src/lookbehind_o.sh"
case_ lazy              refused  "$D/src/lazy.sh"
case_ backref           refused  "$D/src/backref.sh"
case_ boundary          refused  "$D/src/boundary.sh"
case_ multi_pattern     refused  "$D/src/multi_pattern.sh"

# the repaired shape: the separator must still stand in front of the pattern
if command grep -qE $'["\x27]--["\x27]' "$D/dash_pattern/pass.c" && \
   command grep -qE $'["\x27]--["\x27]' "$D/dash_pattern/pass.pl"; then
  ok "dash_pattern keeps the -- separator"
else
  bad "dash_pattern: the emitted call has no -- separator"
fi

# the translated pattern text reached the pattern slot
if command grep -qF '[0-9]+' "$D/digit_filter/pass.c" && \
   command grep -qF '[0-9]+' "$D/digit_filter/pass.pl"; then
  ok "digit_filter pattern slot is [0-9]+"
else
  bad "digit_filter: pattern slot is not the translated [0-9]+"
fi

# backend toolchains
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
