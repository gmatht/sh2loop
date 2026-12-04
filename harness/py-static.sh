#!/bin/bash
# harness/py-static.sh — the STATIC gate over every rendered example.
#
# `fail-py` runs the corpus and compares stdout, so it only ever sees the
# paths an example happens to execute. A name the renderer forgot to declare
# in a branch the fixture skips, or an import line nothing names, is invisible
# there and stays invisible until a user hits it. This gate reads ALL the
# emitted text instead: undefined names and unused imports.
#
#   ./harness/py-static.sh             gate against harness/py-static-known.txt
#   ./harness/py-static.sh --quiet     one summary line
#   ./harness/py-static.sh --json      machine-readable counts
#   ./harness/py-static.sh --strict    no baseline: every finding fails
#   ./harness/py-static.sh --update    rewrite the baseline (deliberate only!)
#   ./harness/py-static.sh --keep      leave the rendered tree in /tmp
#   ./harness/py-static.sh <prefix>    only examples whose name starts
#
# Shape pins. `harness/py-golden-shapes.txt` holds must-contain /
# must-not-contain patterns for the three goldens the mission hand-reads
# (010_substring_loop, 055_factorize, 063_09). They run on every invocation
# except `--update`, and a failure is a red even when every census counter is
# flat — a `for` turned back into a `while`, a numeric home back into `atoi`,
# an f-string back into a `+ str(…)` chain. `--update` rewrites the static
# baseline only and deliberately does not run them.
#
# Checker. `python3 -m pyflakes` when it is installed: authoritative scope
# analysis, and the gate keeps only its two classes (`undefined name`,
# `imported but unused`). This box has no pyflakes and no pip, so the fallback
# is `python3 -m py_compile` for the syntax layer plus `py-static-check.py`,
# which decides exactly those two classes over the corpus's own dialect —
# including the two channels a plain scope walk would call false positives
# (`globals()["x"] = …` defines x; an import used only inside a SPAWNED source
# string is a real use). The mode is printed, so a red always says which
# checker made the call.
#
# Exit codes: 0 all green (baseline-only findings reported, not failed),
# 1 a NEW finding (or more instances of a known one), 2 setup problem.
# A baseline entry that no longer reproduces is reported as IMPROVED and does
# not fail the gate — prune it with --update after checking that the reason in
# the baseline still applies. Never add an entry to hide a NEW finding.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI="${OTRANSPILERL_BIN:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}"
EX="$ROOT/sh2perl/examples"
KNOWN="$ROOT/harness/py-static-known.txt"
CHECK="$ROOT/harness/py-static-check.py"
[ -x "$CLI" ] || { echo "py-static: CLI missing: $CLI" >&2; exit 2; }
[ -f "$CHECK" ] || { echo "py-static: checker missing: $CHECK" >&2; exit 2; }
command -v python3 >/dev/null || { echo "py-static: python3 not installed" >&2; exit 2; }

quiet=0; json=0; strict=0; update=0; keep=0; prefix=""
for a in "$@"; do
  case "$a" in
    --quiet) quiet=1 ;;
    --json) json=1 ;;
    --strict) strict=1 ;;
    --update) update=1 ;;
    --keep) keep=1 ;;
    -*) echo "py-static: unknown argument $a" >&2; exit 2 ;;
    *) prefix="$a" ;;
  esac
done

work=$(mktemp -d) || exit 1
[ "$keep" = 1 ] || trap 'rm -rf "$work"' EXIT
mkdir -p "$work/py"

if python3 -m pyflakes --version >/dev/null 2>&1; then
  mode=pyflakes
else
  mode=builtin
fi

rendered=0; emit_failed=0; syntax=0
for f in "$EX"/"$prefix"*.sh; do
  [ -f "$f" ] || continue
  name=$(basename "$f" .sh)
  if "$CLI" --target py "$f" > "$work/py/$name.py" 2>/dev/null && [ -s "$work/py/$name.py" ]; then
    rendered=$((rendered + 1))
  else
    rm -f "$work/py/$name.py"; emit_failed=$((emit_failed + 1))
  fi
