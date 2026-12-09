#!/bin/bash
# harness/rs-scaffold.sh — how much of a `--target rs` render is PROGRAM, and
# how much is runtime scaffolding.
#
# The three existing budgets weigh the scaffolding in pieces:
# `rust-prelude-budget.sh` the module-root declarations, `rust-helper-budget.sh`
# the `__sh_*` polyfills, `rs-idiom-census.sh` the idiom at the call sites. None
# of them answers the question the mission is judged by — "of this program's
# text, how much would a reader have to delete before seeing the shell script?"
# — because none of them puts the three regions next to each other per render.
#
#   ./harness/rs-scaffold.sh                 per-render split + summary
#   ./harness/rs-scaffold.sh --quiet         summary only
#   ./harness/rs-scaffold.sh --json          summary object (+ per-render with --each)
#   ./harness/rs-scaffold.sh --top=N         report only the N heaviest renders
#   ./harness/rs-scaffold.sh --each          include by_render in --json
#   ./harness/rs-scaffold.sh <prefix>        only examples whose name starts with <prefix>
#   ./harness/rs-scaffold.sh --dump=DIR      weigh an existing render dump
#   ./harness/rs-scaffold.sh --gate          fail if a gated number rose (exit 1)
#   ./harness/rs-scaffold.sh --write-pins    record the measurement (shrink-only)
#   ./harness/rs-scaffold.sh --verbose       with --gate/--write-pins: one line
#                                          per gated row (measured, pinned, and
#                                          the rule that fired: within pin,
#                                          lowered, excused share lift, or
#                                          EXCEEDED). A green --gate is then
#                                          auditable without reading the pins
#                                          file. --json stays pure JSON, and
#                                          --verbose is a no-op in report mode.
#   ./harness/rs-scaffold.sh --pins=FILE     use another pin file
#   ./harness/rs-scaffold.sh --selftest      negative controls for the gate itself
#
# REGIONS. Three, cut where the renderer cuts them:
#   root     every line before the first line starting with `fn ` — the `use`
#            lines, the `static`s and the per-name `thread_local!` statics
#   helpers  from that first `fn ` up to (not including) `fn main` — the
#            `__sh_*` polyfills
#   body     `fn main() -> std::process::ExitCode {` to EOF — the program
# The first `fn` may BE `fn main` (a program that needs no polyfill); then
# root = whatever precedes it and helpers = 0.
#
# SCAFFOLD = root + helpers. That is the number this mission lowers: bytes a
# program carries because of its runtime, not because of its shell. It is
# reported as a share in BASIS POINTS (bp = 0.01%), because an integer percent
# hides the last round's improvement.
#
# BYTES are Σ (line length + 1): one newline per line, the same convention
# `rust-prelude-budget.sh` uses, so a render with no trailing newline reads one
# byte high. This is a WEIGHT, not a file size — the golden record's MANIFEST
# is the authority for the file's own sha256/size.
#
# SHRINK-ONLY PINS (`harness/rs-scaffold.txt`). Rows are:
#   width <renders>                 the measurement's width (may not FALL: a
#                                   narrower corpus would lower every total)
#   gated <key> <value>             may not rise
#   info  <key> <value>             reported, never gated
# Gated: root_bytes, helper_bytes, scaffold_bytes, median_bp, mean_bp,
# over50, max_bp. Info: body_bytes, body_lines, root_lines, helper_lines,
# scaffold_lines, p90_bp, max_render.
# `body_bytes` is deliberately NOT gated: a body may grow — a helper call in
# place of a 1 KB inline expansion grows the body it is inside while shrinking
# the scaffold around it — and the mission's own rule is to judge an emission
# by the class it removes, not by one number. Every share row (median_bp,
# mean_bp, max_bp, over50) is scaffold/(scaffold+body), so a body shrink can
# lift any of them; the gate therefore allows a share row to rise when the
# ungated body shrank and no scaffold byte row rose (the denominator moved, not
# the scaffold), and still rejects it when the body grew or any scaffold byte
# row rose. The same rule decides --write-pins: it refuses (exit 2) to raise a
# byte row unconditionally, and lets a share row rise only under that same
# body-shrank-with-scaffold-within-pin condition -- it does not blanket-refuse
# every GATED row, so this file can be re-recorded when the body itself moved.
#
# A render that fails to emit is reported as EMITFAIL and left out (that is a
# `fail-rs`/`rs-compile` red, not scaffold weight); the width row makes the
# omission visible to `--gate`.
#
# A dump that yields NO render at all is a usage error, not a measurement: it
# exits 2 and writes nothing. Recording an empty dump would write a width-0
# pins file, and gating against that file is green on nothing.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI="${OTRANSPILERL_BIN:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}"
EX="$ROOT/sh2perl/examples"

