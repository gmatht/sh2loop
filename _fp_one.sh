#!/usr/bin/env bash
# minimal perl-gate run for one example into a clean tmpdir, capturing the full
# per-test output so we can read the FAIL reason (stdout diff, rc mismatch, etc.)
set -u
ROOT="/home/john/src/sh2loop"
TEST="$1"
TMPD="$(mktemp -d)"
trap 'rm -rf "$TMPD"' EXIT
cd "$TMPD"
OUT="$TMPD/out.log"
perl "$ROOT/.git/wt-fs/fail" "$ROOT/sh2perl/examples/$TEST.sh" >"$OUT" 2>&1
echo "=== $TEST ==="
grep -E "TEST PASSED|FAIL:|passed|failed|of [0-9]|mismatch|stdout|stderr|exit|rc" "$OUT" | tail -20
echo "--- tail ---"
tail -n 25 "$OUT"
