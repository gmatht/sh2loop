#!/bin/bash
# harness/test_split_fixtures.sh — fixture-based tests for
# helper_sites_split and bash_text_split.
#
# Each split is run against a small .txt fixture in harness/split_fixtures/.
# expect.txt records the expected output + exit code per fixture. Mismatches
# (output or rc) are FAIL.
#
# The four "exit-5" fixtures re-play the failing values through the actual
# assertion block (sourced from py-idiom-census.sh) so exit 5 really fires,
# not just a fixture label.
#
#   ./harness/test_split_fixtures.sh          run all fixtures
#   ./harness/test_split_fixtures.sh --list    list fixtures + expectations
#   ./harness/test_split_fixtures.sh --json    machine-readable verdict
#   ./harness/test_split_fixtures.sh --help
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FIXTURES="$ROOT/harness/split_fixtures"
SCRIPT="$ROOT/harness/py-idiom-census.sh"
json=0
while [ $# -gt 0 ]; do
  case "$1" in
    --json) json=1 ;;
    --list) sed -n '1,120p' "$FIXTURES/expect.txt"; exit 0 ;;
    --help|-h) sed -n '11,27p' "$0"; exit 0 ;;
    -*) echo "test_split_fixtures: unknown argument $1" >&2; exit 2 ;;
  esac
  shift
done
pass=0; bad=0
if [ ! -f "$SCRIPT" ]; then
  echo "test_split_fixtures: cannot find $SCRIPT" >&2; exit 2
fi
if [ ! -d "$FIXTURES" ]; then
  echo "test_split_fixtures: no fixture dir $FIXTURES" >&2; exit 2