quiet=0; json=0; each=0; verbose=0; prefix=""; dump=""; top=0
gate=0; write_pins=0; pins_file=""; selftest=0
for a in "$@"; do
  case "$a" in
    --quiet) quiet=1 ;;
    --json) json=1 ;;
    --each) each=1 ;;
    --verbose) verbose=1 ;;
    --dump=*) dump="${a#--dump=}" ;;
    --top=*) top="${a#--top=}" ;;
    --gate) gate=1 ;;
    --write-pins) write_pins=1 ;;
    --pins=*) pins_file="${a#--pins=}" ;;
    --selftest) selftest=1 ;;
    -*) echo "rs-scaffold: unknown argument $a" >&2; exit 2 ;;
    *) prefix="$a" ;;
  esac
done
case "$top" in ''|*[!0-9]*) echo "rs-scaffold: --top needs a number: --top=N" >&2; exit 2 ;; esac
[ -n "$pins_file" ] || pins_file="$ROOT/harness/rs-scaffold.txt"
if [ -n "$prefix" ] && { [ "$gate" = 1 ] || [ "$write_pins" = 1 ]; }; then
  # a prefix run measures a SLICE: its totals cannot be compared with the
  # corpus-wide pins, so the gate refuses instead of lying
  echo "rs-scaffold: --gate weighs the whole corpus; drop the '$prefix' prefix" >&2
  exit 2
fi

