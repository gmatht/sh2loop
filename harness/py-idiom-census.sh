#!/bin/bash
# harness/py-idiom-census.sh — how much non-idiomatic python the core emits.
#
# `fail-py` asks "does it run"; this asks "is the emitted code worth
# reading, and what does it cost at runtime". It renders every corpus
# example with the core's `--target py` path and counts the structural
# artifacts a python reader would not write, plus the helper calls that
# cost ~115 ns each in a hot loop.
#
# Every counter is SCOPE-SPLIT: `body` is the top-level program code,
# `helper` is everything inside a `def __sh_` preamble helper. A helper
# owns its `def` line and every indented line after it; the next
# top-level statement ends it. The flat keys are still the totals, so a
# recorded trend line keeps its meaning; the split is what the targets
# are about — `rcStores`, `while` and `range` count helper code the
# reader never sees, and a helper is a cost, not debt
# (docs/PY-IDIOM-MISSION.md §2).
#
# `programs`, `emitFailed`, `bashRejected`, `todoFiles` and
# `unusedHelpers` are per-file / per-helper-set facts and stay unscoped.
#
#   ./harness/py-idiom-census.sh            full report
#   ./harness/py-idiom-census.sh --quiet    one summary line
#   ./harness/py-idiom-census.sh --json     machine-readable counters
#                                           (flat totals + body/helper)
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

