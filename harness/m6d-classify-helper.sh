#!/bin/bash
# M6d helper-side __sh_bash( classification.
# Usage: ./harness/m6d-classify-helper.sh <census.json>
# Outputs one line per program that has helper shellTextArgv sites:
#   program  line  kind
# kind: arith_err | pipestatus | plain | other
set -euo pipefail
[ "${1:-}" ] || { echo "usage: $0 <census.json>" >&2; exit 2; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CLI="${OTRANSPILERL_BIN:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}"
EX="$ROOT/sh2perl/examples"
work=$(mktemp -d) || exit 1
trap 'rm -rf "$work"' EXIT
helperdir="$work/helper"
mkdir -p "$helperdir"
for f in "$EX"/*.sh; do
  name=$(basename "$f" .sh)
  if "$CLI" --target py "$f" > "$work/$name.py" 2>/dev/null && [ -s "$work/$name.py" ]; then
    awk -v h="$helperdir/$name.py" '
      BEGIN { helper = 0 }
      /^def __sh_/ { helper = 1; print > h; next }
      !/^[ \t]*$/ && /^[^ \t]/ { helper = 0 }
      { if (helper) print > h }
    ' "$work/$name.py"
  fi
done
echo "# M6d helper __sh_bash( site classification"
echo "# kind: arith_err | pipestatus | plain | other"
grep -rnE '^[^#]*__sh_bash\(' "$helperdir"/*.py 2>/dev/null | while IFS=: read -r py line content; do
  name=$(basename "$py" .py)
  # classify the site
  if echo "$content" | grep -qE '__sh_ps_run|pipestatus|PIPESTATUS'; then
    kind="pipestatus"
  elif echo "$content" | grep -qE '__sh_arith_dollar|arith|\$[\(\)]'; then
    kind="arith_err"
  elif echo "$content" | grep -qE '__sh_cap'; then
    kind="plain"
  else
    kind="other"
  fi
  # extract the __sh_bash( site (first 80 chars)
  site=$(echo "$content" | sed 's/^[[:space:]]*//' | cut -c1-80)
  printf '%s\t%s\t%s\n' "$name" "$kind" "$site"
done | sort -t$'\t' -k1,1