# --- selftest ---------------------------------------------------------------
# Negative controls for the gate: a check nobody has seen fail is a check
# nobody can trust. Builds a three-render dump with a known shape, records
# pins from it, then requires the gate to fire on every direction that must be
# red and to stay quiet on the one direction that must be green.
if [ "$selftest" = 1 ]; then
  st=$(mktemp -d) || exit 1
  trap 'rm -rf "$st"' EXIT
  mkdir -p "$st/dump"
  # a.rs: root + `$1` helpers + a body — the render the scaffold gate is about
  make_a() {
    { printf 'use std::sync::Mutex;\n\nstatic __SH_RC: i32 = 0;\n\n'
      i=0
      while [ "$i" -lt "$1" ]; do
        printf 'fn __sh_h%s(x: i32) -> i32 {\n    x + %s\n}\n\n' "$i" "$i"
        i=$((i + 1))
      done
      printf 'fn main() -> std::process::ExitCode {\n    print!("{}", 1);\n    std::process::ExitCode::SUCCESS\n}\n'
    } > "$st/dump/a.rs"
  }
  # b.rs: no scaffolding at all
  printf 'fn main() -> std::process::ExitCode {\n    println!("hi");\n    std::process::ExitCode::SUCCESS\n}\n' > "$st/dump/b.rs"
  # c.rs: root + one helper + `$1` extra BODY lines (body growth, not scaffold)
  make_c() {
    { printf 'static __SH_OUT: i32 = 0;\n\nfn __sh_c() {}\n\n'
      printf 'fn main() -> std::process::ExitCode {\n    __sh_c();\n'
      i=0
      while [ "$i" -lt "$1" ]; do printf '    println!("x");\n'; i=$((i + 1)); done
      printf '    std::process::ExitCode::SUCCESS\n}\n'
    } > "$st/dump/c.rs"
  }
  make_a 2
  make_c 1
  fail=0
  say() { printf 'rs-scaffold selftest: %s\n' "$1"; }
  ok() { say "ok   $1"; }
  bad() { say "FAIL $1"; fail=1; }
  P="$st/pins"

  out=$("$0" --dump="$st/dump" --quiet 2>&1)
  case "$out" in *"3 renders"*) ok "three renders classified" ;; *) bad "expected 3 renders: $out" ;; esac

  # a.rs must sort as the heaviest scaffold share (root+helpers dominate it)
  heavy=$("$0" --dump="$st/dump" --top=1 2>/dev/null | command grep -o '  [abc]$' | tr -d ' ')
  [ "$heavy" = "a" ] && ok "heaviest render is a.rs" || bad "heaviest render was '$heavy', wanted a"

  "$0" --dump="$st/dump" --write-pins --pins="$P" >/dev/null 2>&1 && ok "pins written" || bad "could not write pins"

  "$0" --dump="$st/dump" --gate --pins="$P" >/dev/null 2>&1 && ok "gate quiet on the unchanged dump" || bad "gate fired on an unchanged dump"

  # 1. a helper that grows must be red (the helper has to sit BEFORE `fn main`:
  #    text after the body boundary is body, and body growth is green on purpose)
  make_a 3
  "$0" --dump="$st/dump" --gate --pins="$P" >/dev/null 2>&1 && bad "gate missed a grown helper" || ok "gate fired on a grown helper"

  # 2. --write-pins must REFUSE to raise the recorded scaffold (exit 2)
  "$0" --dump="$st/dump" --write-pins --pins="$P" >/dev/null 2>&1
  rc=$?
  [ "$rc" = 2 ] && ok "write-pins refused to raise the scaffold" || bad "write-pins exited $rc, wanted 2"

  # 3. a narrower corpus must be red even though every total fell
  cp "$st/dump/a.rs" "$st/held.rs"; rm -f "$st/dump/a.rs"
  "$0" --dump="$st/dump" --gate --pins="$P" >/dev/null 2>&1 && bad "gate missed a narrower corpus" || ok "gate fired on a narrower corpus"
  mv "$st/held.rs" "$st/dump/a.rs"

  # 4. a pure BODY growth is green (body_bytes is info, not gated)
  make_a 2
  make_c 300
  "$0" --dump="$st/dump" --gate --pins="$P" >/dev/null 2>&1 && ok "gate quiet on body-only growth" || bad "gate fired on body-only growth"

  # 5. the same reduction the other way: a shrunken scaffold is allowed
  make_a 0
  "$0" --dump="$st/dump" --gate --pins="$P" >/dev/null 2>&1 && ok "gate quiet on a shrunken scaffold" || bad "gate fired on a shrunken scaffold"

  # 6. the exception's boundary: the body may shrink and lift a share, but a
  #    scaffold byte row that grows must stay red even with the body shrunk.
  #    Pin a one-helper / three-body-line dump, then grow a helper to two and
  #    shrink the body to one line: scaffold must rise while body falls, and
  #    the gate must still be red (the denominator does not excuse it).
  {
    printf 'use std::sync::Mutex;\n\nstatic __SH_RC: i32 = 0;\n\n'
    printf 'fn __sh_h0(x: i32) -> i32 {\n    x + 0\n}\n\n'
    printf 'fn main() -> std::process::ExitCode {\n    print!("{}", 1);\n    println!("a");\n    println!("b");\n    println!("c");\n    std::process::ExitCode::SUCCESS\n}\n'
  } > "$st/dump/a.rs"
  "$0" --dump="$st/dump" --write-pins --pins="$P" >/dev/null 2>&1
  {
    printf 'use std::sync::Mutex;\n\nstatic __SH_RC: i32 = 0;\n\n'
    printf 'fn __sh_h0(x: i32) -> i32 {\n    x + 0\n}\n\n'
    printf 'fn __sh_h1(x: i32) -> i32 {\n    x + 1\n}\n\n'
    printf 'fn main() -> std::process::ExitCode {\n    print!("{}", 1);\n    println!("a");\n    std::process::ExitCode::SUCCESS\n}\n'
  } > "$st/dump/a.rs"
  "$0" --dump="$st/dump" --gate --pins="$P" >/dev/null 2>&1 && bad "gate excused a grown helper by a shrunken body" || ok "gate stays red when helper grows and body shrinks"

  # 7. max_bp is a share row too: with the scaffold byte-identical and the body
  #    shrunk, max_bp rises (the heaviest render got a smaller denominator) and
  #    the gate must stay quiet. This is the case the two-row list used to miss.
  {
    printf 'use std::sync::Mutex;\n\nstatic __SH_RC: i32 = 0;\n\n'
    printf 'fn __sh_h0(x: i32) -> i32 { x + 0 }\n\n'
    printf 'fn main() -> std::process::ExitCode {\n    print!("{}", 1);\n'
    i=0
    while [ "$i" -lt 12 ]; do printf '    println!("a");\n'; i=$((i + 1)); done
    printf '    std::process::ExitCode::SUCCESS\n}\n'
  } > "$st/dump/a.rs"
  "$0" --dump="$st/dump" --write-pins --pins="$P" >/dev/null 2>&1
  {
    printf 'use std::sync::Mutex;\n\nstatic __SH_RC: i32 = 0;\n\n'
    printf 'fn __sh_h0(x: i32) -> i32 { x + 0 }\n\n'
    printf 'fn main() -> std::process::ExitCode {\n    print!("{}", 1);\n'
    i=0
    while [ "$i" -lt 2 ]; do printf '    println!("a");\n'; i=$((i + 1)); done
    printf '    std::process::ExitCode::SUCCESS\n}\n'
  } > "$st/dump/a.rs"
  "$0" --dump="$st/dump" --gate --pins="$P" >/dev/null 2>&1 && ok "gate quiet when only the body shrinks (max_bp share lift)" || bad "gate fired on a body-only shrink that lifted max_bp"

  # 8. --verbose must print the audit table on a green gate: every gated row
  #    with its measured value, the cap and the rule that fired. A green --gate
  #    is auditable only if that table appears; without it the flag is silent.
  "$0" --dump="$st/dump" --gate --verbose --pins="$P" > "$st/vout" 2>&1
  vrc=$?
  v_ok=0
  [ "$vrc" = 0 ] || v_ok=0
  command grep -q 'audit (measured < pinned, row, rule)' "$st/vout" && v_ok=1
  # every gated row in the pins file must appear in the audit table. Rows are
  # printed as "<measured> < <cap>  <name><pad><rule>", so match on the name
  # followed by whitespace, not on two exact spaces.
  for row in root_bytes helper_bytes scaffold_bytes median_bp mean_bp over50 max_bp; do
    command grep -Eq " $row[[:space:]]" "$st/vout" || v_ok=0
  done
  [ "$v_ok" = 1 ] && ok "--verbose prints the per-row audit on a green gate" || bad "--verbose audit table incomplete or missing"

  # 8b. an empty dump must be refused, not recorded: --write-pins on a dump
  #     with no render must exit 2 and leave the pins file untouched, and
  #     --gate must exit 2 instead of scoring a width-0 corpus as green.
  mkdir -p "$st/empty"
  "$0" --dump="$st/empty" --write-pins --pins="$P" >/dev/null 2>&1
  rc=$?
  [ "$rc" = 2 ] && ok "write-pins refuses an empty dump (exit 2, no width-0 record)" || bad "write-pins on an empty dump exited $rc, wanted 2"
  command grep -q '^width 0' "$P" && bad "an empty dump recorded a width-0 pins file" || ok "empty dump wrote no pins file"
  "$0" --dump="$st/empty" --gate --pins="$P" >/dev/null 2>&1
  rc=$?
  [ "$rc" = 2 ] && ok "gate refuses an empty dump (exit 2, not green on nothing)" || bad "gate on an empty dump exited $rc, wanted 2"

  # 9. --verbose on a red gate must still show the table (the audit is not
  #    only printed on the green path).
  make_a 3   # helper grows: must be red
  "$0" --dump="$st/dump" --gate --verbose --pins="$P" > "$st/vred" 2>&1
  vrc=$?
  [ "$vrc" = 1 ] || bad "--verbose red gate exited $vrc, wanted 1"
  command grep -q 'audit (measured < pinned, row, rule)' "$st/vred" && ok "--verbose prints the audit table on a red gate" || bad "--verbose audit table missing on a red gate"

  [ "$fail" = 0 ] && say "PASS (10 controls, 2 directions green)" || say "FAILED"
  exit "$fail"
