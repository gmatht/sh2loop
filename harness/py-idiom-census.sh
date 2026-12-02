#!/bin/bash
# harness/py-idiom-census.sh — how much non-idiomatic python the core emits.
#
# `fail-py` asks "does it run"; this asks "is the emitted code worth
# reading, and what does it cost at runtime". It renders every corpus
# example with the core's `--target py` path and counts the structural
# artifacts a python reader would not write, plus the helper calls that
# cost ~115 ns each in a hot loop.
#
#   ./harness/py-idiom-census.sh            full report
#   ./harness/py-idiom-census.sh --quiet    one summary line
#   ./harness/py-idiom-census.sh --json     machine-readable counters
#   ./harness/py-idiom-census.sh <prefix>   only examples whose name starts
#
# The COUNTS are trend lines, not a verdict: a change is judged by which
# class it removes without fail-py regressing. `# line` is opt-in now
# (SH2_PY_LINE_COMMENTS=1), so its count should be 0.
#
# Mission contract: docs/PY-IDIOM-MISSION.md. Baseline: harness/py-idiom-pins.txt.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI="${OTRANSPILERL_BIN:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}"
EX="$ROOT/sh2perl/examples"
[ -x "$CLI" ] || { echo "py-idiom-census: CLI missing: $CLI" >&2; exit 2; }

quiet=0; json=0; prefix=""
for a in "$@"; do
  case "$a" in
    --quiet) quiet=1 ;;
    --json) json=1 ;;
    -*) echo "py-idiom-census: unknown argument $a" >&2; exit 2 ;;
    *) prefix="$a" ;;
  esac
done
work=$(mktemp -d) || exit 1
trap 'rm -rf "$work"' EXIT

rendered=0; failed=0; unparseable=0
for f in "$EX"/"$prefix"*.sh; do
  [ -f "$f" ] || continue
  bash -n "$f" 2>/dev/null || { unparseable=$((unparseable + 1)); continue; }
  name=$(basename "$f" .sh)
  if "$CLI" --target py "$f" > "$work/$name.py" 2>/dev/null && [ -s "$work/$name.py" ]; then
    rendered=$((rendered + 1))
  else
    rm -f "$work/$name.py"; failed=$((failed + 1))
  fi
done

count() { cat "$work"/*.py 2>/dev/null | command grep -cE "$1"; }
files_with() { command grep -lE "$1" "$work"/*.py 2>/dev/null | wc -l; }

lines=$(cat "$work"/*.py 2>/dev/null | wc -l)
bytes=$(cat "$work"/*.py 2>/dev/null | wc -c)
rc_zero=$(count '__sh_rc = 0($| )')
rc_other=$(count '__sh_rc = ')
rc_other=$((rc_other - rc_zero))
line_comments=$(count ' # line [0-9]+')
scalar=$(count '__sh_scalar\(')
atoi=$(count '__sh_atoi\(')
atoi_int=$(count '__sh_atoi\(int\(')
helper_defs=$(count '^def __sh_')
helper_sites=$(count '__sh_[a-z_0-9]+\(')
todo=$(count 'TODO\(unsupported\)')
todo_files=$(files_with 'TODO\(unsupported\)')
fnvalue=$(count 'sh2_fnValue')
bash_reentry=$(count '__sh_bash\(')
fstrings=$(count 'f"')
concat=$(count '\+ str\(')
ran=$(count '__sh_ran[0-9]')
# ── mission classes (docs/PY-IDIOM-MISSION.md §2) ──────────────────
predecl=$(count '^[A-Za-z_][A-Za-z0-9_]* = (""|0|\[\]|\{\})$')
strnum=$(count '^[A-Za-z_][A-Za-z0-9_]* = "-?[0-9]+"$')
rc_stores=$(count '^ *__sh_rc = ')
while_loops=$(count '^ *while ')
range_loops=$(count 'range\(')
sys_exit=$(count 'sys\.exit\(')
# an unused helper = a def whose name is called at most as many times as it
# is defined (one def per program that needs it)
unused_helpers=0
for h in $(cat "$work"/*.py 2>/dev/null \
             | command grep -oE '^def (__sh_[a-z_0-9]+)' \
             | awk '{print $2}' | sort -u); do
  calls=$(cat "$work"/*.py 2>/dev/null | command grep -cE "\b$h\(")
  defs=$(cat "$work"/*.py 2>/dev/null | command grep -cE "^def $h\(")
  [ "$calls" -le "$defs" ] && unused_helpers=$((unused_helpers + 1))
done
# the one number the mission moves: every class a reader would notice,
# summed (helper counts are NOT in it — a helper is a cost, not debt)
debt=$((predecl + strnum + rc_stores + scalar + atoi + concat + bash_reentry))

if [ "$json" = 1 ]; then
  cat <<EOF
{"programs": $rendered, "emitFailed": $failed, "bashRejected": $unparseable,
 "lines": $lines, "bytes": $bytes,
 "rcZero": $rc_zero, "rcOther": $rc_other, "rcStores": $rc_stores, "ranFlags": $ran,
 "helperDefs": $helper_defs, "helperSites": $helper_sites, "unusedHelpers": $unused_helpers,
 "scalar": $scalar, "atoi": $atoi, "atoiInt": $atoi_int,
 "predecl": $predecl, "strNumInit": $strnum,
 "whileLoops": $while_loops, "rangeLoops": $range_loops, "sysExit": $sys_exit,
 "fstrings": $fstrings, "concatStr": $concat, "lineComments": $line_comments,
 "todo": $todo, "todoFiles": $todo_files, "fnValue": $fnvalue, "bashReentry": $bash_reentry,
 "idiomDebt": $debt}
EOF
  exit 0
fi

if [ "$quiet" = 0 ]; then
  echo "programs rendered: $rendered (emit failed: $failed, bash -n rejected: $unparseable)"
  echo "lines: $lines  bytes: $bytes"
  echo "status: __sh_rc=0 $rc_zero  __sh_rc=<other> $rc_other  stores $rc_stores  ran-flags $ran"
  echo "helpers: defs $helper_defs  __sh_* call sites $helper_sites  unused $unused_helpers  scalar $scalar  atoi $atoi  atoi(int( $atoi_int"
  echo "shape: predecl $predecl  strNumInit $strnum  while $while_loops  range $range_loops  sys.exit $sys_exit"
  echo "string: f-strings $fstrings  concat-+-str $concat  line comments $line_comments"
  echo "gaps: TODO markers $todo in $todo_files programs  fnValue $fnvalue  bash-reentry $bash_reentry"
  echo "idiom debt: $debt (predecl+strNumInit+rcStores+scalar+atoi+concat+reentry)"
fi
echo "py idiom census: $rendered programs, $lines lines, rc0 $rc_zero, rcOther $rc_other, scalar $scalar, atoi $atoi, helperDefs $helper_defs, todo $todo/$todo_files, lineComments $line_comments, bashReentry $bash_reentry, predecl $predecl, strNumInit $strnum, rcStores $rc_stores, concatStr $concat, debt $debt"
exit 0
