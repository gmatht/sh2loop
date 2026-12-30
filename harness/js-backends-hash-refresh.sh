#!/usr/bin/env bash
# js-backends-hash-refresh.sh — refresh every backend's .js-backends-hash pin
# to match the current shared JS backend source.
#
# Run after editing sh2perl/js-backends so the drift guard stays green:
#   harness/js-backends-hash-refresh.sh
# Exit 0 on success.
set -eu
ROOT="${SH2_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
SHARED="$ROOT/sh2perl/js-backends"
BACKENDS="$ROOT/sh2perl/backends"
[ -d "$SHARED" ] || { echo "shared source missing: $SHARED" >&2; exit 2; }

cur_hash="$(SH2_ROOT="$ROOT" "$ROOT/harness/js-backends-hash.sh")"
echo "current shared hash: $cur_hash"

n=0
for dir in "$BACKENDS"/*/; do
  [ -d "$dir" ] || continue
  name="$(basename "$dir")"
  [ "$name" = "--gate" ] && continue
  pin="${dir}.js-backends-hash"
  printf '%s\n' "$cur_hash" > "$pin"
  n=$((n+1))
  echo "refreshed: $name"
done
echo "refreshed $n pin(s)"
