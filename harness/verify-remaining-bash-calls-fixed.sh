#!/usr/bin/env bash
set -euo pipefail
cd /home/john/src/sh2loop
CLI=./otranspilerl/target/debug/otranspilerl-cli
[ -x "$CLI" ] || { echo "CLI missing" >&2; exit 2; }
tmp=$(mktemp)
./harness/py-remaining-bash-calls.sh > "$tmp" 2>&1
passed=0
if diff -q harness/py-remaining-bash-calls.report.txt "$tmp" >/dev/null 2>&1; then
  passed=1
  echo "REPRODUCIBLE: second run == stored report (byte-identical)"
fi
if [ -s harness/py-remaining-bash-calls.report.txt ]; then
  passed=$((passed+1))
  echo "REPORT EXISTS: stored report is non-empty"
fi
if [ -s "$tmp" ]; then
  passed=$((passed+1))
  echo "AUDIT RAN: fresh run produced output"
fi
rm -f "$tmp"
if [ "$passed" -lt 3 ]; then exit 1; fi
echo "VERIFICATION PASSED"
