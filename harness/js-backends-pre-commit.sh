#!/bin/sh
# Block committing a private copy of js-backends in backend worktrees.
# The shared source must remain a symlink to ../../js-backends.
branch=$(git symbolic-ref --short HEAD 2>/dev/null) || exit 0
case "$branch" in
  backend/*) ;;
  *) exit 0 ;;
esac
lang=${branch#backend/}
[ "$lang" = "go" ] && exit 0

# js-backends must be a symlink, not a real directory.
if [ -e "js-backends" ] && [ ! -L "js-backends" ]; then
  echo "pre-commit: js-backends is a real directory, not a symlink." >&2
  echo "Restore the shared-source symlink: rm -rf js-backends && ln -s ../../js-backends js-backends" >&2
  exit 1
fi

# Block staging files inside js-backends (would commit a private copy).
if git diff --cached --name-only | grep -q '^js-backends/'; then
  echo "pre-commit: files staged under js-backends/ would commit a private copy." >&2
  echo "Unstage them and keep js-backends as a symlink to ../../js-backends." >&2
  exit 1
fi
exit 0