done

: > "$work/all.txt"
if [ "$mode" = pyflakes ]; then
  # pyflakes prints `file:line:col: message` (older builds `file:line:`);
  # keep only the two classes and normalise to `basename<TAB>message`.
  python3 -m pyflakes "$work"/py/*.py 2>/dev/null \
    | command grep -E "undefined name|imported but unused|redefinition of unused" \
    | sed -E 's#^.*/([^/]+\.py):[0-9]+(:[0-9]+)?: #\1\t#' >> "$work/all.txt" || true
else
  # syntax layer first (a program that does not compile is a red, not a
  # finding), then the two classes.
  for py in "$work"/py/*.py; do
    [ -f "$py" ] || continue
    if ! python3 -m py_compile "$py" 2>"$work/err.txt"; then
      syntax=$((syntax + 1))
      b=$(basename "$py")
      printf '%s\tinvalid syntax\n' "$b" >> "$work/all.txt"
      command grep -oE "line [0-9]+|SyntaxError: .*|IndentationError: .*" "$work/err.txt" \
        | head -1 | sed "s#^#$b\t#" >> "$work/all.txt" || true
    fi
  done
  python3 "$CHECK" "$work"/py/*.py 2>/dev/null \
    | sed -E 's#^.*/([^/]+\.py):[0-9]+: #\1\t#' >> "$work/all.txt" || true
fi

# findings -> `count<TAB>basename<TAB>message`, stable across line shifts
# (a line number would churn the baseline every time emission changes above).
awk -F'\t' 'NF >= 2 { c[$1 FS $2]++ }
             END { for (k in c) print c[k] "\t" k }' "$work/all.txt" \
  | sort -t"$(printf '\t')" -k2,2 -k3,3 > "$work/actual.txt"

if [ "$update" = 1 ]; then
  {
    echo "# harness/py-static-known.txt — the static gate's recorded debt."
    echo "# Format: count<TAB>basename<TAB>message (line numbers are deliberately"
    echo "# absent: they would churn on every unrelated emission change)."
    echo "# A count can only go DOWN. Adding a line is a deliberate decision about"
    echo "# a pre-existing finding, never a way to pass a change: run --strict and"
    echo "# read every message first."
    cat "$work/actual.txt"
  } > "$KNOWN"
  echo "py-static: baseline rewritten ($(wc -l < "$work/actual.txt") findings)"
  exit 0
fi

# ── golden shape pins ──────────────────────────────────────────────
# A pin is checked against the RENDERED file, so a prefix run skips the
# goldens it did not render (reported as `skipped`, never as a pass).
SHAPES="${PY_SHAPES:-$ROOT/harness/py-golden-shapes.txt}"  # PY_SHAPES is for the self-test
shape_n=0; shape_bad=0; shape_skip=0
: > "$work/shape.txt"
if [ -f "$SHAPES" ]; then
  while IFS="$(printf '\t')" read -r prog kind re; do
    case "$prog" in ''|'#'*) continue ;; esac
    py="$work/py/$prog.py"
    if [ ! -f "$py" ]; then
      shape_skip=$((shape_skip + 1))
      continue
    fi
    shape_n=$((shape_n + 1))
    case "$kind" in
      +) command grep -qE -- "$re" "$py" \
           || { shape_bad=$((shape_bad + 1)); printf 'MISSING\t%s\t%s\n' "$prog" "$re" >> "$work/shape.txt"; } ;;
      -) command grep -qE -- "$re" "$py" \
           && { shape_bad=$((shape_bad + 1)); printf 'PRESENT\t%s\t%s\n' "$prog" "$re" >> "$work/shape.txt"; } ;;
      *) echo "py-static: bad shape pin (expected + or -): $prog $kind $re" >&2; exit 2 ;;
    esac
  done < "$SHAPES"
