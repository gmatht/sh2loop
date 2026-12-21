#!/usr/bin/env bash
# test-js-backends-symlink-resolution.sh — verify each backend's js-backends
# symlink resolves to the shared source on THIS filesystem.
#
# Note: this only proves resolution on the current mount. Windows/WSL 9p mounts
# and different drive letters must be verified separately on a Windows host;
# relative symlinks (../../js-backends) are expected to work there, but that
# has not been measured.
set -u
ROOT="${SH2_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
BACKENDS="$ROOT/sh2perl/backends"
bad=0 checked=0
for dir in "$BACKENDS"/*/; do
  [ -d "$dir" ] || continue
  name="$(basename "$dir")"
  [ "$name" = "go" ] && continue
  [ "$name" = "--gate" ] && continue
  link="${dir}js-backends"
  checked=$((checked + 1))
  if [ ! -L "$link" ]; then echo "NOT-SYMLINK: $name"; bad=$((bad+1)); continue; fi
  if [ ! -e "$link/run-probes-temp.sh" ]; then echo "DOES-NOT-RESOLVE: $name"; bad=$((bad+1)); continue; fi
  echo "RESOLVES: $name -> $(readlink "$link")"
done
echo "checked=$checked bad=$bad"
[ "$bad" -eq 0 ]
