#!/usr/bin/env bash
# check-js-backends-symlink.sh — drift guard for the shared JS backend source.
#
# Every JS backend worktree (except the `go` template and `c`, which keep a
# real copy) must expose js-backends as a symlink to ../../js-backends. A real
# directory there means someone replaced the shared source with a private copy,
# which is exactly the drift this guard catches.
#
#   ./harness/check-js-backends-symlink.sh
#
# Exit 1 = a backend is missing the symlink or points elsewhere.

set -uo pipefail

ROOT="${SH2_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$ROOT" || exit 2

SH2PERL="$ROOT/sh2perl"
BACKENDS="$SH2PERL/backends"
SHARED="$SH2PERL/js-backends"

if [ ! -d "$SHARED" ]; then
  echo "check-js-backends-symlink: shared source missing at $SHARED" >&2
  exit 2
fi

# Backends that are intentionally NOT symlinked to the shared source.
EXCLUDE="go c --gate"

# List real backend worktree dirs.
mapfile -t DIRS < <(find "$BACKENDS" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null | sort)

bad=0
checked=0
for name in "${DIRS[@]}"; do
  case " $EXCLUDE " in *" $name "*) continue ;; esac
  checked=$((checked + 1))
  link="$BACKENDS/$name/js-backends"
  if [ ! -L "$link" ]; then
    echo "MISSING-SYMLINK: $name/js-backends is not a symlink" >&2
    bad=$((bad + 1))
    continue
  fi
  target="$(readlink "$link")"
  if [ "$target" != "../../js-backends" ]; then
    echo "WRONG-TARGET: $name/js-backends -> $target (expected ../../js-backends)" >&2
    bad=$((bad + 1))
    continue
  fi
  # Resolve to be sure it actually reaches the shared source.
  if [ ! -d "$link/" ]; then
    echo "BROKEN-SYMLINK: $name/js-backends does not resolve" >&2
    bad=$((bad + 1))
  fi
done

if [ "$bad" -gt 0 ]; then
  echo "check-js-backends-symlink: $bad of $checked backend(s) failed." >&2
  exit 1
fi

echo "check-js-backends-symlink: $checked backend(s) OK, all symlinked to ../../js-backends."
exit 0