fi

if [ -z "$dump" ]; then
  [ -x "$CLI" ] || { echo "rs-scaffold: CLI missing: $CLI (build otranspilerl-cli, or use --dump=DIR)" >&2; exit 2; }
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

# A dump that yields no render at all must not be recordable or passable. An
# empty dump is almost always a wrong --dump path or a total emit failure;
# recording it writes a width-0 pins file, and gating against that pins file
# is green on nothing. Exit 2 (a usage/tooling error) before any write.
if [ "$renders" -eq 0 ]; then
  if [ -n "$dump" ]; then
    echo "rs-scaffold: no render in dump dir: $dump (check the path; an empty dump is a usage error)" >&2
  else
    echo "rs-scaffold: 0 renders from the corpus (every example failed to emit? see $tmp/fail)" >&2
    [ -s "$tmp/fail" ] && sed 's/^/  /' "$tmp/fail" >&2
  fi
  exit 2
fi

# One record per render: `P <root_b> <helper_b> <body_b> <root_l> <helper_l> <body_l>`
# st: 0 root (nothing but declarations seen yet) / 1 helpers / 2 body
while IFS= read -r f; do
  awk '
    FNR == 1 { st = 0 }
    {
      n = length($0) + 1
      if (st == 0 && $0 ~ /^fn /) st = ($0 ~ /^fn main/) ? 2 : 1
      else if (st == 1 && $0 ~ /^fn main/) st = 2
      if (st == 0) { rb += n; rl++ }
      else if (st == 1) { hb += n; hl++ }
      else { bb += n; bl++ }
    }
    END { printf "P %d %d %d %d %d %d\n", rb, hb, bb, rl, hl, bl }
  ' "$f" >> "$tmp/rec"
  printf '%s\n' "$f" >> "$tmp/order"
