#!/bin/bash
# harness/rs-determinism-chunked.sh — canonical rs-determinism runner.
# Runs rs-determinism.sh per 3-char prefix (parallel batches) so the
# full corpus completes. Resumable: completed prefixes are skipped.
# Usage: bash harness/rs-determinism-chunked.sh [--quiet]
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EX="${RS_DET_EXAMPLES:-$ROOT/sh2perl/examples}"
[ -d "$EX" ] || { echo "rs-determinism-chunked: corpus missing: $EX" >&2; exit 2; }

quiet=0
for a in "$@"; do
  case "$a" in
    --quiet) quiet=1 ;;
    *) echo "rs-determinism-chunked: unknown argument $a" >&2; exit 2 ;;
  esac
done

export TMPDIR="${TMPDIR:-/tmp}"
export RS_DETERMINISM_NO_CHUNK=1

STATE="${RS_DET_STATE:-/tmp/rs_det_chunked_state}"
mkdir -p "$STATE"

# 3-char prefixes
prefixes=$(cd "$EX" && ls *.sh 2>/dev/null | sed 's/^\(...\).*/\1/' | sort -u)

MAX_PARALLEL=6
total_programs=0
total_ok=1
agg_repeat=0
agg_rayon1=0
agg_copytree=0
agg_leaks=0
chunk_count=0
fail_chunks=""

run_one() {
  local p=$1
  local out rc
  out=$(bash "$ROOT/harness/rs-determinism.sh" "$p" --quiet 2>&1)
  rc=$?
  if [ "$rc" = 0 ]; then
    echo "$out" > "$STATE/$p.ok"
  else
    echo "$out" > "$STATE/$p.fail"
  fi
  echo "$rc" > "$STATE/$p.rc"
}

# Build list of prefixes that still need to run
todo=()
for p in $prefixes; do
  if [ -f "$STATE/$p.ok" ]; then
    continue
  fi
  todo+=("$p")
done

# Run in batches
batch=()
for p in "${todo[@]}"; do
  batch+=("$p")
  if [ ${#batch[@]} -ge $MAX_PARALLEL ]; then
    for bp in "${batch[@]}"; do
      run_one "$bp" &
    done
    wait
    batch=()
  fi
done
if [ ${#batch[@]} -gt 0 ]; then
  for bp in "${batch[@]}"; do
    run_one "$bp" &
  done
  wait
fi

# Aggregate from all state files
for p in $prefixes; do
  chunk_count=$((chunk_count + 1))
  if [ -f "$STATE/$p.ok" ]; then
    out=$(cat "$STATE/$p.ok")
    rc=0
  elif [ -f "$STATE/$p.fail" ]; then
    out=$(cat "$STATE/$p.fail")
    rc=1
  else
    out=""
    rc=1
  fi
  if [ "$rc" != 0 ]; then
    total_ok=0
    fail_chunks="$fail_chunks $p"
  fi
  n=$(echo "$out" | sed -n 's/.*: \([0-9]*\) programs.*/\1/p')
  total_programs=$((total_programs + ${n:-0}))
  r=$(echo "$out" | sed -n 's/.*repeat=\([0-9]*\).*/\1/p')
  y=$(echo "$out" | sed -n 's/.*rayon1=\([0-9]*\).*/\1/p')
  c=$(echo "$out" | sed -n 's/.*copytree=\([0-9]*\).*/\1/p')
  l=$(echo "$out" | sed -n 's/.*leaks=\([0-9]*\).*/\1/p')
  agg_repeat=$((agg_repeat + ${r:-0}))
  agg_rayon1=$((agg_rayon1 + ${y:-0}))
  agg_copytree=$((agg_copytree + ${c:-0}))
  agg_leaks=$((agg_leaks + ${l:-0}))
done

echo "rs determinism (chunked): programs=$total_programs ok=$([ $total_ok = 1 ] && echo true || echo false) repeat=$agg_repeat rayon1=$agg_rayon1 copytree=$agg_copytree leaks=$agg_leaks chunks=$chunk_count"
if [ "$total_ok" = 1 ] && [ "$agg_leaks" = 0 ]; then
  rm -rf "$STATE"
  exit 0
else
  echo "failed chunks:$fail_chunks" >&2
  exit 1
fi