fi

new=0; more=0; improved=0; known=0
base="$work/base.txt"
if [ "$strict" = 1 ]; then : > "$base"; else cp "$KNOWN" "$base" 2>/dev/null || : > "$base"; fi
command grep -vE '^[[:space:]]*(#|$)' "$base" > "$work/base-clean.txt" || : > "$work/base-clean.txt"

# NOTE `FILENAME==bfile`, not `NR==FNR`: with an EMPTY baseline (--strict, or
# a first run) the two counters are equal on the first line of actual.txt and
# the findings would be folded into an empty "baseline" instead of reported.
report=$(awk -F'\t' -v bfile="$work/base-clean.txt" '
  FILENAME==bfile { if ($1 ~ /^[0-9]+$/) { base[$2 FS $3]=$1 } ; next }
  $1 ~ /^[0-9]+$/ {
    k=$2 FS $3
    if (!(k in base))            { print "NEW\t" $0; n++ }
    else if ($1 > base[k])       { print "MORE\t" $0; m++ }
    else if ($1 < base[k])       { print "IMPROVED\t" $0; i++ }
    else                         { known++ }
    seen[k]=1
  }
  END { for (k in base) if (!(k in seen)) { print "GONE\t" base[k] "\t" k ; g++ } }
  ' "$work/base-clean.txt" "$work/actual.txt")

new=$(printf '%s\n' "$report" | command grep -c '^NEW' || true)
more=$(printf '%s\n' "$report" | command grep -c '^MORE' || true)
improved=$(printf '%s\n' "$report" | command grep -c '^IMPROVED' || true)
gone=$(printf '%s\n' "$report" | command grep -c '^GONE' || true)

if [ "$json" = 1 ]; then
  printf '{"programs": %d, "emitFailed": %d, "checker": "%s", "findings": %d, "new": %d, "more": %d, "improved": %d, "gone": %d, "syntaxErrors": %d, "shapeChecks": %d, "shapeFailed": %d, "shapeSkipped": %d}\n' \
    "$rendered" "$emit_failed" "$mode" "$(wc -l < "$work/actual.txt")" "$new" "$more" "$improved" "$gone" "$syntax" \
    "$shape_n" "$shape_bad" "$shape_skip"
elif [ "$quiet" = 1 ]; then
  echo "py-static: $rendered programs, checker $mode, $(wc -l < "$work/actual.txt") findings, NEW $new, MORE $more, IMPROVED $improved, GONE $gone, shape $shape_n checks/$shape_bad failed/$shape_skip skipped"
else
  echo "py-static: checker=$mode  rendered=$rendered  emit-failed=$emit_failed  syntax-errors=$syntax"
  echo "py-static: findings=$(wc -l < "$work/actual.txt")  new=$new  more=$more  improved=$improved  gone=$gone"
  echo "py-static: shape checks=$shape_n  failed=$shape_bad  skipped=$shape_skip (harness/py-golden-shapes.txt)"
  [ -s "$work/actual.txt" ] && sed 's/^/  /' "$work/actual.txt"
  [ -s "$work/shape.txt" ] && sed 's/^/  /' "$work/shape.txt"
  [ -n "$report" ] && printf '%s\n' "$report" | sed 's/^/  /'
fi

if [ "$shape_bad" -gt 0 ]; then
  echo "py-static: FAIL — a golden shape pin moved ($SHAPES); fix the render or update the pin deliberately" >&2
  exit 1
fi
if [ "$new" -gt 0 ] || [ "$more" -gt 0 ]; then
  echo "py-static: FAIL — a new undefined name or unused import (fix the cause; do not baseline it)" >&2
  exit 1
fi
if [ "$gone" -gt 0 ] || [ "$improved" -gt 0 ]; then
  echo "py-static: prune the baseline (improved/gone above) with --update once the reason is checked"
fi
exit 0
