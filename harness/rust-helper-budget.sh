#!/bin/bash
# harness/rust-helper-budget.sh — the emitted `__sh_*` polyfills, weighed.
#
# `fail-rs` and `rs-compile` check that a render RUNS; nothing checks what the
# polyfill layer COSTS. A helper body that grows by two lines costs those two
# lines in every program that emits it, and today that layer is 47 helpers,
# 1,109 emitted definitions and 15,497 emitted helper lines across the corpus.
# This census weighs every one of them and gates the numbers the way
# ./harness/rust-warning-census.sh gates compiler warnings.
#
#   ./harness/rust-helper-budget.sh              per-helper table + summary
#   ./harness/rust-helper-budget.sh --quiet      summary only
#   ./harness/rust-helper-budget.sh --json       {"renders":N,"helpers":H,"instances":I,"weight":W,"by_helper":{...}}
#   ./harness/rust-helper-budget.sh <prefix>     only examples whose name starts with <prefix>
#   ./harness/rust-helper-budget.sh --dump=DIR   weigh an existing render dump instead of rendering
#   ./harness/rust-helper-budget.sh --gate       fail if any helper grew
#   ./harness/rust-helper-budget.sh --write-budget  record the measurement
#   ./harness/rust-helper-budget.sh --budget=FILE   use another budget file
#
# SHRINK-ONLY BUDGET. A helper's weight is (renders that emit it) x (its body
# lines); the budget row is
#   helper <files> <body-lines> <name>
# where `body-lines` is the LARGEST body that helper has in any single render
# (a few carry a variant shape, e.g. `__sh_print_words` is 6 lines in 44
# renders and 8 in one), and the corpus total is
#   total <instances> <weight-lines>
# i.e. Σ definitions emitted and Σ (that render's own body lines) — the
# aggregate is exact even where a helper has variants.
# `--gate` fails when a helper emits in MORE renders, when its body gets
# LONGER, when either corpus total rises, or when a helper appears that the
# file does not list — a fix that shrinks one helper must not pay for a new one
# somewhere else. A NEW helper is recorded with `--write-budget` (reported as
# `new helper FxL name`), and that only succeeds while the totals do not rise:
# the new definition must be paid for by a reduction in the same change. `--write-budget` records a measurement and
# REFUSES (exit 2) to raise any number: the file may only shrink, so the only
# way to change it is to make the emission smaller and record the lower count.
#
# A render that fails to emit is reported as EMITFAIL and left out of the
# census (it is a `fail-rs`/`rs-compile` red, not helper weight).
#
# ONE allowance for a render COUNT: n helpers are interchangeable by design
# (`__sh_fnmatch` / `__sh_match_class` / `__sh_match_simple` are the same
# matcher at three widths, and a render must ship exactly one), so a change
# that moves renders from the wide helper to a narrow one RAISES the narrow
# row's count. A row may therefore take on renders only when the corpus total
# emitted helper lines FALLS; otherwise the row is a red like any other, and a
# body may never get longer. The allowance cannot hide weight: it is gated by
# the same `total` row that measures it.
#
# This is the measurement behind PLAN v163 (spawn/spawn_argv now share
# `__sh_exec_child`): `__sh_spawn` weighs 127x7 today, not the 127x36 of the
# pre-v163 tree.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI="${OTRANSPILERL_BIN:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}"
EX="$ROOT/sh2perl/examples"

quiet=0; json=0; prefix=""; dump=""
gate=0; write_budget=0; budget_file=""
for a in "$@"; do
  case "$a" in
    --quiet) quiet=1 ;;
    --json) json=1 ;;
    --dump=*) dump="${a#--dump=}" ;;
    --gate) gate=1 ;;
    --write-budget) write_budget=1 ;;
    --budget=*) budget_file="${a#--budget=}" ;;
    -*) echo "helper-budget: unknown argument $a" >&2; exit 2 ;;
    *) prefix="$a" ;;
  esac
done
[ -n "$budget_file" ] || budget_file="$ROOT/harness/rust-helper-budget.txt"
if [ -n "$prefix" ] && { [ "$gate" = 1 ] || [ "$write_budget" = 1 ]; }; then
  # a prefix run measures a SLICE: its rows cannot be compared with a
  # corpus-wide budget, so the gate refuses instead of lying
  echo "helper-budget: --gate weighs the whole corpus; drop the '$prefix' prefix" >&2
  exit 2
fi
if [ -z "$dump" ]; then
  [ -x "$CLI" ] || { echo "helper-budget: CLI missing: $CLI (build otranspilerl-cli)" >&2; exit 2; }
fi

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
: > "$tmp/list"

if [ -n "$dump" ]; then
  # weigh an existing dump: read-only, and only the .rs files it holds
  for f in "$dump"/*.rs; do
    [ -f "$f" ] || continue
    case "${f##*/}" in "$prefix"*) printf '%s\n' "$f" >> "$tmp/list" ;; esac
  done