done < "$tmp/list"

# join the two streams positionally: the order file is the name side of the record
paste -d' ' <(sed 's#.*/##; s#\.rs$##' "$tmp/order") <(awk '$1 == "P" { printf "%s %s %s %s %s %s\n", $2, $3, $4, $5, $6, $7 }' "$tmp/rec") \
  > "$tmp/joined"

# per render: pct bp, then the three regions; sorted heaviest-share first
awk '{ rb = $2; hb = $3; bb = $4; t = rb + hb + bb
       bp = (t > 0) ? int(10000 * (rb + hb) / t) : 0
       printf "%d %d %d %d %d %d %d %s\n", bp, rb, hb, bb, $5, $6, $7, $1 }' "$tmp/joined" \
  | sort -k1,1rn -k8,8 > "$tmp/rows"

sum() { awk -v c="$1" '{ s += $c } END { printf "%d", s }' "$tmp/rows"; }
rootb=$(sum 2); helpb=$(sum 3); bodyb=$(sum 4)
rootl=$(sum 5); helpl=$(sum 6); bodyl=$(sum 7)
scafb=$((rootb + helpb)); scafl=$((rootl + helpl))
totb=$((scafb + bodyb))
# two different numbers, deliberately: `corpus_bp` is the byte-weighted share
# of the whole corpus, `mean_bp` the arithmetic mean of the per-render shares.
# They answer different questions ("how much of the output is runtime" vs
# "how much does a typical program pay") and both are pinned.
corpus_bp=$(awk -v s="$scafb" -v t="$totb" 'BEGIN { printf "%d", (t > 0) ? int(10000 * s / t) : 0 }')
mean_bp=$(awk '{ s += $1 } END { printf "%d", (NR > 0) ? int(s / NR) : 0 }' "$tmp/rows")
median_bp=$(awk '{ print $1 }' "$tmp/rows" | sort -n | awk '{ a[NR] = $1 } END { printf "%d", (NR > 0) ? a[int(NR / 2) + 1] : 0 }')
p90_bp=$(awk '{ print $1 }' "$tmp/rows" | sort -n | awk '{ a[NR] = $1 } END { printf "%d", (NR > 0) ? a[int(NR * 0.9) + 1] : 0 }')
over50=$(awk '$1 > 5000 { n++ } END { printf "%d", n + 0 }' "$tmp/rows")
max_bp=$(awk 'NR == 1 { print $1 + 0 }' "$tmp/rows")
max_name=$(awk 'NR == 1 { print $8 }' "$tmp/rows")

{
  echo "width $renders"
  echo "gated root_bytes $rootb"
  echo "gated helper_bytes $helpb"
  echo "gated scaffold_bytes $scafb"
  echo "gated median_bp $median_bp"
  echo "gated mean_bp $mean_bp"
  echo "gated over50 $over50"
  echo "gated max_bp $max_bp"
  echo "info body_bytes $bodyb"
  echo "info body_lines $bodyl"
  echo "info root_lines $rootl"
  echo "info helper_lines $helpl"
  echo "info scaffold_lines $scafl"
  echo "info p90_bp $p90_bp"
  echo "info max_render $max_name"
} > "$tmp/vals"
val_of() { awk -v k="$1" '$2 == k { print $3; found = 1 } END { if (!found) print 0 }' "$tmp/vals"; }