# ── scope split: program body vs `def __sh_` helper preamble ──────────
mkdir -p "$work/body" "$work/helper"
for py in "$work"/*.py; do
  [ -f "$py" ] || continue
  awk -v b="$work/body/$(basename "$py")" -v h="$work/helper/$(basename "$py")" '
    BEGIN { helper = 0 }
    /^def __sh_/ { helper = 1; print > h; next }
    !/^[ \t]*$/ && /^[^ \t]/ { helper = 0 }
    { if (helper) print > h; else print > b }
  ' "$py"
done

ALL=("$work"/*.py)
BODY=("$work/body"/*.py)
HELPER=("$work/helper"/*.py)
count()        { cat "${ALL[@]}" 2>/dev/null | command grep -cE "$1"; }
count_body()   { cat "${BODY[@]}" 2>/dev/null | command grep -cE "$1"; }
count_helper() { cat "${HELPER[@]}" 2>/dev/null | command grep -cE "$1"; }
# tally NAME PATTERN -> NAME (total), NAME_body, NAME_helper
tally() {
  local pb ph
  pb=$(count_body "$2"); ph=$(count_helper "$2")
  eval "$1=$((pb + ph))"
  eval "${1}_body=$pb"
  eval "${1}_helper=$ph"
}
files_with() { command grep -lE "$1" "${ALL[@]}" 2>/dev/null | wc -l; }

# totals come from the unsplit stream (the split rewrites a final line that
# lacks its newline); the helper side is the remainder, so they partition
lines=$(cat "${ALL[@]}" 2>/dev/null | wc -l)
bytes=$(cat "${ALL[@]}" 2>/dev/null | wc -c)
lines_body=$(cat "${BODY[@]}" 2>/dev/null | wc -l); lines_helper=$((lines - lines_body))
bytes_body=$(cat "${BODY[@]}" 2>/dev/null | wc -c); bytes_helper=$((bytes - bytes_body))

tally rc_zero '__sh_rc = 0($| )'
rc_all=$(count '__sh_rc = ')
rc_all_body=$(count_body '__sh_rc = ')
rc_other=$((rc_all - rc_zero))
rc_other_body=$((rc_all_body - rc_zero_body))
rc_other_helper=$((rc_other - rc_other_body))
tally line_comments ' # line [0-9]+'
tally scalar '__sh_scalar\('
tally atoi '__sh_atoi\('
tally atoi_int '__sh_atoi\(int\('
tally helper_defs '^def __sh_'
tally helper_sites '__sh_[a-z_0-9]+\('
tally todo 'TODO\(unsupported\)'
todo_files=$(files_with 'TODO\(unsupported\)')
tally fnvalue 'sh2_fnValue'
tally bash_reentry '__sh_bash\('
tally fstrings 'f"'
tally concat '\+ str\('
tally ran '__sh_ran[0-9]'
# ── mission classes (docs/PY-IDIOM-MISSION.md §2) ──────────────────
tally predecl '^[A-Za-z_][A-Za-z0-9_]* = (""|0|\[\]|\{\})$'
tally strnum '^[A-Za-z_][A-Za-z0-9_]* = "-?[0-9]+"$'
tally rc_stores '^ *__sh_rc = '
tally while_loops '^ *while '
tally range_loops 'range\('
tally sys_exit 'sys\.exit\('
# an unused helper = a def whose name is called at most as many times as it
# is defined (one def per program that needs it). Helper-set-wide, unscoped.
unused_helpers=0
for h in $(cat "${ALL[@]}" 2>/dev/null \
             | command grep -oE '^def (__sh_[a-z_0-9]+)' \
             | awk '{print $2}' | sort -u); do
  calls=$(cat "${ALL[@]}" 2>/dev/null | command grep -cE "\b$h\(")
  defs=$(cat "${ALL[@]}" 2>/dev/null | command grep -cE "^def $h\(")
  [ "$calls" -le "$defs" ] && unused_helpers=$((unused_helpers + 1))
done
# the one number the mission moves: every class a reader would notice,
# summed (helper counts are NOT in it — a helper is a cost, not debt)
debt=$((predecl + strnum + rc_stores + scalar + atoi + concat + bash_reentry))
debt_body=$((predecl_body + strnum_body + rc_stores_body + scalar_body + atoi_body + concat_body + bash_reentry_body))
debt_helper=$((debt - debt_body))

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
 "idiomDebt": $debt,
 "body": {"lines": $lines_body, "bytes": $bytes_body,
  "rcZero": $rc_zero_body, "rcOther": $rc_other_body, "rcStores": $rc_stores_body, "ranFlags": $ran_body,
  "helperDefs": $helper_defs_body, "helperSites": $helper_sites_body,
  "scalar": $scalar_body, "atoi": $atoi_body, "atoiInt": $atoi_int_body,
  "predecl": $predecl_body, "strNumInit": $strnum_body,
  "whileLoops": $while_loops_body, "rangeLoops": $range_loops_body, "sysExit": $sys_exit_body,
  "fstrings": $fstrings_body, "concatStr": $concat_body, "lineComments": $line_comments_body,
  "todo": $todo_body, "fnValue": $fnvalue_body, "bashReentry": $bash_reentry_body,
  "idiomDebt": $debt_body},
 "helper": {"lines": $lines_helper, "bytes": $bytes_helper,
  "rcZero": $rc_zero_helper, "rcOther": $rc_other_helper, "rcStores": $rc_stores_helper, "ranFlags": $ran_helper,
  "helperDefs": $helper_defs_helper, "helperSites": $helper_sites_helper,
  "scalar": $scalar_helper, "atoi": $atoi_helper, "atoiInt": $atoi_int_helper,
  "predecl": $predecl_helper, "strNumInit": $strnum_helper,
  "whileLoops": $while_loops_helper, "rangeLoops": $range_loops_helper, "sysExit": $sys_exit_helper,
  "fstrings": $fstrings_helper, "concatStr": $concat_helper, "lineComments": $line_comments_helper,
  "todo": $todo_helper, "fnValue": $fnvalue_helper, "bashReentry": $bash_reentry_helper,
  "idiomDebt": $debt_helper}}
EOF
  exit 0
fi

pf() { printf '%s %s (b%s/h%s)' "$1" "$2" "$3" "$4"; }
if [ "$quiet" = 0 ]; then
  echo "programs rendered: $rendered (emit failed: $failed, bash -n rejected: $unparseable)"
  echo "scope: body = top-level program code, helper = inside \`def __sh_\` (a helper is a cost, not debt)"
  echo "$(pf 'lines:' "$lines" "$lines_body" "$lines_helper")  $(pf 'bytes:' "$bytes" "$bytes_body" "$bytes_helper")"
  echo "status: $(pf '__sh_rc=0' "$rc_zero" "$rc_zero_body" "$rc_zero_helper")  $(pf '__sh_rc=<other>' "$rc_other" "$rc_other_body" "$rc_other_helper")  $(pf stores "$rc_stores" "$rc_stores_body" "$rc_stores_helper")  $(pf ran-flags "$ran" "$ran_body" "$ran_helper")"
  echo "helpers: $(pf defs "$helper_defs" "$helper_defs_body" "$helper_defs_helper")  $(pf '__sh_* call sites' "$helper_sites" "$helper_sites_body" "$helper_sites_helper")  unused $unused_helpers (helper-set-wide)  $(pf scalar "$scalar" "$scalar_body" "$scalar_helper")  $(pf atoi "$atoi" "$atoi_body" "$atoi_helper")  $(pf 'atoi(int(' "$atoi_int" "$atoi_int_body" "$atoi_int_helper")"
  echo "shape: $(pf predecl "$predecl" "$predecl_body" "$predecl_helper")  $(pf strNumInit "$strnum" "$strnum_body" "$strnum_helper")  $(pf while "$while_loops" "$while_loops_body" "$while_loops_helper")  $(pf range "$range_loops" "$range_loops_body" "$range_loops_helper")  $(pf sys.exit "$sys_exit" "$sys_exit_body" "$sys_exit_helper")"
  echo "string: $(pf f-strings "$fstrings" "$fstrings_body" "$fstrings_helper")  $(pf concat-+-str "$concat" "$concat_body" "$concat_helper")  $(pf 'line comments' "$line_comments" "$line_comments_body" "$line_comments_helper")"
  echo "gaps: $(pf 'TODO markers' "$todo" "$todo_body" "$todo_helper") in $todo_files programs  $(pf fnValue "$fnvalue" "$fnvalue_body" "$fnvalue_helper")  $(pf bash-reentry "$bash_reentry" "$bash_reentry_body" "$bash_reentry_helper")"
  echo "idiom debt: $debt (b$debt_body/h$debt_helper) (predecl+strNumInit+rcStores+scalar+atoi+concat+reentry)"
fi
echo "py idiom census: $rendered programs, $lines lines, rc0 $rc_zero, rcOther $rc_other, scalar $scalar, atoi $atoi, helperDefs $helper_defs, todo $todo/$todo_files, lineComments $line_comments, bashReentry $bash_reentry, predecl $predecl, strNumInit $strnum, rcStores $rc_stores, concatStr $concat, debt $debt"
if [ "$quiet" = 1 ]; then
  echo "  body/helper: rcStores $rc_stores_body/$rc_stores_helper, while $while_loops_body/$while_loops_helper, range $range_loops_body/$range_loops_helper, predecl $predecl_body/$predecl_helper, debt $debt_body/$debt_helper"
fi
exit 0