else
  rsdir="$tmp/rs"
  mkdir -p "$rsdir" || exit 1
  for f in "$EX"/"$prefix"*.sh; do
    [ -f "$f" ] || continue
    name=$(basename "$f" .sh)
    out="$rsdir/$name.rs"
    if ! "$CLI" --target rs "$f" > "$out" 2>/dev/null || [ ! -s "$out" ]; then
      echo "$name EMITFAIL" >> "$tmp/fail"
      rm -f "$out"
      continue
    fi
    printf '%s\n' "$out" >> "$tmp/list"
  done
fi
renders=$(wc -l < "$tmp/list" | tr -d ' ')

# One `name body-lines` line per emitted helper definition: a definition opens
# on a line that starts with `fn __sh_` and closes on the first line that is
# exactly `}` (the emitter's closing brace sits at column 0, so an inner `}`
# can never end the body early). A ONE-LINE definition (a one-expression
# helper such as `fn __sh_q(s: &str) -> String { format!(…) }`) closes on its
# own line and is one line long — without that arm it would be measured as
# zero lines and vanish from the census entirely.
: > "$tmp/inst"
while IFS= read -r f; do
  awk '
    /^fn __sh_/ {
      h = $2; sub(/\(.*/, "", h); start = FNR; inb = 1
      if ($0 ~ /\}$/) { print h, 1; inb = 0 }
      next
    }
    inb && $0 == "}" { print h, FNR - start + 1; inb = 0 }
  ' "$f" >> "$tmp/inst" || true
done < "$tmp/list"

# aggregate: helper <files> <max-body-lines> <name>, total <instances> <weight-lines>
awk '
  { f[$1]++; if ($2 > m[$1]) m[$1] = $2; w[$1] += $2; inst++; weight += $2 }
  END {
    for (h in f) printf "helper %d %d %s\n", f[h], m[h], h
    printf "total %d %d\n", inst, weight
  }
' "$tmp/inst" > "$tmp/agg"
sort -k4,4 "$tmp/agg" | command grep '^helper ' > "$tmp/rows" || : > "$tmp/rows"
t_inst=$(awk '$1 == "total" { print $2 + 0 }' "$tmp/agg")
t_weight=$(awk '$1 == "total" { print $3 + 0 }' "$tmp/agg")
helpers=$(awk '$1 == "helper" { n++ } END { print n + 0 }' "$tmp/rows")

