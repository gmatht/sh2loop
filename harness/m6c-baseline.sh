#!/usr/bin/env bash
# Re-run the M6a/M6b pinned gates and list the body shellTextArgv sites using the
# census's own render + body/helper split, so the site list reconciles with
# body.shellTextArgv.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

echo "=== pinned gates ==="
bash harness/py-static.sh --quiet 2>&1 | tail -n 1

echo "=== seam counts (census --json, body split) ==="
bash harness/py-idiom-census.sh --json 2>/dev/null \
  | python3 -c 'import sys,json; d=json.load(sys.stdin); print("bashReentry",d.get("bashReentry"),"shellTextArgv",d.get("shellTextArgv"),"bashText",d.get("bashText"),"bashSeamsIn",d.get("bashSeamsIn"),"sh_bash_in_defs",d.get("sh_bash_in_defs"),"helperDefs",d.get("helperDefs"),"programs",d.get("programs"))'

echo "=== body shellTextArgv sites (rendered text, census split) ==="
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
CLI="${OTRANSPILERL_BIN:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}"
EX="$ROOT/sh2perl/examples"
for f in "$EX"/*.sh; do
  name=$(basename "$f" .sh)
  if "$CLI" --target py "$f" > "$work/$name.py" 2>/dev/null && [ -s "$work/$name.py" ]; then
    :
  fi
done
mkdir -p "$work/body" "$work/helper"
for py in "$work"/*.py; do
  awk -v b="$work/body/$(basename "$py")" -v h="$work/helper/$(basename "$py")" \
    'BEGIN { helper = 0 }
     /^def __sh_/ { helper = 1; print > h; next }
     !/^[ \t]*$/ && /^[^ \t]/ { helper = 0 }
     { if (helper) print > h; else print > b }' "$py"
done
grep -nE '^[^#]*__sh_cap\(\["bash", "-c",' "$work/body"/*.py || true