# --- shrink-only pins -------------------------------------------------------
over=0
if [ "$gate" = 1 ] || [ "$write_pins" = 1 ]; then
  : > "$tmp/bad"; : > "$tmp/good"; : > "$tmp/rise"
  b_width=""
  # A fall is reported "lowered"; a rise the gate excused is reported
  # "allowed to rise". They are different outcomes and must not share a
  # prefix, or an allowed rise reads as a lowering.
  report_moves() {
    [ -s "$tmp/good" ] && sed 's/^ */rs-scaffold: lowered /' "$tmp/good"
    [ -s "$tmp/rise" ] && sed 's/^ */rs-scaffold: allowed to rise /' "$tmp/rise"
  }
  # --verbose prints, for every gated row, the measured value, the pin it is
  # held to and the rule that fired. That makes a green --gate auditable
  # without opening the pins file: the table is the same rows the gate read,
  # with the outcome attached. A share row above its cap is allowed only under
  # the body-shrank rule; anything else above cap is 'EXCEEDED'.
  verbose_audit() {
    printf 'rs-scaffold: audit (measured < pinned, row, rule)\n'
    printf '  %s < %s  width  %s renders (corpus anchor; may not fall)\n' \
      "$renders" "${b_width:-none}" "$renders"
    if [ -f "$pins_file" ]; then
      while IFS= read -r line; do
        case "$line" in '' | '#'*) continue ;; esac
        key=${line%% *}; rest=${line#* }
        case "$key" in
          gated)
            read -r name cap <<< "$rest"
            got=$(val_of "$name")
            rule="within pin"
            if [ "$got" -gt "${cap:-0}" ]; then
              if [ "$share_body_explained" = 1 ] && is_share_row "$name"; then
                rule="excused share lift (body $p_body -> $bodyb B shrank, scaffold rows within pin)"
              else
                rule="EXCEEDED"
              fi
            elif [ "$got" -lt "${cap:-0}" ]; then
              rule="lowered"
            fi
            printf '  %s < %s  %-14s %s\n' "$got" "$cap" "$name" "$rule"
            ;;
        esac
      done < "$pins_file"
    elif [ "$write_pins" = 1 ]; then
      # First record (or a pins file with no value for a row): there is no
      # prior cap, so there is nothing to rise or fall against. Show the
      # measured value and say this is the cap now being written.
      printf '  (first record: %s renders; each value below becomes the cap)\n' "$renders"
    else
      # No pins file and no write-pins: the gate has nothing to compare, so
      # say so instead of printing a table of empty caps.
      printf '  (no pins file: %s renders measured; no cap to audit against)\n' "$renders"
    fi
  }

  # Read the ungated body and the scaffold byte rows from the pins so a share
  # row can be judged in context (see the header above).
  p_body=""; p_scaf=""; p_root=""; p_help=""; b_width=""
  if [ -f "$pins_file" ]; then
    while IFS= read -r line; do
      case "$line" in '' | '#'*) continue ;; esac
      case "$line" in
        "info body_bytes "*) p_body=${line#info body_bytes } ;;
        "gated scaffold_bytes "*) p_scaf=${line#gated scaffold_bytes } ;;
        "gated root_bytes "*) p_root=${line#gated root_bytes } ;;
        "gated helper_bytes "*) p_help=${line#gated helper_bytes } ;;
        "width "*) b_width=${line#width } ;;
      esac
    done < "$pins_file"
  fi
  # A corpus that GREW by one render lifts every total by that render's own
  # weight — including the share rows, if the new render sits over 50%.
  # That is the same denominator move as a body shrink, not scaffold growth
  # in the old corpus: explain the share rise the same way, and say so.
  wide=0
  if [ -n "$b_width" ] && [ "$renders" -gt "${b_width:-0}" ]; then wide=1; fi
  # A share rise is the denominator moving (body shrank, every scaffold byte
  # row within pin) only when BOTH hold; otherwise it is a real rise.
  body_shrank=0; scaf_rise=0
  if [ -n "$p_body" ] && [ "$bodyb" -lt "$p_body" ]; then body_shrank=1; fi
  if [ "$wide" = 1 ]; then body_shrank=1; fi
  if [ -n "$p_scaf" ] && [ "$scafb" -gt "$p_scaf" ]; then scaf_rise=1; fi
  if [ -n "$p_root" ] && [ "$rootb" -gt "$p_root" ]; then scaf_rise=1; fi
  if [ -n "$p_help" ] && [ "$helpb" -gt "$p_help" ]; then scaf_rise=1; fi
  # Every share row is scaffold/(scaffold+body) and moves with the same
  # denominator: median_bp, mean_bp, max_bp and over50. A rise in any of them
  # while the ungated body shrank and every scaffold byte row stayed within pin
  # is the denominator moving, not the scaffold. The same predicate applies to
  # all four, so a body-only shrink that lifts the heaviest render's share is
  # allowed rather than mistaken for a scaffold regression.
  share_body_explained=0
  if [ "$body_shrank" = 1 ] && [ "$scaf_rise" = 0 ]; then share_body_explained=1; fi
  is_share_row() { case "$1" in median_bp | mean_bp | max_bp | over50) return 0 ;; *) return 1 ;; esac; }
  if [ -f "$pins_file" ]; then
    while IFS= read -r line; do
      case "$line" in '' | '#'*) continue ;; esac
      key=${line%% *}; rest=${line#* }
      case "$key" in
        width)
          read -r b_width <<< "$rest"
          if [ "$renders" -lt "${b_width:-0}" ]; then
            over=1
            printf '  %s < %s  WIDTH (a narrower corpus cannot clear the gate)\n' "$renders" "$b_width" >> "$tmp/bad"
          fi
          ;;
        gated)
          read -r name cap <<< "$rest"
          got=$(val_of "$name")
          if [ "$got" -gt "${cap:-0}" ]; then
            # A share row (median_bp/mean_bp/max_bp/over50) that rose while
            # the ungated body shrank and every scaffold byte row stayed
            # within pin is the denominator moving, not the scaffold: allow
            # and say so. A wider corpus (width rose) explains the same
            # rise the same way — the new renders carry their own weight.
            if [ "$share_body_explained" = 1 ] && is_share_row "$name"; then
              if [ "$wide" = 1 ]; then
                printf '  %s > %s  %s (allowed: corpus widened %s -> %s renders, scaffold rows within pin)\n' "$got" "$cap" "$name" "$b_width" "$renders" >> "$tmp/rise"
              else
                printf '  %s > %s  %s (allowed: body %s -> %s B shrank, scaffold rows within pin)\n' "$got" "$cap" "$name" "$p_body" "$bodyb" >> "$tmp/rise"
              fi
            else
              over=1
              printf '  %s > %s  %s\n' "$got" "$cap" "$name" >> "$tmp/bad"
            fi
          elif [ "$got" -lt "${cap:-0}" ]; then
            printf '  %s < %s  %s\n' "$got" "$cap" "$name" >> "$tmp/good"
          fi
          ;;
        info) : ;;
      esac
    done < "$pins_file"
  elif [ "$write_pins" = 0 ]; then
    echo "rs-scaffold: no pins file: $pins_file (record one with --write-pins)" >&2
    exit 2
  fi
  if [ "$write_pins" = 1 ]; then
    if [ "$over" = 1 ]; then
      echo "rs-scaffold: refusing to raise the scaffolding pins ($pins_file):" >&2
      cat "$tmp/bad" >&2
      echo "rs-scaffold: emit less scaffolding; the pins only ever shrink" >&2
      exit 2
    fi
    [ "$verbose" = 1 ] && verbose_audit
    {
      echo "# emitted-SCAFFOLDING pins for --target rs: SHRINK-ONLY, with the"
      echo "# share exception the gate applies. Read by --gate; written by"
      echo "# --write-pins under the rule the script header states (a byte row is"
      echo "# refused to rise unconditionally; a share row may rise when the body"
      echo "# shrank with every scaffold row within pin). The only way to lower"
      echo "# these numbers is to emit less scaffolding."
      echo "#"
      echo "# These are the POST-printClone measurement: the share pins move with"
      echo "# the ungated body, so re-recording after a body change (printClone,"
      echo "# a helper refactor) moves median_bp/mean_bp with it and is a change"
      echo "# of the body, not of the scaffold -- record it as such."
      echo "#"
      echo "# root     lines before the first top-level \`fn \` (use lines, statics,"
      echo "#          per-name thread_local! statics)"
      echo "# helpers  that first \`fn \` up to \`fn main\` (the __sh_* polyfills)"
      echo "# body     \`fn main\` to EOF"
      echo "# scaffold = root + helpers. Bytes are (line length + 1): one newline"
      echo "# per line, a WEIGHT not a file size. Shares are basis points."
      echo "#"
      echo "# body_bytes is info, not gated: a helper call replacing a 1 KB inline"
      echo "# expansion grows the body it sits in while the scaffold around it"
      echo "# shrinks, and the mission judges an emission by the class it removes."
      printf '# census: %d renders, root %d B, helpers %d B, body %d B, scaffold %d B (%.2f%%), median %d bp, %d over 50%%, max %d bp (%s)\n' \
        "$renders" "$rootb" "$helpb" "$bodyb" "$scafb" \
        "$(awk -v s="$scafb" -v t="$totb" 'BEGIN { printf "%.2f", (t > 0) ? 100 * s / t : 0 }')" \
        "$median_bp" "$over50" "$max_bp" "$max_name"
      awk '$1 == "width" || $1 == "gated" || $1 == "info"' "$tmp/vals"
    } > "$pins_file.tmp" && mv "$pins_file.tmp" "$pins_file"
    echo "rs-scaffold: recorded $renders renders into $pins_file (scaffold $scafb B, median $median_bp bp)"
    report_moves
    exit 0
  fi
  if [ "$over" = 1 ]; then
    # --verbose on a red run must still show the table, so the audit reads the
    # same rows as the EXCEEDED list: which rows exceeded and which stayed
    # within pin.
    [ "$verbose" = 1 ] && verbose_audit
    echo "rs-scaffold EXCEEDED ($pins_file):"
    cat "$tmp/bad"
    echo "rs-scaffold: a render may not carry more scaffolding than it did (shrink-only)"
    exit 1
  fi
  [ "$verbose" = 1 ] && verbose_audit
  echo "rs-scaffold: $renders renders, scaffold $scafb B (median $median_bp bp), within the ${b_width:-unrecorded}-render pins"
  report_moves
  exit 0
