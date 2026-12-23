#!/usr/bin/env bash
# pin-mutation-ledger.sh — how many MAPPED pins have NO mutation row?
#
# A MAPPED pin says "a real test isolates this law". That claim is only
# checked when a mutation makes that test go red: a test can pass while
# checking nothing (that is exactly how `acc_written_in_chain_vetoes` stayed
# green with its guard deleted). The mutation list is harness/pin-mutations.tsv
# and it is small on purpose — every row costs a patch and a test run — so the
# honest form of the claim is a number that may not grow.
#
#   harness/pin-mutation-ledger.sh            summary + the uncovered rows
#   harness/pin-mutation-ledger.sh --check    exit 1 when uncovered > cap
#   harness/pin-mutation-ledger.sh --list     the uncovered rows only
#   harness/pin-mutation-ledger.sh --update   write the current gap as the cap
#
# Coverage rule (deliberately strict and mechanical): a manifest row
#   pin <name> -> test <test>: MAPPED
# is covered when some mutation row's test filter ends with `::<test>`, i.e.
# the row breaks a guard that the very same test is supposed to isolate. A run
# of that test is not evidence, and is not counted here.
#
# The cap lives in harness/pin-mutation-gap.txt. `--update` lowers it; it never
# raises it silently, so growth needs a visible edit to that file.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PV="$ROOT/sh2perl/proofs/verus"
LIST="${PIN_MUTATIONS:-$ROOT/harness/pin-mutations.tsv}"
CAP="${PIN_MUTATION_CAP:-$ROOT/harness/pin-mutation-gap.txt}"
RATCHET="${PIN_MUTATION_RATCHET:-$ROOT/harness/pin-mutation-ratchet.tsv}"
STEP="${PIN_MUTATION_RATCHET_STEP:-10}"

mode="report"
case "${1:-}" in
  --check)  mode="check" ;;
  --list)   mode="list" ;;
  --update) mode="update" ;;
  ""|--report) mode="report" ;;
  *) echo "usage: ${0##*/} [--check|--list|--update]" >&2; exit 2 ;;
esac

[ -f "$LIST" ] || { echo "pin-mutation-ledger: no mutation list at $LIST" >&2; exit 2; }

# Test names the mutation rows break, taken from the last path component of the
# Rust test filter (``mod::sub::test_name`` -> ``test_name``).
covered_tests=$(mktemp)
awk -F'\t' '!/^#/ && NF>=5 {n=split($5, a, "::"); print a[n]}' "$LIST" | LC_ALL=C sort -u > "$covered_tests"

