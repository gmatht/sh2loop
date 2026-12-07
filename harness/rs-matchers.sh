#!/bin/bash
# harness/rs-matchers.sh — the emitted matcher WALKERS' differential gate.
#
# WHY THIS EXISTS: the rust render ships one glob ENGINE (`__sh_fnmatch`) and
# three narrow walkers (`__sh_match_simple`, `__sh_match_class`, `__sh_match_esc`,
# each with a `&[char]` core). A narrow walker is only legal because
# `pattern_class()` proves its class exact, and that proof is a TEST: a
# GENERATED pattern corpus per tier compared pair by pair against the engine
# (v193/v194/v195), the renderer's tier choice compared against bash, and the
# engine's own arms sized per program. Those tests lived only inside
# `cargo test --lib rust_backend::` — a 250-test filter that NO harness gate ran.
# So a walker edit could land green: `./fail-rs` runs the corpus (whose
# witnesses did not include the star-subject arm that v195's generated pool
# found), `rs-compile` only type-checks, `rs-determinism` only proves the render
# is a pure function, and the census/budget count bytes. This gate runs exactly
# those tests, BY NAME.
#
# THE VACUITY TRAP — why the names are asserted, not just the exit code:
# `cargo test <filter>` exits 0 when the filter matches NOTHING, so a renamed or
# deleted test would silently stop being a gate. This script therefore requires
# every gated name to appear as `test rust_backend::tests::<name> ... ok` AND the
# number of passing walker tests to equal the number of gated names, so a rename
# or a widened filter is a red. `--selftest` proves it with three controls, the
# first through the real cargo pipeline.
#
# THE GATED SET, in four groups (see `NAMES`):
#   * the verdicts the walkers rest on — `pattern_class`'s tiers and
#     `simple_glob_pattern`'s cheaper class;
#   * the differentials — each walker compiled from its EMITTED text and
#     compared against `__sh_fnmatch` over hand-picked AND generated corpora —
#     plus the engine's own arm sizing;
#   * the renders — every tier through `case` and `${v#pat}`/`${v/pat/rep}`,
#     compiled and run, compared with bash;
#   * the routing — one matcher per render, which is what the walkers buy.
#
# Usage: ./harness/rs-matchers.sh [--list] [--selftest]
#   --list       print the gated test names and exit
#   --selftest   three negative controls for THIS check (no corpus needed)
# Exit 0 = every gated test passed and every gated name ran. A build error is a
# red too (the log's first `error` line is printed), never a silent skip.
set -u
exec </dev/null

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CRATE="$ROOT/sh2perl"

mode=run
for a in "$@"; do
  case "$a" in
    --list) mode=list ;;
    --selftest) mode=selftest ;;
    -h|--help) mode=help ;;
    *) echo "rs-matchers: unknown argument $a" >&2; exit 2 ;;
  esac
done

# The gated names. They are test FUNCTION names inside `rust_backend::tests`,
# and each is used as a cargo-test filter substring, so one table is both the
# invocation and the assertion. Keep the group comments: they are what says
# which property each name pins.
NAMES=(
  # --- the verdicts the walkers rest on ------------------------------------
  simple_glob_pattern_admits_only_stars_questions_and_literals
  pattern_class_separates_brackets_from_simple_and_complex
  # --- walker vs engine, and the engine's own arms -------------------------
  the_small_matcher_agrees_with_the_engine_on_its_class
  the_slice_entries_agree_with_the_engine_on_their_class
  the_escape_matcher_agrees_with_the_engine_on_its_class
  the_bracket_matcher_agrees_with_the_engine_on_its_class
  generated_patterns_are_classified_into_exact_tiers
  the_renderer_selects_the_tier_its_pattern_generated_for
  the_engine_emits_only_the_arms_its_patterns_can_reach
  a_static_pattern_sizes_the_engine_and_a_dynamic_one_keeps_it_all
  a_routed_narrow_pattern_keeps_its_arm_in_the_engine
  # --- rendered program vs bash --------------------------------------------
  rendered_simple_patterns_match_bash
  rendered_bracket_patterns_match_bash
  rendered_escape_patterns_match_bash
  rendered_static_strips_and_substitutes_match_bash
  # --- one matcher per render (the routing the walkers buy) ----------------
  an_escape_render_ships_one_matcher_for_every_tier
  a_render_with_both_small_classes_ships_one_matcher
  a_complex_pattern_keeps_the_engine_and_routes_the_simple_sites
)

case "$mode" in
  help)
    sed -n '2,40p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
  list)
    printf '%s\n' "${NAMES[@]}"
    exit 0
    ;;
esac

