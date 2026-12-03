#!/bin/bash
# harness/rust-warning-census.sh — generated-code warnings, measured.
#
# `fail-rs` runs rustc with warnings ignored, so a dead initializer or an
# unused binding can only grow there unseen. This census compiles every corpus
# example with the core `--target rs` output and reports the warnings rustc
# emits per program.
#
#   ./harness/rust-warning-census.sh            per-program counts + summary
#   ./harness/rust-warning-census.sh --quiet    summary only
#   ./harness/rust-warning-census.sh --json     {"programs":N,"warned":M,"warnings":W,"by_kind":{...}}
#   ./harness/rust-warning-census.sh <prefix>   only examples whose name starts with <prefix>
#   ./harness/rust-warning-census.sh --kinds=mut  which programs emit which warning kind
#   ./harness/rust-warning-census.sh --no-cache   ignore the incremental cache
#   ./harness/rust-warning-census.sh --gate      fail if any budget is exceeded
#   ./harness/rust-warning-census.sh --write-budget  record the measurement
#   ./harness/rust-warning-census.sh --budget=FILE   use another budget file
#
# SHRINK-ONLY BUDGET: `--gate` compares the corpus-wide total and every
# warning KIND against harness/rust-warning-budget.txt and exits 1 when one
# grew — so a fix must not pay for itself with a new warning somewhere else.
# A kind the file does not list is capped at 0. `--write-budget` records a
# measurement as the new budget and REFUSES (exit 2) to raise any number:
# the file may only shrink. Identifiers in backticks are normalised to `_`,
# so "value assigned to `i` is never read" and "value assigned to `j` is
# never read" are one row: the budget tracks kinds, not variable spellings.
#
# INCREMENTAL: rustc's stderr for an emission depends only on the emitted text
# and the compiler, so it is cached under
# ${TMPDIR:-/tmp}/rust-warning-census/<rustc-version>/<sha1-of-emission>.warn.
# A cold run costs one rustc per program; a warm run costs nothing for an
# unchanged render, which is what makes it usable per commit. Use --no-cache
# after changing rustc flags, and delete the dir when in doubt.
#
# A program that fails to compile is reported as COMPILEFAIL and counted
# separately: it is a `fail-rs` red, not a warning.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI="${OTRANSPILERL_BIN:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}"
EX="$ROOT/sh2perl/examples"
[ -x "$CLI" ] || { echo "census: CLI missing: $CLI (build otranspilerl-cli)" >&2; exit 2; }

quiet=0; json=0; prefix=""; kinds=0; kinds_grep=""; nocache=0
gate=0; write_budget=0; budget_file=""
for a in "$@"; do
  case "$a" in
    --quiet) quiet=1 ;;
    --json) json=1 ;;
    --no-cache) nocache=1 ;;
    --kinds) kinds=1 ;;
    --kinds=*) kinds=1; kinds_grep="${a#--kinds=}" ;;
    --gate) gate=1 ;;
    --write-budget) write_budget=1 ;;
    --budget=*) budget_file="${a#--budget=}" ;;
    -*) echo "census: unknown argument $a" >&2; exit 2 ;;
    *) prefix="$a" ;;
  esac
done
[ -n "$budget_file" ] || budget_file="$ROOT/harness/rust-warning-budget.txt"
if [ -n "$prefix" ] && { [ "$gate" = 1 ] || [ "$write_budget" = 1 ]; }; then
  # a prefix run measures a SLICE: its total cannot be compared with a
  # corpus-wide budget, so the gate refuses instead of lying
  echo "census: --gate measures the whole corpus; drop the '$prefix' prefix" >&2
  exit 2
fi

rc_id=$(rustc --version 2>/dev/null | tr -c 'A-Za-z0-9._-' '_')
cache="${TMPDIR:-/tmp}/rust-warning-census/${rc_id:-unknown}"
if [ "$nocache" = 0 ]; then
  mkdir -p "$cache" || { echo "census: cannot create $cache" >&2; exit 2; }
fi