mapped_rows=0
covered=0
uncovered=$(mktemp)
for m in "$PV"/*_sync.txt; do
  [ -f "$m" ] || continue
  model=$(basename "$m" _sync.txt)
  while IFS= read -r line; do
    pin=${line#pin }; pin=${pin%% -> *}
    test=${line##* -> test }; test=${test%: MAPPED}
    mapped_rows=$((mapped_rows + 1))
    if command grep -qxF "$test" "$covered_tests"; then
      covered=$((covered + 1))
    else
      printf 'UNCOVERED\t%s\t%s\t%s\n' "$model" "$pin" "$test" >> "$uncovered"
    fi
  done < <(command grep -E '^pin .* -> test [^:]+: MAPPED$' "$m" || true)
done
gap=$((mapped_rows - covered))

cap_now=""
if [ -f "$CAP" ]; then
  cap_now=$(awk '!/^#/ && NF {print $1; exit}' "$CAP")
fi

# The RATCHET: one row per tranche, `tranche<TAB>cap<TAB>covered`. A tranche
# must show PROGRESS, not just agreement with a number: the cap drops by at
# least $STEP, the covered count grows, and the newest cap stays at least $STEP
# BELOW the measured gap (real slack, never equality). The current tranche is
# the highest `tranche N` in VERUS.md, so naming a tranche without a row fails.
ratchet_problems() {
  local prev_t="" prev_c="" prev_cv="" t c cv cur drop
  if [ ! -f "$RATCHET" ]; then
    echo "no ratchet table at ${RATCHET#$ROOT/} (every tranche must record cap and covered count)"
    return 0
  fi
  cur=$(command grep -oE 'tranche [0-9]+' "$ROOT/VERUS.md" | awk '{print $2}' \
        | sort -n | tail -1)
  while IFS=$'\t' read -r t c cv; do
    [ -n "$t" ] || continue
    case "$t" in \#*) continue ;; esac
    if [ -n "$prev_t" ]; then
      if [ "$t" -le "$prev_t" ]; then
        echo "tranche $t is out of order after tranche $prev_t"
      fi
      if [ "$c" -gt "$prev_c" ]; then
        echo "tranche $t regressed upward: cap $c > $prev_c (a tranche may only lower the cap)"
      elif [ "$c" -gt $((prev_c - STEP)) ]; then
        drop=$((prev_c - c))
        echo "tranche $t cap $c does not drop by $STEP from tranche $prev_t cap $prev_c (drop $drop)"
      fi
      if [ -n "$cv" ] && [ -n "$prev_cv" ] && [ "$cv" -le "$prev_cv" ]; then
        echo "tranche $t covered $cv did not grow past tranche $prev_t covered $prev_cv (a tranche must add mutation rows)"
      fi
    fi
    prev_t="$t"; prev_c="$c"; prev_cv="$cv"
  done < "$RATCHET"
  if [ -n "$cur" ] && ! awk -F'\t' -v t="$cur" '!/^#/ && $1==t {found=1} END{exit !found}' "$RATCHET"; then
    echo "no ratchet row for tranche $cur (add 'tranche<TAB>cap<TAB>covered')"
  fi
  if [ -n "$cap_now" ] && [ -n "$prev_c" ] && [ "$prev_c" != "$cap_now" ]; then
    echo "the newest ratchet cap ($prev_c) and the cap file ($cap_now) disagree"
  fi
  if [ -n "$prev_cv" ] && [ "$prev_cv" != "$covered" ]; then
    echo "the newest ratchet covered count ($prev_cv) and the ledger ($covered) disagree"
  fi
  # Slack: the ceiling must sit at least one step ABOVE the measured gap. At
  # equality the cap can be met without improving anything, which is exactly
  # how the old table stayed satisfied at 736/736.
  if [ -n "$prev_c" ] && [ "$prev_c" -le "$gap" ]; then
    echo "no slack: the newest cap ($prev_c) is not strictly above the measured gap by $STEP (gap $gap)"
  elif [ -n "$prev_c" ] && [ $((prev_c - gap)) -lt "$STEP" ]; then
    echo "slack $((prev_c - gap)) is below the step $STEP (cap $prev_c, gap $gap)"
  fi
}

case "$mode" in
  list)
    cut -f2,3,4 "$uncovered" | sed 's/\t/ :: /g'
    ;;
  update)
    # Lowering the cap records progress; raising it would defeat the rule, so a
    # raise needs --force and therefore shows up as a deliberate edit.
    if [ -n "$cap_now" ] && [ "$gap" -gt "$cap_now" ] && [ "${2:-}" != "--force" ]; then
      echo "pin-mutation-ledger: REFUSED — the gap grew from $cap_now to $gap (a raise needs --update --force)" >&2
      rm -f "$covered_tests" "$uncovered"
      exit 1
    fi
    new_cap=$gap
    {
      echo "# Cap for the anti-vacuity ledger (harness/pin-mutation-ledger.sh)."
      echo "# MAPPED pins without a mutation row: this number may not grow."
      echo "# Lower it with --update when rows land; a raise is a deliberate edit"
      echo "# that a reviewer sees in the diff."
      echo "$new_cap"
    } > "$CAP"
    echo "pin-mutation-ledger: cap written — $new_cap (gap $gap, covered $covered)"
    if [ -f "$RATCHET" ]; then
      echo "pin-mutation-ledger: the newest ratchet row needs cap $((gap + STEP)), covered $covered (edit ${RATCHET#$ROOT/})"
    fi
    ;;
  check)
    line="pin-mutation-ledger: $mapped_rows MAPPED pin(s), $covered covered by a mutation row, $gap without one (cap ${cap_now:-none})"
    if [ -z "$cap_now" ]; then
      echo "$line"
      echo "pin-mutation-ledger: no cap file at ${CAP#$ROOT/} — nothing to compare (run --update to set one)" >&2
      rm -f "$covered_tests" "$uncovered"
      exit 2
    fi
    ratchet_bad=$(ratchet_problems)
    if [ -n "$ratchet_bad" ]; then
      echo "$line"
      printf '%s\n' "$ratchet_bad" | sed 's/^/pin-mutation-ledger: RATCHET — /'
      rm -f "$covered_tests" "$uncovered"
      exit 1
    fi
    echo "$line"
    echo "pin-mutation-ledger: ratchet — cap ${cap_now}, step ${STEP} per tranche (highest tranche in VERUS.md)"
    echo "pin-mutation-ledger: slack $((cap_now - gap)) (cap $cap_now, gap $gap; the step is $STEP)"
    if [ "$gap" -lt "$cap_now" ]; then
      echo "pin-mutation-ledger: $((cap_now - gap)) row(s) now covered — lower the cap with --update"
    fi
    ;;
  report)
    echo "pin-mutation-ledger: $mapped_rows MAPPED pin(s), $covered covered by a mutation row, $gap without one (cap ${cap_now:-none})"
    if [ -f "$RATCHET" ]; then
      echo "ratchet: $(awk -F'\t' '!/^#/ && NF {printf "%s(cap %s, covered %s) ", $1, $2, $3}' "$RATCHET")— step $STEP per tranche"
    fi
    echo "--- newest 10 uncovered (full list: --list)"
    cut -f2,3,4 "$uncovered" | sed 's/\t/ :: /g' | tail -10
    ;;
esac

rm -f "$covered_tests" "$uncovered"
exit 0
