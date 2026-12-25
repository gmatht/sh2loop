#!/bin/bash
# M6d helper-classify — classify each helper __sh_bash( line in the census body.
# Usage: ./harness/m6d-classify.sh <census.json>
# Outputs one line per program that has body shellTextArgv sites:
#   program  kind  line  site
# kind: arith_err | pipestatus | plain | other
set -euo pipefail
[ "${1:-}" ] || { echo "usage: $0 <census.json>" >&2; exit 2; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CLI="${OTRANSPILERL_BIN:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}"
EX="$ROOT/sh2perl/examples"
work=$(mktemp -d) || exit 1
trap 'rm -rf "$work"' EXIT
bodydir="$work/body"
mkdir -p "$bodydir"
for f in "$EX"/*.sh; do
  name=$(basename "$f" .sh)
  if "$CLI" --target py "$f" > "$work/$name.py" 2>/dev/null && [ -s "$work/$name.py" ]; then
    awk -v b="$bodydir/$name.py" '
      BEGIN { helper = 0 }
      /^def __sh_/ { helper = 1; print > "/dev/null"; next }
      !/^[ \t]*$/ && /^[^ \t]/ { helper = 0 }
      { if (!helper) print > b }
    ' "$work/$name.py"
  fi
done
echo "# M6d body shellTextArgv site classification"
echo "# kind: arith_err | pipestatus | plain | other"
printf '%s\n' "$bodydir"/*.py | while read -r py; do
  [ -f "$py" ] || continue
  name=$(basename "$py" .py)
  awk -v n="$name" '
    /^[^#]*__sh_cap\(\["bash", "-c",/ {
      raw = $0
      # classify
      if (raw ~ /__sh_bash_in|sh2_pipeline|__sh_exec|__sh_fork_capture|print\(f/) {
        kind = "other"
      } else if (raw ~ /__sh_ps_run|pipestatus|PIPESTATUS|__sh_pipe_status/) {
        kind = "pipestatus"
      } else if (raw ~ /__sh_arith_dollar|arith|\$[\(\)]/) {
        kind = "arith_err"
      } else if (raw ~ /__sh_cap/) {
        kind = "plain"
      } else {
        kind = "other"
      }
      # extract site (first 60 chars of the line after the __sh_cap call)
      sub(/^[^#]*/, "", raw)
      site = raw
      sub(/\["bash", "-c",.*/, "", site)
      if (length(site) > 50) site = substr(site, 1, 50) "..."
      printf "%s\t%s\t%s\n", n, kind, site
    }
  ' "$py"
done | sort -t$'\t' -k1,1
