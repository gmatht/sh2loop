#!/usr/bin/env bash
# check-js-backends-overrides.sh — report backend-specific JS override overlays.
#
# An override (sh2perl/backends/<lang>/js-backends-overrides/) is the ONLY
# permitted way for one backend to diverge from the shared js-backends source.
# The shared symlink must stay intact. This script lists overlays and exits 0;
# it is informational, not a failure gate (no backend uses one today).
#
#   ./harness/check-js-backends-overrides.sh
set -u

ROOT="${SH2_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
BACKENDS="$ROOT/sh2perl/backends"

found=0
for dir in "$BACKENDS"/*/; do
  [ -d "$dir" ] || continue
  name="$(basename "$dir")"
  ov="${dir}js-backends-overrides"
  if [ -d "$ov" ]; then
    found=1
    echo "[$name] overlay present:"
    (cd "$ov" && find . -type f | sed 's#^\./#  #')
  fi
done

if [ "$found" -eq 0 ]; then
  echo "check-js-backends-overrides: no overlays in use (all backends use the shared source)."
fi
exit 0
