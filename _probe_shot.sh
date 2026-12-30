#!/bin/bash
# probe the 9 todoShopt programs on both gates, one pass each, no corpus-wide run.
set -u
ROOT="/home/john/src/sh2loop"
cd "$ROOT" || exit 1

PROCS="074_shopt shopt-quiet-flag 010_pattern_matching 037_pattern_matching_extglob 038_pattern_matching_nocase 064_04_extended_glob_patterns 064_hard_to_generate 070_gnuisms_thorough at-in-test"

rm -f /tmp/fail_py/verdicts.log /tmp/fail_py/fails.txt

echo "=== fail-py (python gate) ==="
for p in $PROCS; do
  bash harness/fail-py "$p" 2>/dev/null
done

echo "=== fail (perl gate) ==="
for p in $PROCS; do
  ./fail "$p" 2>/dev/null
done
