#!/bin/bash
# harness/rust-prelude-budget.sh — the per-render PRELUDE, weighed.
#
# Every `--target rs` render opens with a block of module-root declarations
# (`use` lines and `static`s, plus the per-name `thread_local!` statics that
# hold shell variables) before the first `fn`. `rust-helper-budget.sh` weighs
# the polyfills BELOW that block; nothing weighed the block itself, and it is
# 186,651 B of the 1,621,438 B corpus — 11.5%, paid by every program that needs
# any of it.
#
#   ./harness/rust-prelude-budget.sh              per-entry table + summary
#   ./harness/rust-prelude-budget.sh --quiet      summary only
#   ./harness/rust-prelude-budget.sh --json       {"renders":N,"entries":E,"instances":I,"bytes":B,"region":R,"blanks":L,"by_entry":{...}}
#   ./harness/rust-prelude-budget.sh <prefix>     only examples whose name starts with <prefix>
#   ./harness/rust-prelude-budget.sh --dump=DIR   weigh an existing render dump
#   ./harness/rust-prelude-budget.sh --gate       fail if the prelude grew
#   ./harness/rust-prelude-budget.sh --write-budget  record the measurement
#   ./harness/rust-prelude-budget.sh --budget=FILE   use another budget file
#
# WHAT IS MEASURED. The region is the lines before the first line that starts
# with `fn ` — the module-root declarations. Rows are keyed by the DECLARED
# NAME, not by the line's text, so a spelling change (fully-qualified
# `std::sync::Mutex` -> an imported `Mutex`) keeps the same row:
#   entry <renders> <max-bytes> <key>
# `key` is `static:<NAME>` for a `static` or a `thread_local!` static,
# `use:<segment>` for a `use std::<segment>…` line (the first module segment,
# so a grouped `use std::sync::{…}` and a plain `use std::sync::atomic::Ordering;`
# are both `use:sync`), `other:<line>` for anything else, and `allow:fnmain`
# for the standalone `#[allow(non_upper_case_globals)]` that precedes
# `fn main`. `max-bytes` is the LONGEST that entry gets in any single render
# (variants exist: the IFS static initialises with a non-empty string), so a
# one-render variant cannot hide behind an average.
#   region <renders> <bytes>    the whole block, blanks included
#   total <instances> <bytes>   Σ weighed declarations, Σ their bytes
# `allow:fnmain` is not part of the region whenever helper fns sit between the
# attribute and `fn main` (99 of its 128 renders), so it is weighed on its own:
# it exists only because `fn main`'s body mentions a `__SHV_` binding
# (rust_backend.rs ~17433).
#
# SHRINK-ONLY, IN BYTES. `--gate` fails when the region grows, when a
# declaration's longest emission grows, when a declaration appears that the file
# does not list, or when the total declaration bytes rise. One allowance, the
# same one `rust-helper-budget.sh` makes: an entry may take on RENDERS only while
# the region total FALLS — a prelude that moves a program from one spelling to
# another is not growth, and the region row measures it. `--write-budget` records
# a measurement and REFUSES (exit 2) to raise any number, so the only way to
# change this file is to make an emission smaller and record the lower count.
#
# WHAT IS **NOT** GATED, and why (measured, PLAN v199 step 1): a `use:` row is
# present in the census but has no budget row, because its width is a GROUPING
# decision, not growth — `use std::sync::{atomic::{AtomicI32, Ordering}, Mutex};`
# is 60 B standing in for the 88 B of the three lines it replaces, so capping its
# width would forbid the pass that the region row already prices. The LINE COUNT
# is reported for the same reason: merging n single-line `thread_local!`s into one
# block costs `n + 2` lines and saves 18 B per name (the region row is the
# metric). Both are in `--json` and the table; neither is a number a change may
# quietly raise, because neither is a number this file records.
#
# A render that fails to emit is reported as EMITFAIL and left out (that is a
# `fail-rs`/`rs-compile` red, not prelude weight).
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
    -*) echo "prelude-budget: unknown argument $a" >&2; exit 2 ;;
    *) prefix="$a" ;;
  esac
done
[ -n "$budget_file" ] || budget_file="$ROOT/harness/rust-prelude-budget.txt"
if [ -n "$prefix" ] && { [ "$gate" = 1 ] || [ "$write_budget" = 1 ]; }; then
  echo "prelude-budget: --gate weighs the whole corpus; drop the '$prefix' prefix" >&2
  exit 2