tmp=$(mktemp) || exit 1
# $tmp.work is a DIRECTORY: the old `rm -f` could not remove it and printed
# `rm: cannot remove '...': Is a directory` on every single run, leaking one
# work dir per invocation.
trap 'rm -rf "$tmp" "$tmp.k" "$tmp.work" "$tmp.kinds" "$tmp.bad" "$tmp.bk" "$tmp.kn" "$tmp.ku"' EXIT
mkdir -p "$tmp.work"
programs=0; warned=0; total=0; fails=0; dep=0; cached=0
for f in "$EX"/"$prefix"*.sh; do
  [ -f "$f" ] || continue
  name=$(basename "$f" .sh)
  rs="$tmp.work/$name.rs"
  if ! "$CLI" --target rs "$f" > "$rs" 2>/dev/null || [ ! -s "$rs" ]; then
    echo "$name EMITFAIL" >> "$tmp"; fails=$((fails + 1)); continue
  fi
  programs=$((programs + 1))
  # a program that pulls in `regex`/`revera` has no manifest here; it builds
  # through the emitted Cargo project in fail-rs, so rustc alone would report
  # a bogus unresolved crate (not a warning, not a verdict)
  if command grep -qE 'regex::Regex|revera::' "$rs"; then
    echo "$name SKIP-dep" >> "$tmp"; dep=$((dep + 1)); continue
  fi
  key=$(sha1sum "$rs" 2>/dev/null | cut -d' ' -f1)
  cf="$cache/$key.warn"
  if [ "$nocache" = 0 ] && [ -n "$key" ] && [ -f "$cf" ]; then
    err=$(cat "$cf"); cached=$((cached + 1))
  else
    err=$(rustc --crate-name prog --emit=metadata -o "$tmp.work/$name.meta" "$rs" 2>&1)
    if [ "$nocache" = 0 ] && [ -n "$key" ]; then
      printf '%s' "$err" > "$cf"
    fi
  fi
  # EMITFAIL on a compile error: the census is about warnings, not verdicts
  if printf '%s' "$err" | command grep -q '^error'; then
    echo "$name COMPILEFAIL" >> "$tmp"; fails=$((fails + 1)); continue
  fi
  # rustc ends with `warning: N warnings emitted`, which is a SUMMARY, not a
  # warning: counting it made a one-warning program look like two and left a
  # `1 warning emitted` row in every census.
  kinds=$(printf '%s\n' "$err" | command grep '^warning: ' \
    | command grep -vE '^warning: [0-9]+ warnings? emitted$' | sed 's/^warning: //')
  n=$(printf '%s\n' "$kinds" | command grep -c .)
  if [ "$n" -gt 0 ]; then
    warned=$((warned + 1)); total=$((total + n))
    echo "$name $n" >> "$tmp"
    printf '%s\n' "$kinds" >> "$tmp.k"
    printf '%s\n' "$kinds" | sed "s/^/$name|/" >> "$tmp.kinds"
  fi
done