fi

# --- report ----------------------------------------------------------------
if [ "$json" = 1 ]; then
  extra=""
  if [ "$each" = 1 ]; then
    extra=$(awk '{ printf "\"%s\":{\"scaffold_bp\":%d,\"root_bytes\":%d,\"helper_bytes\":%d,\"body_bytes\":%d}\n", $8, $1, $2, $3, $4 }' "$tmp/rows" \
      | paste -sd',' -)
    extra=",\"by_render\":{$extra}"
  fi
  printf '{"renders":%d,"root_bytes":%d,"root_lines":%d,"helper_bytes":%d,"helper_lines":%d,"body_bytes":%d,"body_lines":%d,"scaffold_bytes":%d,"scaffold_lines":%d,"corpus_bp":%d,"mean_bp":%d,"median_bp":%d,"p90_bp":%d,"over50":%d,"max_bp":%d,"max_render":"%s"%s}\n' \
    "$renders" "$rootb" "$rootl" "$helpb" "$helpl" "$bodyb" "$bodyl" "$scafb" "$scafl" \
    "$corpus_bp" "$mean_bp" "$median_bp" "$p90_bp" "$over50" "$max_bp" "$max_name" "$extra"
  exit 0
fi

if [ "$quiet" = 0 ]; then
  awk -v top="$top" '
    { bp = $1; rb = $2; hb = $3; bb = $4
      lo = bp % 100; pc = int(bp / 100)
      printf "%3d.%02d%%  root %7d  help %7d  body %7d  %s\n", pc, lo, rb, hb, bb, $8 }
  ' "$tmp/rows" | { if [ "$top" -gt 0 ]; then head -n "$top"; else cat; fi; }
  [ -s "$tmp/fail" ] && cat "$tmp/fail"
  echo
fi
printf 'scaffold census: %d renders, root %d B / helpers %d B / body %d B, scaffold %d B = %.2f%% (median %d bp, p90 %d bp, %d over 50%%, max %d bp %s)\n' \
  "$renders" "$rootb" "$helpb" "$bodyb" "$scafb" \
  "$(awk -v s="$scafb" -v t="$totb" 'BEGIN { printf "%.2f", (t > 0) ? 100 * s / t : 0 }')" \
  "$median_bp" "$p90_bp" "$over50" "$max_bp" "$max_name"
exit 0