fi
if [ -z "$dump" ]; then
  [ -x "$CLI" ] || { echo "prelude-budget: CLI missing: $CLI (build otranspilerl-cli)" >&2; exit 2; }
fi

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
: > "$tmp/list"
: > "$tmp/fail"

if [ -n "$dump" ]; then
  for f in "$dump"/*.rs; do
    [ -f "$f" ] || continue
    case "${f##*/}" in "$prefix"*) printf '%s\n' "$f" >> "$tmp/list" ;; esac
  done
else
  rsdir="$tmp/rs"; mkdir -p "$rsdir" || exit 1
  for f in "$EX"/"$prefix"*.sh; do
    [ -f "$f" ] || continue
    name=$(basename "$f" .sh)
    out="$rsdir/$name.rs"
    if ! "$CLI" --target rs "$f" > "$out" 2>/dev/null || [ ! -s "$out" ]; then
      echo "$name EMITFAIL" >> "$tmp/fail"; rm -f "$out"; continue
    fi
    printf '%s\n' "$out" >> "$tmp/list"
  done
fi
renders=$(wc -l < "$tmp/list" | tr -d ' ')

# one record per prelude line:  D <key> <bytes> | B <bytes> | A <bytes> | R <bytes>
: > "$tmp/rec"
while IFS= read -r f; do
  awk '
    BEGIN { inpre = 1; prev = ""; bytes = 0; held = 0 }
    # a standalone `#[allow]` is weighed once, as `allow:fnmain`, when `fn main`
    # turns out to be the line after it -- whether the attribute sits inside
    # the region (main is the first fn) or after the helpers (the usual case)
    {
      if (inpre && $0 ~ /^fn /) inpre = 0
      if (inpre) {
        b = length($0) + 1
        bytes += b
        if ($0 == "") print "B " b
        else if ($0 == "#[allow(non_upper_case_globals)]") held = b
        else if ($0 ~ /^use std::/) {
          seg = substr($0, 10); sub(/::.*/, "", seg)
          print "D use:" seg " " b
                  } else if ($0 ~ /^thread_local! \{/) {
            # ONE line: `thread_local! { [#[allow(...)] ]static NAME: … }`; the
            # compacted form instead puts `thread_local! {` on a line of its
            # own, with one item per following line (and a `}` at column 0)
            if ($0 ~ / static /) {
              rest = $0; sub(/^.* static /, "", rest)
              name = rest; sub(/:.*/, "", name)
              print "D static:" name " " b
            } else print "D other:thread_local-brace " b
          } else if ($0 == "}") {
            print "D other:close-brace " b
          } else {
            rest = ""
            if ($0 ~ /^static /) rest = substr($0, 8)
            if (rest != "") {
              name = rest; sub(/:.*/, "", name)
              print "D static:" name " " b
            } else print "D other:" substr($0, 1, 40) " " b
          }
      }
      if (prev == "#[allow(non_upper_case_globals)]" &&
          $0 == "fn main() -> std::process::ExitCode {") { print "A " (length(prev) + 1); held = 0 }
      else if (held) { print "D other:#[allow(non_upper_case_globals)] " held; held = 0 }
      prev = $0
    }
    END { if (held) print "D other:#[allow(non_upper_case_globals)] " held
          print "R " bytes }
  ' "$f" >> "$tmp/rec"
done < "$tmp/list"

# aggregate: entry <renders> <max-bytes> <key>; total; region; blanks
awk '
  $1 == "R" { reg += $2; next }
  $1 == "B" { blanks += $2; next }
  $1 == "A" { k = "allow:fnmain"; n[k]++; if ($2 > m[k]) m[k] = $2; inst++; bytes += $2; next }
  $1 == "D" { k = $2; n[k]++; if ($3 > m[k]) m[k] = $3; inst++; bytes += $3 }
  END {
    for (k in n) printf "entry %d %d %s\n", n[k], m[k], k
    printf "total %d %d\n", inst, bytes
    printf "region %d\n", reg
    printf "blanks %d\n", blanks
  }
' "$tmp/rec" > "$tmp/agg"
sort -k4,4 "$tmp/agg" | command grep '^entry ' > "$tmp/all"
# gated rows: everything but the `use:` rows (see the header: an import line's
# width is a grouping decision, and its bytes are inside the region row)
command grep -v ' use:' "$tmp/all" > "$tmp/rows" || : > "$tmp/rows"
entries=$(awk '$1 == "entry" { n++ } END { print n + 0 }' "$tmp/agg")
gated=$(wc -l < "$tmp/rows" | tr -d ' ')
t_inst=$(awk '$1 == "total" { print $2 + 0 }' "$tmp/agg")
t_bytes=$(awk '$1 == "total" { print $3 + 0 }' "$tmp/agg")
region=$(awk '$1 == "region" { print $2 + 0 }' "$tmp/agg")
blanks=$(awk '$1 == "blanks" { print $2 + 0 }' "$tmp/agg")

# --- shrink-only budget ----------------------------------------------------
over=0
if [ "$gate" = 1 ] || [ "$write_budget" = 1 ]; then
  b_inst=""; b_bytes=""; b_region=""
  : > "$tmp/bad"; : > "$tmp/spread"; : > "$tmp/seen"; : > "$tmp/new"
  if [ -f "$budget_file" ]; then
    while IFS= read -r line; do
      case "$line" in '' | '#'*) continue ;; esac
      key=${line%% *}; rest=${line#* }
      case "$key" in
        region)
          read -r _cap b_region <<< "$rest"
          if [ "$region" -gt "${b_region:-0}" ]; then
            over=1
            printf '  %s > %s  REGION bytes\n' "$region" "$b_region" >> "$tmp/bad"
          fi
          ;;
        total)
          # `total <declarations> <bytes>` in files written before the byte-only
          # cap; `total <bytes>` now. Either is read, and only BYTES are gated.
          read -r f1 f2 <<< "$rest"
          if [ -n "${f2:-}" ]; then b_bytes="$f2"; else b_bytes="$f1"; fi
          if [ "$t_bytes" -gt "${b_bytes:-0}" ]; then
            over=1
            printf '  %s > %s  TOTAL declaration bytes\n' "$t_bytes" "$b_bytes" >> "$tmp/bad"
          fi
          ;;
        entry)
          read -r capn capb name <<< "$rest"
          # a `use:` row is measured, not gated (see the header); a record
          # written before that rule still names one, and it is skipped rather
          # than compared against a grouping it predates
          case "$name" in use:*) continue ;; esac
          printf '%s\n' "$name" >> "$tmp/seen"
          gotn=$(awk -v n="$name" '$4 == n { print $2 + 0 }' "$tmp/agg")
          gotb=$(awk -v n="$name" '$4 == n { print $3 + 0 }' "$tmp/agg")
          if [ "${gotb:-0}" -gt "$capb" ]; then
            over=1
            printf '  %s x %s > %s x %s  %s\n' "${gotn:-0}" "${gotb:-0}" "$capn" "$capb" "$name" >> "$tmp/bad"
          elif [ "${gotn:-0}" -gt "$capn" ]; then
            printf '%s %s  %s\n' "$gotn" "$capn" "$name" >> "$tmp/spread"
          fi
          ;;
      esac
    done < "$budget_file"
    while read -r _ _ _ name; do
      if ! awk -v n="$name" '$0 == n { found = 1 } END { exit !found }' "$tmp/seen"; then
        gotn=$(awk -v n="$name" '$4 == n { print $2 + 0 }' "$tmp/agg")
        gotb=$(awk -v n="$name" '$4 == n { print $3 + 0 }' "$tmp/agg")
        if [ "${gotn:-0}" -gt 0 ]; then
          printf '  new entry %s x %s  %s\n' "$gotn" "$gotb" "$name" >> "$tmp/new"
          [ "$gate" = 1 ] && over=1
        fi
      fi
    done < "$tmp/rows"
    # renders moved to an entry: paid for only by a FALLING region
    if [ -s "$tmp/spread" ]; then
      if [ -z "$b_region" ] || [ "$region" -ge "$b_region" ]; then
        over=1
        while read -r gotn capn name; do
          printf '  %s > %s renders  %s (no region reduction to pay for it)\n' \
            "$gotn" "$capn" "$name" >> "$tmp/bad"
        done < "$tmp/spread"
      fi
    fi
  elif [ "$write_budget" = 0 ]; then
    echo "prelude-budget: no budget file: $budget_file (record one with --write-budget)" >&2
    exit 2
  fi
  if [ "$write_budget" = 1 ]; then
    if [ "$over" = 1 ]; then
      echo "prelude-budget: refusing to raise the prelude budget ($budget_file):" >&2
      cat "$tmp/bad" >&2
      [ -s "$tmp/new" ] && cat "$tmp/new" >&2
      echo "prelude-budget: make the emission smaller; the budget only ever shrinks" >&2
      exit 2
    fi
    {
      echo "# emitted-PRELUDE weight budget for --target rs: SHRINK-ONLY."
      echo "# Read by ./harness/rust-prelude-budget.sh --gate; written by"
      echo "# --write-budget, which refuses to raise any number, so the only way"
      echo "# to change it is to make an emission smaller and record the lower"
      echo "# count."
      echo "# Region = the lines before the first top-level \`fn \`: module-root"
      echo "# \`use\`s, \`static\`s and the per-name \`thread_local!\` statics that"
      echo "# hold shell variables. A row is keyed by the DECLARED NAME"
      echo "# (\`static:<NAME>\`, \`other:<line>\`), so a spelling change keeps its"
      echo "# row; <max-bytes> is the longest that entry gets in any one render, so a"
      echo "# one-render variant cannot hide. \`region\` is the whole block, blanks"
      echo "# included, and is the number a prelude change must lower. An entry may"
      echo "# take on renders only while \`region\` falls."
      printf '# census: %d renders, %d entries (%d gated), %d declarations, %d bytes, region %d bytes\n' \
        "$renders" "$entries" "$gated" "$t_inst" "$t_bytes" "$region"
      echo "# Gated rows: region, total bytes, and every declaration's max bytes."
      echo "# \`use:\` rows are measured in the census but have no row here: a"
      echo "# grouped import line's width is a grouping choice, and its bytes are"
      echo "# inside \`region\`. The line count is likewise reported, not gated."
      printf 'region %d %d\n' "$renders" "$region"
      printf 'total %d\n' "$t_bytes"
      awk '$1 == "entry" { printf "%s %s %d %s\n", $2, $3, $2 * $3, $4 }' "$tmp/rows" \
        | sort -k3,3rn -k4,4 \
        | while read -r f m _w name; do printf 'entry %s %s %s\n' "$f" "$m" "$name"; done
    } > "$budget_file.tmp" && mv "$budget_file.tmp" "$budget_file"
    echo "prelude budget: recorded $gated gated rows ($entries measured), $t_inst declarations, $t_bytes bytes, region $region in $budget_file"
    [ -s "$tmp/new" ] && sed 's/^ */prelude budget: /' "$tmp/new"
    exit 0
  fi
  if [ "$over" = 1 ]; then
    echo "prelude budget EXCEEDED ($budget_file):"
    cat "$tmp/bad"
    [ -s "$tmp/new" ] && cat "$tmp/new"
    echo "prelude budget: a render may not carry a heavier prelude than it did (shrink-only)"
    [ -s "$tmp/new" ] && echo "prelude budget: record new entries with --write-budget (they must be paid for by a lighter region)"
    exit 1
  fi
  echo "prelude budget: $gated gated rows ($entries measured), $t_inst declarations, $t_bytes bytes, region $region bytes, within the ${b_region:-unrecorded} allowed"
  [ -s "$tmp/new" ] && sed 's/^ */prelude budget: /' "$tmp/new"
  exit 0
fi

# --- census mode -----------------------------------------------------------
if [ "$json" = 1 ]; then
  by=$(awk '$1 == "entry" { printf "\"%s\":{\"renders\":%d,\"max_bytes\":%d}\n", $4, $2, $3 }' \
    "$tmp/all" | paste -sd',' -)
  printf '{"renders":%d,"entries":%d,"instances":%d,"bytes":%d,"region":%d,"blanks":%d,"by_entry":{%s}}\n' \
    "$renders" "$entries" "$t_inst" "$t_bytes" "$region" "$blanks" "$by"
  exit 0
fi

if [ "$quiet" = 0 ]; then
  awk '$1 == "entry" { printf "%7d  %4d x %4d  %s\n", $2 * $3, $2, $3, $4 }' "$tmp/all" \
    | sort -k1,1rn
  [ -s "$tmp/fail" ] && cat "$tmp/fail"
  echo
fi
printf 'prelude census: %d renders, %d entries, %d declarations, %d declaration bytes, region %d bytes (blanks %d)\n' \
  "$renders" "$entries" "$t_inst" "$t_bytes" "$region" "$blanks"
exit 0
