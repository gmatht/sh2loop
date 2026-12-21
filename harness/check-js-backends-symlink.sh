#!/usr/bin/env bash
# Drift guard for the shared JS backend source.
# Every backend worktree's js-backends must be a symlink to ../../js-backends.
# Exit 1 on drift.
set -uo pipefail

ROOT="${SH2_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
SH2PERL="$ROOT/sh2perl"
BACKENDS="$SH2PERL/backends"
SHARED="$SH2PERL/js-backends"

[ -d "$SHARED" ] || { echo "shared source missing: $SHARED" >&2; exit 2; }

bad=0 checked=0
for dir in "$BACKENDS"/*/; do
  [ -d "$dir" ] || continue
  name="$(basename "$dir")"
  [ "$name" = "go" ] && continue   # go keeps a real copy (template)
  [ "$name" = "--gate" ] && continue
  checked=$((checked + 1))
  link="${dir}js-backends"
  if [ ! -L "$link" ]; then
    echo "MISSING-SYMLINK: $name/js-backends" >&2; bad=$((bad+1)); continue
  fi
  if [ "$(readlink "$link")" != "../../js-backends" ]; then
    echo "WRONG-TARGET: $name/js-backends -> $(readlink "$link")" >&2; bad=$((bad+1)); continue
  fi
  [ -d "$link/" ] || { echo "BROKEN-SYMLINK: $name/js-backends" >&2; bad=$((bad+1)); }
done

[ "$bad" -eq 0 ] || { echo "check-js-backends-symlink: $bad of $checked failed" >&2; exit 1; }
echo "check-js-backends-symlink: $checked backend(s) OK"
