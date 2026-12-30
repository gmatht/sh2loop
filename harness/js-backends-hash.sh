#!/usr/bin/env bash
# js-backends-hash.sh — print a deterministic hash of the shared JS backend source.
#
# Use it to pin a backend to a specific version of the shared source:
#   hash=$(harness/js-backends-hash.sh)
#   echo "$hash" > backends/<lang>/.js-backends-hash
# A backend that records this file can be checked later against the current
# shared source to detect drift even when the symlink itself is intact.
set -eu
ROOT="${SH2_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
SHARED="$ROOT/sh2perl/js-backends"
# Sort file list for determinism; hash paths + contents.
( cd "$SHARED" && find . -type f -not -name 'CHANGELOG.md' -print0 | LC_ALL=C sort -z | xargs -0 sha256sum ) | sha256sum | cut -d' ' -f1
