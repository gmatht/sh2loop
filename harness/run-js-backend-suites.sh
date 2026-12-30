#!/usr/bin/env bash
# run-js-backend-suites.sh — single entry point for all JS-backend suites.
#
# Runs every JS-backend-related check (probes, cross-check, harnesses, wire,
# exec-gap, matrix, drift guards, symlink resolution, estree contract, dogfood)
# and prints a per-suite OK/FAIL summary. Exits non-zero if any suite fails.
#
# Usage:
#   harness/run-js-backend-suites.sh            # all suites
#   harness/run-js-backend-suites.sh --skip-dogfood   # skip the heavy dogfood scripts
#   harness/run-js-backend-suites.sh --json      # machine-readable summary
set -u

ROOT="${SH2_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$ROOT"

SKIP_DOGFOOD=0
JSON=0
for arg in "$@"; do
  case "$arg" in
    --skip-dogfood) SKIP_DOGFOOD=1 ;;
    --json) JSON=1 ;;
    *) echo "unknown arg: $arg" >&2; exit 2 ;;
  esac
done

suites=()
results=()   # "name|rc|summary"

run_suite() {
  local name="$1"; shift
  local tmpout; tmpout="$(mktemp)"
  "$@" >"$tmpout" 2>&1
  local rc=$?
  local tail; tail="$(tail -n 3 "$tmpout" | tr '\n' ' ')"
  rm -f "$tmpout"
  results+=("$name|$rc|$tail")
  if [ "$rc" -eq 0 ]; then
    echo "OK   $name"
  else
    echo "FAIL $name (rc=$rc)"
    echo "     $tail"
  fi
  return 0
}

echo "=== JS-backend suite runner ==="
echo "root: $ROOT"
echo

# --- core JS-backend suites (shared source) ---
run_suite "probes"            bash sh2perl/js-backends/run-probes-temp.sh
run_suite "cross-check"       node sh2perl/js-backends/_cross_check_probes.mjs
run_suite "harness-js-backends" node sh2perl/js-backends/harness-js-backends.mjs
run_suite "harness_roundtrip"  bash sh2perl/js-backends/harness_roundtrip.sh
run_suite "wire"              node sh2perl/js-backends/harness-js-runner-wire.mjs
run_suite "exec-gap"          node sh2perl/js-backends/_check_exec_gap_exports.mjs

# --- backend matrix + drift guards ---
run_suite "matrix"            bash harness/js-backends-matrix.sh
run_suite "drift-guard"       bash harness/check-js-backends-symlink.sh
run_suite "symlink-resolve"   bash harness/test-js-backends-symlink-resolution.sh
run_suite "estree-contract"    node harness/estree-contract.mjs

# --- dogfood (heavy) ---
if [ "$SKIP_DOGFOOD" -eq 0 ]; then
  if [ -x sh2perl/frontends/rust-frontend/target/release/rust-frontend ] || [ -x sh2perl/frontends/rust-frontend/target/debug/rust-frontend ]; then
    run_suite "dogfood-backends-js" bash harness/dogfood-backends-js.sh
    run_suite "backend-js-dogfood" bash harness/backend-js-dogfood.sh
  else
    echo "SKIP dogfood (no rust-frontend binary)"
    results+=("dogfood|0|skipped: no rust-frontend binary")
  fi
fi

echo
echo "=== summary ==="
any_fail=0
for r in "${results[@]}"; do
  IFS='|' read -r name rc tail <<<"$r"
  printf '%-22s rc=%-3s %s\n' "$name" "$rc" "$([ "$rc" -eq 0 ] && echo OK || echo FAIL)"
  [ "$rc" -ne 0 ] && any_fail=1
done
echo
echo "any_fail=$any_fail"
exit "$any_fail"