# --- shrink-only budget ----------------------------------------------------
# Every row is compared per helper (files, largest body) plus the two corpus
# totals. A helper the file does not list is capped at 0.
over=0
if [ "$gate" = 1 ] || [ "$write_budget" = 1 ]; then
  b_inst=""; b_weight=""
  : > "$tmp/bad"
  : > "$tmp/spread"
  : > "$tmp/seen"
  : > "$tmp/new"
  if [ -f "$budget_file" ]; then
    while IFS= read -r line; do
      case "$line" in
        '' | '#'*) continue ;;
      esac
      key=${line%% *}
      rest=${line#* }
      case "$key" in
        total)
          read -r b_inst b_weight <<< "$rest"
          ;;
        helper)
          read -r capf capm name <<< "$rest"
          printf '%s\n' "$name" >> "$tmp/seen"
          gotf=$(awk -v n="$name" '$1 == "helper" && $4 == n { print $2 + 0 }' "$tmp/agg")
          gotm=$(awk -v n="$name" '$1 == "helper" && $4 == n { print $3 + 0 }' "$tmp/agg")
          if [ "${gotm:-0}" -gt "$capm" ]; then
            # a LONGER body is never allowed, whatever the corpus total does
            over=1
            printf '  %sx%s > %sx%s  %s\n' "${gotf:-0}" "${gotm:-0}" "$capf" "$capm" "$name" >> "$tmp/bad"
          elif [ "${gotf:-0}" -gt "$capf" ]; then
            # more renders: allowed only while the corpus total falls (a
            # matcher swap other rows pay for), decided after the totals below
            printf '%s %s > %s  %s\n' "${gotf:-0}" "$capf" "$gotm" "$name" >> "$tmp/spread"
          fi
          ;;
      esac
    done < "$budget_file"
    # A helper the file never listed is NEW. `--gate` fails on it — no shipping
    # state may carry an unrecorded helper — and `--write-budget` accepts it
    # only while the corpus totals do not rise, so the new definition is PAID
    # FOR by a reduction somewhere in the same change (one helper's fix must
    # not pay for another one's growth).
    while read -r _ _ _ name; do
      if ! awk -v n="$name" '$0 == n { found = 1 } END { exit !found }' "$tmp/seen"; then
        gotf=$(awk -v n="$name" '$1 == "helper" && $4 == n { print $2 + 0 }' "$tmp/agg")
        gotm=$(awk -v n="$name" '$1 == "helper" && $4 == n { print $3 + 0 }' "$tmp/agg")
        if [ "${gotf:-0}" -gt 0 ]; then
          printf '  new helper %sx%s %s\n' "$gotf" "$gotm" "$name" >> "$tmp/new"
          [ "$gate" = 1 ] && over=1
        fi
      fi
    done < "$tmp/rows"
    if [ -n "$b_inst" ] && [ "$t_inst" -gt "$b_inst" ]; then
      over=1
      printf '  %s > %s  TOTAL helper instances\n' "$t_inst" "$b_inst" >> "$tmp/bad"
    fi
    if [ -n "$b_weight" ] && [ "$t_weight" -gt "$b_weight" ]; then
      over=1
      printf '  %s > %s  TOTAL emitted helper lines\n' "$t_weight" "$b_weight" >> "$tmp/bad"
    fi
    # renders that moved to a narrow helper: paid for only by a FALLING total
    if [ -s "$tmp/spread" ] && [ -n "$b_weight" ] && [ "$t_weight" -ge "$b_weight" ]; then
      over=1
      while read -r gotf capf _gotm name; do
        printf '  %s > %s renders  %s (no total reduction to pay for it)\n' "$gotf" "$capf" "$name" >> "$tmp/bad"
      done < "$tmp/spread"
    fi
  elif [ "$write_budget" = 0 ]; then
    echo "helper-budget: no budget file: $budget_file (record one with --write-budget)" >&2
    exit 2
  fi
  if [ "$write_budget" = 1 ]; then
    if [ "$over" = 1 ]; then
      echo "helper-budget: refusing to raise the helper budget ($budget_file):" >&2
      cat "$tmp/bad" >&2
      [ -s "$tmp/new" ] && cat "$tmp/new" >&2
      echo "helper-budget: make the emission smaller; the budget only ever shrinks" >&2
      exit 2
    fi
    {
      echo "# emitted-helper weight budget for --target rs: SHRINK-ONLY."
      echo "# Read by ./harness/rust-helper-budget.sh --gate; written by"
      echo "# --write-budget, which refuses to raise any number, so the only way"
      echo "# to change it is to make an emission smaller and record the lower"
      echo "# count."
      echo "# Weight is (renders that emit the helper) x (its body lines). A"
      echo "# row's <body-lines> is the LARGEST body that helper has in any one"
      echo "# render, so a helper with variant shapes is judged by its worst"
      echo "# emission; the totals use each render's own body size, so they are"
      echo "# exact. A helper the file does not list is NEW; its row is written"
      echo "# here, which only succeeds while the corpus totals do not rise."
      printf '# census: %d renders, %d helpers, %d instances, %d helper lines\n' \
        "$renders" "$helpers" "$t_inst" "$t_weight"
      printf 'total %d %d\n' "$t_inst" "$t_weight"
      awk '$1 == "helper" { printf "%s %s %d %s\n", $2, $3, $2 * $3, $4 }' "$tmp/rows" \
        | sort -k3,3rn -k4,4 \
        | while read -r f m _wgt name; do printf 'helper %s %s %s\n' "$f" "$m" "$name"; done
    } > "$budget_file.tmp" && mv "$budget_file.tmp" "$budget_file"
    echo "helper budget: recorded $helpers helpers, $t_inst instances, $t_weight helper lines in $budget_file"
    [ -s "$tmp/new" ] && sed 's/^ */helper budget: /' "$tmp/new"
    exit 0
  fi
  if [ "$over" = 1 ]; then
    echo "helper budget EXCEEDED ($budget_file):"
    cat "$tmp/bad"
    [ -s "$tmp/new" ] && cat "$tmp/new"
    echo "helper budget: a render may not carry more helper weight than it did (shrink-only)"
    [ -s "$tmp/new" ] && echo "helper budget: record new helpers with --write-budget (they must be paid for by a lighter corpus)"
    exit 1
  fi
  echo "helper budget: $helpers helpers, $t_inst instances, $t_weight helper lines, within the ${b_weight:-unrecorded} allowed"
  [ -s "$tmp/new" ] && sed 's/^ */helper budget: /' "$tmp/new"
  exit 0
fi

# --- census mode -----------------------------------------------------------
if [ "$json" = 1 ]; then
  # one entry per line, so paste can join them: an entry without a trailing
  # newline made paste treat the whole block as a single line and drop every
  # separator
  entries=$(awk '$1 == "helper" { printf "\"%s\":{\"files\":%d,\"lines\":%d,\"weight\":%d}\n", $4, $2, $3, $2 * $3 }' \
    "$tmp/rows" | paste -sd',' -)
  printf '{"renders":%d,"helpers":%d,"instances":%d,"weight":%d,"by_helper":{%s}}\n' \
    "$renders" "$helpers" "$t_inst" "$t_weight" "$entries"
  exit 0
fi

if [ "$quiet" = 0 ]; then
  # heaviest first: weight = renders x body lines
  awk '$1 == "helper" { printf "%6d  %4d x %4d  %s\n", $2 * $3, $2, $3, $4 }' "$tmp/rows" \
    | sort -k1,1rn
  [ -f "$tmp/fail" ] && cat "$tmp/fail"
  echo
fi
printf 'helper census: %d renders, %d helpers, %d instances, %d emitted helper lines\n' \
  "$renders" "$helpers" "$t_inst" "$t_weight"
exit 0
