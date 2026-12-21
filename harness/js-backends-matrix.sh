#!/usr/bin/env bash
# Run every JS backend's probe suite and print a pass/fail table.
set -u

ROOT="${SH2_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
BACKENDS="$ROOT/sh2perl/backends"

FILTER="${1:-}"
rows=() any_fail=0 checked=0

for dir in "$BACKENDS"/*/; do
  [ -d "$dir" ] || continue
  name="$(basename "$dir")"
  [ "$name" = "go" ] && continue
  [ "$name" = "--gate" ] && continue
  [ -n "$FILTER" ] && [ "$name" != "$FILTER" ] && continue

  link="${dir}js-backends"
  checked=$((checked + 1))
  if [ ! -L "$link" ]; then
    rows+=("$(printf '%-14s %-12s %-12s %s' "$name" "MISSING" "MISSING" "NO-SYMLINK")")
    any_fail=1; continue
  fi

  probe_out="$(cd "$link" && bash run-probes-temp.sh 2>&1)"; probe_rc=$?
  cross_out="$(cd "$link" && node _cross_check_probes.mjs 2>&1)"; cross_rc=$?

  p="$(printf '%s\n' "$probe_out" | command grep -oE 'pass=[0-9]+' | tail -1 | cut -d= -f2)/$(printf '%s\n' "$probe_out" | command grep -oE 'total=[0-9]+' | tail -1 | cut -d= -f2)"
  c="$(printf '%s\n' "$cross_out" | command grep -oE 'pass=[0-9]+' | tail -1 | cut -d= -f2)/$(printf '%s\n' "$cross_out" | command grep -oE 'total=[0-9]+' | tail -1 | cut -d= -f2)"
  [ -z "${p%%/*}" ] && p="?/?"; [ -z "${c%%/*}" ] && c="?/?"

  status="OK"
  [ "$probe_rc" -eq 0 ] && [ "$cross_rc" -eq 0 ] || { status="FAIL"; any_fail=1; }
  rows+=("$(printf '%-14s %-12s %-12s %s' "$name" "$p" "$c" "$status")")

  if [ "$status" = "FAIL" ]; then
    echo "=== $name ===" >&2
    [ "$probe_rc" -ne 0 ] && printf '%s\n' "$probe_out" | tail -8 >&2
    [ "$cross_rc" -ne 0 ] && printf '%s\n' "$cross_out" | tail -8 >&2
  fi
done

echo
printf '%-14s %-12s %-12s %s\n' "BACKEND" "PROBES" "CROSS-CHECK" "STATUS"
printf '%-14s %-12s %-12s %s\n' "-------" "------" "-----------" "------"
for r in "${rows[@]:-}"; do [ -n "$r" ] && echo "$r"; done
echo
echo "backends: $checked, any_fail=$any_fail"
exit "$any_fail"