# --- shrink-only budget ----------------------------------------------------
# One row per warning KIND (backticked identifiers normalised to `_`) plus the
# corpus total. A kind the file does not list is capped at 0, so a new warning
# class fails the gate instead of hiding behind a total that happens to fit.
sed -e 's/`[^`]*`/`_`/g' "$tmp.k" > "$tmp.kn" 2>/dev/null || : > "$tmp.kn"
kind_count() {
  awk -v t="$1" '$0 == t { n++ } END { print n + 0 }' "$tmp.kn"
}
over=0
if [ "$gate" = 1 ] || [ "$write_budget" = 1 ]; then
  b_total=""
  : > "$tmp.bad"
  : > "$tmp.bk"
  sort -u "$tmp.kn" > "$tmp.ku"
  if [ -f "$budget_file" ]; then
    while IFS= read -r line; do
      case "$line" in
        '' | '#'*) continue ;;
      esac
      key=${line%% *}
      rest=${line#* }
      case "$key" in
        total) b_total=$rest ;;
        kind)
          cap=${rest%% *}
          text=${rest#* }
          printf '%s\n' "$text" >> "$tmp.bk"
          got=$(kind_count "$text")
          if [ "$got" -gt "$cap" ]; then
            over=1
            printf '  %-4s > %-4s %s\n' "$got" "$cap" "$text" >> "$tmp.bad"
          fi
          ;;
      esac
    done < "$budget_file"
    while IFS= read -r text; do
      if ! awk -v t="$text" '$0 == t { found = 1 } END { exit !found }' "$tmp.bk"; then
        got=$(kind_count "$text")
        if [ "$got" -gt 0 ]; then
          over=1
          printf '  %-4s > %-4s %s (kind not in the budget)\n' "$got" 0 "$text" >> "$tmp.bad"
        fi
      fi
    done < "$tmp.ku"
    if [ -n "$b_total" ] && [ "$total" -gt "$b_total" ]; then
      over=1
      printf '  %-4s > %-4s TOTAL warnings\n' "$total" "$b_total" >> "$tmp.bad"
    fi
  elif [ "$write_budget" = 0 ]; then
    echo "census: no budget file: $budget_file (record one with --write-budget)" >&2
    exit 2
  fi
  if [ "$write_budget" = 1 ]; then
    if [ "$over" = 1 ]; then
      echo "census: refusing to raise the warning budget ($budget_file):" >&2
      cat "$tmp.bad" >&2
      echo "census: a fix must not add warnings; the budget only ever shrinks" >&2
      exit 2
    fi
    {
      echo "# generated-code warning budget: SHRINK-ONLY."
      echo "# Read by ./harness/rust-warning-census.sh --gate; written by"
      echo "# --write-budget, which refuses to raise any number, so the only way"
      echo "# to change it is to fix warnings and record the lower count."
      echo "# Identifiers in backticks are normalised to \`_\`; a warning kind the"
      echo "# file does not list is capped at 0."
      printf 'total %d\n' "$total"
      { cat "$tmp.bk"; cat "$tmp.ku"; } | sort -u | while IFS= read -r text; do
        printf 'kind %d %s\n' "$(kind_count "$text")" "$text"
      done
    } > "$budget_file.tmp" && mv "$budget_file.tmp" "$budget_file"
    echo "warning budget: recorded $total warnings in $budget_file"
    exit 0
  fi
  if [ "$over" = 1 ]; then
    echo "warning budget EXCEEDED ($budget_file):"
    cat "$tmp.bad"
    exit 1
  fi
  echo "warning budget: $total warnings, within the ${b_total:-unrecorded} allowed"
  exit 0
fi

if [ "$json" = 1 ]; then
  printf '{"programs":%d,"warned":%d,"warnings":%d,"fails":%d,"by_kind":{' \
    "$programs" "$warned" "$total" "$fails"
  sep=""
  if [ -f "$tmp.k" ]; then
    sort "$tmp.k" | uniq -c | sort -rn | while read -r c k; do
      printf '%s"%s":%s' "$sep" "$(printf '%s' "$k" | sed 's/"/\\"/g')" "$c"
      sep=","
    done
  fi
  printf '}}\n'
  exit 0
fi

if [ "${kinds:-0}" = 1 ]; then
  # per-program kinds, so a warning class can be traced to the example that
  # emits it (e.g. which programs carry `variable does not need to be mutable`)
  sort "$tmp.kinds" 2>/dev/null | command grep -F -- "${kinds_grep:-}" || true
  exit 0
fi

if [ "$quiet" = 0 ]; then
  sort -k2,2rn "$tmp" | command grep -vE ' (COMPILEFAIL|EMITFAIL)$' || true
  command grep -E ' (COMPILEFAIL|EMITFAIL)$' "$tmp" || true
  echo
fi
echo "warning census: $programs programs, $warned with warnings, $total warnings, $fails not compiled, $dep skipped (cargo dep), $cached from cache"
if [ -f "$tmp.k" ]; then
  sort "$tmp.k" | uniq -c | sort -rn | head -10 | sed 's/^/  /'
fi
exit 0
