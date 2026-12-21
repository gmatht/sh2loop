#!/usr/bin/env bash
# js-backends-matrix.sh — run every JS backend's probe suite in one step.
#
# For each backend worktree (all except `go`, the real-copy template, and
# `c`/`--gate`), runs:
#   1. run-probes-temp.sh   (working-dir + relative-import smoke)
#   2. _cross_check_probes.mjs (cross-check against the reference namespace)
# and prints a pass/fail table. Exits non-zero if any backend fails either.
#
#   ./harness/js-backends-matrix.sh
#   ./harness/js-backends-matrix.sh <backend>   # single backend
set -u

ROOT="${SH2_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
SUB="$ROOT/sh2perl"
BACKENDS="$SUB/backends"

# Backends that are intentionally NOT symlinked to the shared source.
EXCLUDE="go c --gate"

# Optional single-backend filter.
FILTER="${1:-}"

mapfile -t DIRS < <(find "$BACKENDS" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null | sort)

# Table accumulators.
rows=()
any_fail=0
total_backends=0

for name in "${DIRS[@]}"; do
  case " $EXCLUDE " in *" $name "*) continue ;; esac
  if [ -n "$FILTER" ] && [ "$name" != "$FILTER" ]; then continue; fi
  link="$BACKENDS/$name/js-backends"
  if [ ! -L "$link" ]; then
    rows+=("$(printf '%-14s %-14s %-14s %s' "$name" "MISSING" "MISSING" "NO-SYMLINK")")
    any_fail=1
    total_backends=$((total_backends+1))
    continue
  fi
  dir="$link"
  total_backends=$((total_backends+1))

  # 1. run-probes-temp.sh
  probe_out="$(cd "$dir" && bash run-probes-temp.sh 2>&1)"
  probe_rc=$?
  probe_line="$(printf '%s\n' "$probe_out" | command grep -E '^probes:' | tail -1)"
  probe_summary="${probe_line:-probes: ?}"
  # extract pass/total
  p_pass="$(printf '%s' "$probe_summary" | sed -n 's/.*pass=\([0-9]*\).*/\1/p')"
  p_total="$(printf '%s' "$probe_summary" | sed -n 's/.*total=\([0-9]*\).*/\1/p')"
  [ -z "$p_pass" ] && p_pass="?"
  [ -z "$p_total" ] && p_total="?"

  # 2. cross-check
  cross_out="$(cd "$dir" && node _cross_check_probes.mjs 2>&1)"
  cross_rc=$?
  cross_line="$(printf '%s\n' "$cross_out" | command grep -E '^cross-check:' | tail -1)"
  cross_summary="${cross_line:-cross-check: ?}"
  c_pass="$(printf '%s' "$cross_summary" | sed -n 's/.*pass=\([0-9]*\).*/\1/p')"
  c_total="$(printf '%s' "$cross_summary" | sed -n 's/.*total=\([0-9]*\).*/\1/p')"
  [ -z "$c_pass" ] && c_pass="?"
  [ -z "$c_total" ] && c_total="?"

  status="OK"
  if [ "$probe_rc" -ne 0 ] || [ "$cross_rc" -ne 0 ]; then
    status="FAIL"
    any_fail=1
  fi
  rows+=("$(printf '%-14s %-14s %-14s %s' "$name" "$p_pass/$p_total" "$c_pass/$c_total" "$status")")

  # Print per-backend failure detail.
  if [ "$status" = "FAIL" ]; then
    echo "=== $name: probe rc=$probe_rc, cross rc=$cross_rc ===" >&2
    if [ "$probe_rc" -ne 0 ]; then
      printf '%s\n' "$probe_out" | tail -12 >&2
    fi
    if [ "$cross_rc" -ne 0 ]; then
      printf '%s\n' "$cross_out" | tail -12 >&2
    fi
  fi
done

echo
printf '%-14s %-14s %-14s %s\n' "BACKEND" "PROBES" "CROSS-CHECK" "STATUS"
printf '%-14s %-14s %-14s %s\n' "-------" "------" "-----------" "------"
for r in "${rows[@]}"; do echo "$r"; done
echo
echo "backends: $total_backends, any_fail=$any_fail"

exit "$any_fail"
