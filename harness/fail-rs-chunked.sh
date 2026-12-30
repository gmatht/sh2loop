#!/bin/bash
# harness/fail-rs-chunked.sh — canonical fail-rs runner (resumable, sequential).
# Runs the main loop per-prefix sequentially (to survive the 5-minute process
# kill). State is saved per-prefix so a killed run resumes where it left off.
# Usage: bash harness/fail-rs-chunked.sh [--quiet]
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI="${OTRANSPILERL_BIN:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}"
EX="${RS_GATE_EXAMPLES:-$ROOT/sh2perl/examples}"
[ -x "$CLI" ] || { echo "fail-rs-chunked: CLI missing: $CLI" >&2; exit 2; }
[ -d "$EX" ] || { echo "fail-rs-chunked: corpus missing: $EX" >&2; exit 2; }

quiet=0
for a in "$@"; do
  case "$a" in
    --quiet) quiet=1 ;;
    *) echo "fail-rs-chunked: unknown argument $a" >&2; exit 2 ;;
  esac
done

export TMPDIR="${TMPDIR:-/tmp}"
export OTRANSPILERL_BIN="$CLI"
export OTRANSPILERL_SKIP_BUILD=1
export RAYON_NUM_THREADS=1
export RS_FAIL_CHUNKED=1

OUT="${RS_GATE_OUT:-/tmp/fail_rs}"
mkdir -p "$OUT"

STATE="${RS_FAIL_STATE:-/tmp/fail_rs_chunked_state}"
mkdir -p "$STATE"

prefixes=$(cd "$EX" && ls *.sh 2>/dev/null | sed 's/^\(...\).*/\1/' | sort -u)

# --- Main loop per prefix (sequential, resumable) ---
for p in $prefixes; do
  if [ -f "$STATE/$p.done" ]; then
    continue
  fi
  pdir="$STATE/run_$p"
  mkdir -p "$pdir"
  RS_GATE_EXAMPLES="$EX" RS_GATE_OUT="$pdir" RS_FAIL_SKIP_TAIL=1 \
    bash "$ROOT/harness/fail-rs" "$p" >"$pdir/run.log" 2>&1
  rc=$?
  if [ -f "$pdir/verdicts.log" ]; then
    cp "$pdir/verdicts.log" "$STATE/$p.verdicts"
  fi
  echo "$rc" > "$STATE/$p.rc"
  if [ "$rc" = 0 ]; then
    touch "$STATE/$p.done"
  fi
  if [ "$quiet" = 0 ]; then
    pp=$(grep -c " PASS$" "$pdir/verdicts.log" 2>/dev/null || echo 0)
    ff=$(grep -c " FAIL" "$pdir/verdicts.log" 2>/dev/null || echo 0)
    ss=$(grep -c " SKIP" "$pdir/verdicts.log" 2>/dev/null || echo 0)
    echo "prefix $p: pass=$pp fail=$ff skip=$ss rc=$rc"
  fi
done

# Aggregate verdicts from per-prefix logs into main log
LOG="$OUT/verdicts.log"
: > "$LOG"
total_pass=0; total_fail=0; total_skip=0
for p in $prefixes; do
  if [ -f "$STATE/$p.verdicts" ]; then
    cat "$STATE/$p.verdicts" >> "$LOG"
    pp=$(grep -c " PASS$" "$STATE/$p.verdicts" 2>/dev/null); pp=${pp:-0}
    ff=$(grep -c " FAIL" "$STATE/$p.verdicts" 2>/dev/null); ff=${ff:-0}
    ss=$(grep -c " SKIP" "$STATE/$p.verdicts" 2>/dev/null); ss=${ss:-0}
    total_pass=$((total_pass + pp))
    total_fail=$((total_fail + ff))
    total_skip=$((total_skip + ss))
  fi
done

if [ "$quiet" = 0 ]; then
  echo "FAIL-RS main loop: pass=$total_pass fail=$total_fail skip=$total_skip"
fi

# --- Compile sweep (once, resumable) ---
compile_bad=0
if [ ! -f "$STATE/compile.done" ]; then
  if ! RS_COMPILE_EXAMPLES="$EX" "$ROOT/harness/rs-compile.sh" --quiet --cargo >"$OUT/compile.log" 2>&1; then
    compile_bad=1
  fi
  echo "$compile_bad" > "$STATE/compile.rc"
  touch "$STATE/compile.done"
else
  compile_bad=$(cat "$STATE/compile.rc" 2>/dev/null || echo 0)
fi
if [ "$quiet" = 0 ]; then
  if [ "$compile_bad" = 0 ]; then
    echo "FAIL-RS compile-only sweep: every corpus render type-checks"
  else
    echo "FAIL-RS compile-only sweep: FAILED"
    tail -3 "$OUT/compile.log"
  fi
fi

# --- Matcher differential (once, resumable) ---
matcher_bad=0
if [ ! -f "$STATE/matcher.done" ]; then
  if ! "$ROOT/harness/rs-matchers.sh" >"$OUT/matchers.log" 2>&1; then
    matcher_bad=1
  fi
  echo "$matcher_bad" > "$STATE/matcher.rc"
  touch "$STATE/matcher.done"
else
  matcher_bad=$(cat "$STATE/matcher.rc" 2>/dev/null || echo 0)
fi
if [ "$quiet" = 0 ]; then
  if [ "$matcher_bad" = 0 ]; then
    echo "FAIL-RS matcher differential: $(tail -1 "$OUT/matchers.log")"
  else
    echo "FAIL-RS matcher differential: FAILED"
    tail -3 "$OUT/matchers.log"
  fi
fi

echo "FAIL-RS-CHUNKED pass=$total_pass fail=$total_fail skip=$total_skip compile_bad=$compile_bad matcher_bad=$matcher_bad"
if [ "$total_fail" = 0 ] && [ "$compile_bad" = 0 ] && [ "$matcher_bad" = 0 ]; then
  rm -rf "$STATE"
  exit 0
else
  exit 1
fi