# verify <log> <name>...: 0 iff every name passed and nothing else ran.
# Printing is where a reader learns WHICH name vanished, so the missing name is
# the message (`expected test did not pass: …`), not just an exit code.
verify() {
  local log="$1"
  shift
  local n ok bad=0
  for n in "$@"; do
    if ! command grep -qE "^test rust_backend::tests::${n} \.\.\. ok$" "$log"; then
      echo "rs-matchers: expected test did not pass: $n" >&2
      bad=1
    fi
  done
  ok="$(command grep -cE '^test rust_backend::tests::[a-z0-9_]+ \.\.\. ok$' "$log")"
  if [ "${ok:-0}" != "$#" ]; then
    echo "rs-matchers: ${ok:-0} matcher test(s) passed, $# are gated" \
      "(a renamed test, or a filter that now matches more than its own name)" >&2
    bad=1
  fi
  return "$bad"
}

# run_tests <log> <filter>... — one cargo invocation, every filter at once
# (libtest runs a test matching ANY filter). Output is captured, never streamed:
# the verdict is verify()'s, and a build error leaves a log with no `ok` line,
# which is the same red as a vanished test.
run_tests() {
  local log="$1"
  shift
  ( cd "$CRATE" && cargo test --offline --lib -- "$@" ) >"$log" 2>&1
}

report_failure() { # <log>
  local log="$1"
  local first
  # A `rustc`/cargo build failure (no test ran), not the `error: test failed`
  # line cargo prints for a failing test — that case is named by the FAILED
  # lines below, and calling it a build error would misdirect the reader.
  first="$(command grep -m1 -E '^error\[E|^error: could not compile' "$log" 2>/dev/null)"
  [ -n "$first" ] && echo "rs-matchers: build error: $first" >&2
  command grep -E '^test rust_backend::tests::.*FAILED$' "$log" >&2
  echo "rs-matchers: log tail:" >&2
  tail -15 "$log" >&2
}

WORK="$(mktemp -d "${TMPDIR:-/tmp}/rs_matchers.XXXXXX")" || exit 2

if [ "$mode" = selftest ]; then
  bad=0
  # 1. The real pipeline, vacuously: a filter that matches nothing must be a
  #    RED, not an exit-0 no-op. This is the control that makes every other
  #    guarantee here meaningful, and it exercises cargo, the parser and the
  #    count check together.
  run_tests "$WORK/vacuous.log" no_such_matcher_test_exists
  if verify "$WORK/vacuous.log" no_such_matcher_test_exists 2>/dev/null; then
    echo "selftest: a filter matching nothing was accepted (the gate is vacuous)" >&2
    bad=1
  fi
  # 2. A named test that FAILED must be caught, even when the count is right.
  printf 'test rust_backend::tests::a_gated_name ... FAILED\ntest rust_backend::tests::other ... ok\n' \
    >"$WORK/failed.log"
  if verify "$WORK/failed.log" a_gated_name >/dev/null 2>&1; then
    echo "selftest: a FAILED gated test was accepted" >&2
    bad=1
  fi
  verify "$WORK/failed.log" a_gated_name other >/dev/null 2>&1
  [ $? = 1 ] || { echo "selftest: a partially-failing log was accepted" >&2; bad=1; }
  # 3. An EXTRA passing test (a filter that widened) must be caught by the
  #    count, so the gate cannot quietly grow into a superset nobody listed.
  printf 'test rust_backend::tests::a_gated_name ... ok\ntest rust_backend::tests::extra_one ... ok\n' \
    >"$WORK/extra.log"
  verify "$WORK/extra.log" a_gated_name >/dev/null 2>&1
  [ $? = 1 ] || { echo "selftest: an unlisted extra test was accepted" >&2; bad=1; }
  rm -rf "$WORK"
  if [ "$bad" = 0 ]; then
    echo "RS-MATCHERS selftest: ok (3 controls: vacuous filter, FAILED name, extra match)"
    exit 0
  fi
  echo "RS-MATCHERS selftest: FAILED" >&2
  exit 1
fi

for tool in cargo rustc bash; do
  command -v "$tool" >/dev/null 2>&1 \
    || { echo "rs-matchers: $tool not on PATH (the gated tests compile and run programs)" >&2; exit 2; }
done

LOG="$WORK/run.log"
run_ok=0
run_tests "$LOG" "${NAMES[@]}" && run_ok=1
if [ "$run_ok" = 1 ] && verify "$LOG" "${NAMES[@]}"; then
  echo "RS-MATCHERS pass=${#NAMES[@]}/${#NAMES[@]}: every walker agrees with the engine and with bash"
  rm -rf "$WORK"
  exit 0
fi
[ "$run_ok" = 1 ] || report_failure "$LOG"
echo "RS-MATCHERS FAILED (work dir kept: $WORK)"
exit 1