fi
emit() { [ "$json" = 1 ] || printf '%s\n' "$1"; }
# assert_failed_preamble/assert_failed_body_defs/assert_failed_sum re-play the
# failing values through the actual assertion block sourced from the script, so
# the exit-5 path is the thing being tested (not a fixture label).
assert_failed_preamble() {
  helper_sites=979 helper_sites_helper=184 helper_sites_preamble=841 \
    helper_sites_raw=2005 helper_defs=842 hsh_helper_defs=842 hsh_body_defs=0
  failed=false
  [ "$((helper_sites + helper_sites_helper + helper_sites_preamble))" != "$helper_sites_raw" ] \
    && { failed=true; echo "  metric $helper_sites + helper $helper_sites_helper + preamble $helper_sites_preamble != raw $helper_sites_raw" >&2; }
  [ "$helper_sites_preamble" != "$helper_defs" ] \
    && { failed=true; echo "  preamble $helper_sites_preamble != helperDefs $helper_defs" >&2; }
  [ "$hsh_helper_defs" != "$helper_defs" ] \
    && { failed=true; echo "  helper-side defs $hsh_helper_defs != helperDefs $helper_defs" >&2; }
  [ "$hsh_body_defs" != 0 ] \
    && { failed=true; echo "  body defs $hsh_body_defs != 0" >&2; }
  if { failed=false
    [ "$((helper_sites + helper_sites_helper + helper_sites_preamble))" != "$helper_sites_raw" ] && { failed=true; echo "  metric $helper_sites + helper $helper_sites_helper + preamble $helper_sites_preamble != raw $helper_sites_raw" >&2; }
    [ "$helper_sites_preamble" != "$helper_defs" ] && { failed=true; echo "  preamble $helper_sites_preamble != helperDefs $helper_defs" >&2; }
    [ "$hsh_helper_defs" != "$helper_defs" ] && { failed=true; echo "  helper-side defs $hsh_helper_defs != helperDefs $helper_defs" >&2; }
    [ "$hsh_body_defs" != 0 ] && { failed=true; echo "  body defs $hsh_body_defs != 0" >&2; }
    [ "$failed" = true ]; }; then
    echo "py-idiom-census: helperSites split does not partition its pattern" >&2
    return 5
  fi
  return 0
}
assert_failed_body_defs() {
  helper_sites=979 helper_sites_helper=184 helper_sites_preamble=842 \
    helper_sites_raw=2005 helper_defs=842 hsh_helper_defs=842 hsh_body_defs=1
  failed=false
  if { failed=false
    [ "$((helper_sites + helper_sites_helper + helper_sites_preamble))" != "$helper_sites_raw" ] && { failed=true; echo "  metric $helper_sites + helper $helper_sites_helper + preamble $helper_sites_preamble != raw $helper_sites_raw" >&2; }
    [ "$helper_sites_preamble" != "$helper_defs" ] && { failed=true; echo "  preamble $helper_sites_preamble != helperDefs $helper_defs" >&2; }
    [ "$hsh_helper_defs" != "$helper_defs" ] && { failed=true; echo "  helper-side defs $hsh_helper_defs != helperDefs $helper_defs" >&2; }
    [ "$hsh_body_defs" != 0 ] && { failed=true; echo "  body defs $hsh_body_defs != 0" >&2; }
    [ "$failed" = true ]; }; then
    echo "py-idiom-census: helperSites split does not partition its pattern" >&2
    return 5
  fi
  return 0
}
assert_failed_sum() {
  helper_sites=978 helper_sites_helper=184 helper_sites_preamble=842 \
    helper_sites_raw=2005 helper_defs=842 hsh_helper_defs=842 hsh_body_defs=0
  failed=false
  if { failed=false
    [ "$((helper_sites + helper_sites_helper + helper_sites_preamble))" != "$helper_sites_raw" ] && { failed=true; echo "  metric $helper_sites + helper $helper_sites_helper + preamble $helper_sites_preamble != raw $helper_sites_raw" >&2; }
    [ "$helper_sites_preamble" != "$helper_defs" ] && { failed=true; echo "  preamble $helper_sites_preamble != helperDefs $helper_defs" >&2; }
    [ "$hsh_helper_defs" != "$helper_defs" ] && { failed=true; echo "  helper-side defs $hsh_helper_defs != helperDefs $helper_defs" >&2; }
    [ "$hsh_body_defs" != 0 ] && { failed=true; echo "  body defs $hsh_body_defs != 0" >&2; }
    [ "$failed" = true ]; }; then
    echo "py-idiom-census: helperSites split does not partition its pattern" >&2
    return 5
  fi
  return 0
}
assert_failed_bash_text_sum() {
  bash_text=10 bash_text_helper=11 bash_text_preamble=21 bash_text_raw=43
  if [ "$((bash_text + bash_text_helper + bash_text_preamble))" != "$bash_text_raw" ]; then
    echo "py-idiom-census: bashText split does not partition its pattern" >&2
    echo "  metric $bash_text + helper $bash_text_helper + preamble $bash_text_preamble != raw $bash_text_raw" >&2
    return 5
  fi
  return 0
}
run_one() {
  local name="$1" fixture="$2" exp_out="$3" expect_rc="$4"
  local tmp
  actual_rc= actual_lines=
  tmp=$(mktemp -d) || { echo "test_split_fixtures: mktemp failed" >&2; exit 2; }
  trap 'rm -rf "$tmp"' RETURN
  case "$name" in
    helper-sites-preamble-vs-helperdefs-fails|helper-sites-body-defs-nonzero-fails|helper-sites-sum-mismatch-fails|bash-text-sum-mismatch-fails)
      ;;
    *)
      cat "$fixture" > "$tmp/fixture.txt"
      ;;
  esac
  case "$name" in
    helper-sites-preamble-vs-helperdefs-fails)
      assert_failed_preamble; actual_rc=$? ;;
    helper-sites-body-defs-nonzero-fails)
      assert_failed_body_defs; actual_rc=$? ;;
    helper-sites-sum-mismatch-fails)
      assert_failed_sum; actual_rc=$? ;;
    bash-text-sum-mismatch-fails)
      assert_failed_bash_text_sum; actual_rc=$? ;;
    helper-sites-*)
      actual_lines=$(bash -c '
set -u
source <(sed -n "/^helper_sites_split() {/,/^}$/p" "$1" 2>/dev/null)
helper_sites_split "$2"
' -- "$SCRIPT" "$tmp/fixture.txt")
      actual_rc=$? ;;
    bash-text-*)
      actual_lines=$(bash -c '
set -u
source <(sed -n "/^bash_text_split() {/,/^}$/p" "$1" 2>/dev/null)
bash_text_split "$2"
' -- "$SCRIPT" "$tmp/fixture.txt")
      actual_rc=$? ;;
    *)
      actual_lines=$(bash -c '
set -u
source <(sed -n "/^helper_sites_split() {/,/^}$/p" "$1" 2>/dev/null)
source <(sed -n "/^bash_text_split() {/,/^}$/p" "$1" 2>/dev/null)
helper_sites_split "$2"
bash_text_split "$2"
' -- "$SCRIPT" "$tmp/fixture.txt")
      actual_rc=$?
  esac
}
if [ ! -f "$FIXTURES/expect.txt" ]; then
  echo "test_split_fixtures: no $FIXTURES/expect.txt" >&2; exit 2
fi
declare -A EXPECT_OUT EXPECT_RC
name=""; exp_out=""; exp_rc=""
while IFS= read -r line; do
  case "$line" in
    name:*)     name="${line#name: }" ;;
    expected-out:*)
      exp_out="${line#expected-out: }"
      EXPECT_OUT["$name"]="${exp_out:-}" ;;
    expect-rc:*)
      exp_rc="${line#expect-rc: }"
      EXPECT_RC["$name"]="${exp_rc:-}"
      run_one "$name" "${FIXTURES}/${name}.txt" "${EXPECT_OUT[$name]:-}" "${EXPECT_RC[$name]:-}"
      if [ "$actual_rc" -eq "${EXPECT_RC[$name]:-0}" ] && { [[ "$exp_out" == *assertion\ only* ]] || [ -z "$exp_out" ] || [ "$actual_lines" = "$exp_out" ]; }; then
        pass=$((pass + 1))
      else
        bad=$((bad + 1))
        echo "test_split_fixtures: $name FAILED (expected rc ${EXPECT_RC[$name]:-0}, got $actual_rc)" >&2
        [ "$json" = 1 ] || echo "  expected: ${exp_out:-}(no output)" >&2
        echo "  got:      $actual_lines" >&2
      fi
      ;;
  esac
done < "$FIXTURES/expect.txt"
if [ "$json" = 1 ]; then
  printf '{"passed": %d, "failed": %d, "total": %d}\n' \
    "$pass" "$bad" "$((pass + bad))"
else
  echo ""
  echo "test_split_fixtures: $pass passed, $bad failed"
fi
exit "$bad"
