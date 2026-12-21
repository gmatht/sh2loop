#!/usr/bin/env bash
# Run every JS backend's probe suite and print a pass/fail table.
#   --json   print machine-readable JSON instead of the table.
set -u

ROOT="${SH2_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
BACKENDS="$ROOT/sh2perl/backends"

JSON=0
FILTER=""
for arg in "$@"; do
  case "$arg" in
    --json) JSON=1 ;;
    *) FILTER="$arg" ;;
  esac
done

rows=() any_fail=0 checked=0
json_entries=()
first=1

for dir in "$BACKENDS"/*/; do
  [ -d "$dir" ] || continue
  name="$(basename "$dir")"
  [ "$name" = "go" ] && continue
  [ "$name" = "--gate" ] && continue
  [ -n "$FILTER" ] && [ "$name" != "$FILTER" ] && continue

  link="${dir}js-backends"
  checked=$((checked + 1))
  if [ ! -L "$link" ]; then
    rows+=( "$(printf '%-14s %-12s %-12s %s' "$name" "MISSING" "MISSING" "NO-SYMLINK")" )
    json_entries+=( "{\"backend\":\"$name\",\"probes\":null,\"cross_check\":null,\"status\":\"NO-SYMLINK\"}" )
    any_fail=1; continue
  fi

  probe_out="$(cd "$link" && bash run-probes-temp.sh 2>&1)"; probe_rc=$?
  cross_out="$(cd "$link" && node _cross_check_probes.mjs 2>&1)"; cross_rc=$?

  p="$(printf '%s\n' "$probe_out" | command grep -oE 'pass=[0-9]+' | tail -1 | cut -d= -f2)/$(printf '%s\n' "$probe_out" | command grep -oE 'total=[0-9]+' | tail -1 | cut -d= -f2)"
  c="$(printf '%s\n' "$cross_out" | command grep -oE 'pass=[0-9]+' | tail -1 | cut -d= -f2)/$(printf '%s\n' "$cross_out" | command grep -oE 'total=[0-9]+' | tail -1 | cut -d= -f2)"
  [ -z "${p%%/*}" ] && p="?/?"; [ -z "${c%%/*}" ] && c="?/?"
  # quote for JSON
  pj="\"$p\""; [ "$p" = "?/?" ] && pj="null"
  cj="\"$c\""; [ "$c" = "?/?" ] && cj="null"

  status="OK"
  [ "$probe_rc" -eq 0 ] && [ "$cross_rc" -eq 0 ] || { status="FAIL"; any_fail=1; }
  rows+=( "$(printf '%-14s %-12s %-12s %s' "$name" "$p" "$c" "$status")" )
  json_entries+=( "{\"backend\":\"$name\",\"probes\":$pj,\"cross_check\":$cj,\"status\":\"$status\"}" )

  if [ "$status" = "FAIL" ]; then
    echo "=== $name ===" >&2
    [ "$probe_rc" -ne 0 ] && printf '%s\n' "$probe_out" | tail -8 >&2
    [ "$cross_rc" -ne 0 ] && printf '%s\n' "$cross_out" | tail -8 >&2
  fi
done

if [ "$JSON" -eq 1 ]; then
  printf '{"backends":['
  i=0
  for e in "${json_entries[@]:-}"; do
    [ -z "$e" ] && continue
    [ "$i" -gt 0 ] && printf ','
    printf '%s' "$e"
    i=$((i + 1))
  done
  printf '],"checked":%d,"any_fail":%d}\n' "$checked" "$any_fail"
  exit "$any_fail"
fi

echo
printf '%-14s %-12s %-12s %s\n' "BACKEND" "PROBES" "CROSS-CHECK" "STATUS"
printf '%-14s %-12s %-12s %s\n' "-------" "------" "-----------" "------"
for r in "${rows[@]:-}"; do [ -n "$r" ] && echo "$r"; done
echo
echo "backends: $checked, any_fail=$any_fail"
exit "$any_fail"
