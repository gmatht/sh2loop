#!/usr/bin/env bash
# pin-mutation-ratchet-selftest.sh — prove the ratchet FAILS on hostile tables.
#
# A rule nobody has seen fire is not a rule. Each case below writes a table the
# ratchet must reject, runs `pin-mutation-ledger.sh --check`, and requires the
# specific message. The measured gap and covered count come from the live
# ledger, so the fixtures track the tree instead of hard-coding numbers.
#
#   harness/pin-mutation-ratchet-selftest.sh      # one line per case
# Exit: 0 every case rejected with its own message; 1 a case passed silently
#       or failed with the wrong reason.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
L="$ROOT/harness/pin-mutation-ledger.sh"
STEP="${PIN_MUTATION_RATCHET_STEP:-10}"

report=$(bash "$L" 2>&1 | head -1)
covered=$(printf '%s\n' "$report" | sed -n 's/.* \([0-9][0-9]*\) covered by.*/\1/p')
gap=$(printf '%s\n' "$report" | sed -n 's/.* \([0-9][0-9]*\) without one.*/\1/p')
if [ -z "$covered" ] || [ -z "$gap" ]; then
  echo "FAIL  selftest — cannot read covered/gap from: $report" >&2
  exit 1
fi
prev_gap=$((gap + STEP))          # a prior cap that a legal row could halve
hi_cap=$((gap + STEP))            # the cap a legal newest row would carry

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fails=0

# case <name> <expected message> <table> <cap file>
case_run() {
  local name=$1 want=$2 table=$3 cap=$4 out rc hit
  out=$(PIN_MUTATION_RATCHET="$table" PIN_MUTATION_CAP="$cap" bash "$L" --check 2>&1)
  rc=$?
  if [ "$rc" -eq 0 ]; then
    echo "FAIL  $name — the ledger accepted a hostile table" >&2
    fails=$((fails + 1))
    return
  fi
  hit=$(printf '%s\n' "$out" | command grep -F -- "$want" | head -1)
  if [ -z "$hit" ]; then
    echo "FAIL  $name — no message containing: $want" >&2
    printf '%s\n' "$out" | head -4 | sed 's/^/      /' >&2
    fails=$((fails + 1))
    return
  fi
  echo "OK    $name — ${hit#pin-mutation-ledger: }"
}

printf '44\t755\t97\n45\t%s\t%s\n' "$gap" "$covered" > "$tmp/equal.tsv"
printf '%s\n' "$gap" > "$tmp/equal.cap"
case_run "equal-cap" "no slack" "$tmp/equal.tsv" "$tmp/equal.cap"

printf '44\t755\t97\n45\t%s\t%s\n46\t%s\t%s\n' \
  "$hi_cap" "$covered" "$((hi_cap - STEP))" "$covered" > "$tmp/flat.tsv"
printf '%s\n' "$((hi_cap - STEP))" > "$tmp/flat.cap"
case_run "zero-improvement" "did not grow" "$tmp/flat.tsv" "$tmp/flat.cap"

printf '44\t%s\t97\n45\t%s\t%s\n' "$((hi_cap + 6))" "$hi_cap" "$covered" > "$tmp/small.tsv"
printf '%s\n' "$hi_cap" > "$tmp/small.cap"
case_run "drop-below-step" "does not drop by $STEP" "$tmp/small.tsv" "$tmp/small.cap"

printf '44\t755\t97\n45\t760\t%s\n' "$covered" > "$tmp/up.tsv"
printf '%s\n' 760 > "$tmp/up.cap"
case_run "regressed-upward" "regressed upward" "$tmp/up.tsv" "$tmp/up.cap"

printf '44\t755\t97\n' > "$tmp/missing.tsv"
printf '%s\n' 755 > "$tmp/missing.cap"
case_run "missing-tranche-row" "no ratchet row" "$tmp/missing.tsv" "$tmp/missing.cap"

printf '44\t755\t97\n45\t%s\t%s\n' "$hi_cap" "$((covered + 1))" > "$tmp/cov.tsv"
printf '%s\n' "$hi_cap" > "$tmp/cov.cap"
case_run "covered-disagrees" "covered count" "$tmp/cov.tsv" "$tmp/cov.cap"

printf '44\t755\t97\n45\t%s\t%s\n' "$hi_cap" "$covered" > "$tmp/cap.tsv"
printf '%s\n' "$((hi_cap - 1))" > "$tmp/cap.cap"
case_run "cap-file-disagrees" "cap file" "$tmp/cap.tsv" "$tmp/cap.cap"

printf '44\t755\t97\n45\t%s\t%s\n' "$((gap + 5))" "$covered" > "$tmp/thin.tsv"
printf '%s\n' "$((gap + 5))" > "$tmp/thin.cap"
case_run "slack-below-step" "is below the step" "$tmp/thin.tsv" "$tmp/thin.cap"

if [ "$fails" -ne 0 ]; then
  echo "pin-mutation-ratchet-selftest: $fails case(s) accepted or mis-reported" >&2
  exit 1
fi
echo "pin-mutation-ratchet-selftest: 8/8 hostile tables rejected with their own message (gap $gap, covered $covered)"
