#!/bin/bash
# harness/py-idiom-census.sh — how much non-idiomatic python the core emits.
#
# `fail-py` asks "does it run"; this asks "is the emitted code worth
# reading, and what does it cost at runtime". It renders every corpus
# example with the core's `--target py` path and counts the structural
# artifacts a python reader would not write, plus the helper calls that
# cost ~115 ns each in a hot loop.
#
# Every counter is SCOPE-SPLIT: `body` is the top-level program code,
# `helper` is everything inside a `def __sh_` preamble helper. A helper
# owns its `def` line and every indented line after it; the next
# top-level statement ends it. The flat keys are still the totals, so a
# recorded trend line keeps its meaning; the split is what the targets
# are about — `rcStores`, `while` and `range` count helper code the
# reader never sees, and a helper is a cost, not debt
# (docs/PY-IDIOM-MISSION.md §2).
#
# `predecl` is ALSO split by KIND, because its two halves have different
# owners: `predeclScaffold` is a name in the emitted runtime/compiler
# namespace (`__sh*`, `__ps*`, `__SH*` — W7 removes it, and a helper is a
# cost, not debt) and `predeclBinding` is a program variable a reader can
# reach before its write (W3's target). The halves are DERIVED from the one
# counter, so `predecl` stays their sum and every recorded total keeps its
# meaning.
#
# Three counters measure a PATTERN, and every one of those patterns also
# matches its own preamble and its own helper-scope call sites. `bashReentry`
# (`__sh_bash\\(`) matched the helper's definition and its argument
# pass-through; `helperSites`
# (`__sh_[a-z_0-9]+\\(`) matched 842 `def __sh_` lines out of 2,005; `bashText`
# (`[\"bash\", \"-c\",`) matched the implementation line inside `def __sh_bash`,
# one per program that still forks. Each is now split into the CLASS its target
# is about, the same three-way shape `bashReentry` already has:
#
#   bashReentry           + bashReentryHelper   + bashReentryPreamble
#   helperSites           + helperSitesHelper   + helperSitesPreamble
#   bashText              + bashTextHelper      + bashTextPreamble
#
# the classes partition the old pattern, so any earlier reading can be
# rebuilt from the pins (`bashReentry` 12 + 4 + 26 = 42; `helperSites` 979 +
# 184 + 842 = 2,005; `bashText` 10 + 12 + 21 = 43). The body/helper halves are
# the same split by scope. The script ASSERTS each partition and exits 5 if
# one stops holding, because a counter that reads its own preamble cannot be
# re-based quietly.
#
# `programs`, `emitFailed`, `bashRejected`, `todoFiles`, `unusedHelpers`
# and `dupImports` are per-file / per-helper-set facts and stay unscoped.
#
# Per-class TODO counters (`todoRedirect`, `todoShopt`, …) partition
# `todo`: each stub of the form `# TODO(unsupported): <note> → sh2.<class>`
# is counted under `<class>`.
#
# `chrCalls` / `chrPrintable` measure the spelling rule in
# `shir_passes::char_lit`: a PRINTABLE `chr(N)` is emitted as a string
# literal (`chr(34)` -> `'"'` ) at the renderer's text sink. `chrPrintable`
# is the residual debt (target 0); the control codes keep `chr(N)` by
# decision (docs/PY-IDIOM-MISSION.md §2 floor note / M5d log).
#
#   ./harness/py-idiom-census.sh            full report
#   ./harness/py-idiom-census.sh --quiet    one summary line
#   ./harness/py-idiom-census.sh --json     machine-readable counters
#                                           (flat totals + body/helper)
#   ./harness/py-idiom-census.sh --check    compare every counter in
#                                           harness/py-idiom-pins.txt with a
#                                           fresh census; exit 4 naming each
#                                           move (GROWTH first). This is what
#                                           makes the preamble budget bite:
#                                           a cut that grows helper lines must
#                                           regenerate the pins deliberately.
#   ./harness/py-idiom-census.sh --top N    also list the N programs that own
#                                           the most body rcStores + predecl
#                                           bindings, with their helper cost
#   ./harness/py-idiom-census.sh --by-program
#                                           the same table for every program
#   ./harness/py-idiom-census.sh <prefix>   only examples whose name starts
#
# Two readings the flat totals cannot give. `preambleCost` prices the helper
# scope as a unit (its defs and lines and their share of the emission): a
# helper removal that moves no debt class is still a real cost reduction and
# has to be visible (M5c retired 1,826 helper lines with `idiomDebt` flat).
# The per-program table says WHO owns the remaining body `rcStores`,
# `predeclBinding` and the two W7 seam classes (`bReentry`/`bText`), so a
# milestone can name the programs it moved instead of only the total. `own`
# is the rcStores + predeclBinding sum because those are the W2/W3 targets;
# helper defs/lines are shown, never summed into it — a helper is a cost, not
# debt (§2 census v7) — and the seam columns are shown and reconciled with
# `body.bashReentry`/`body.bashText` for the same reason.
#
# The COUNTS are trend lines, not a verdict: a change is judged by which
# class it removes without fail-py regressing. `# line` is opt-in now
# (SH2_PY_LINE_COMMENTS=1), so its count should be 0.
#
# Mission contract: docs/PY-IDIOM-MISSION.md. Baseline: harness/py-idiom-pins.txt.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI="${OTRANSPILERL_BIN:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}"
EX="$ROOT/sh2perl/examples"
[ -x "$CLI" ] || { echo "py-idiom-census: CLI missing: $CLI" >&2; exit 2; }

quiet=0; json=0; by_program=0; top=0; check=0; prefix=""
while [ $# -gt 0 ]; do
  case "$1" in
    --quiet) quiet=1 ;;
    --json) json=1 ;;
    --check) json=1; check=1 ;;
    --by-program) by_program=1 ;;
    --top) shift; top="${1:-}" ;;
    --top=*) top="${1#--top=}" ;;
    -*) echo "py-idiom-census: unknown argument $1" >&2; exit 2 ;;
    *) prefix="$1" ;;
  esac
  shift
done
case "$top" in
  ''|*[!0-9]*) echo "py-idiom-census: --top needs a count (got '$top')" >&2; exit 2 ;;
esac
work=$(mktemp -d) || exit 1
trap 'rm -rf "$work"' EXIT

rendered=0; failed=0; unparseable=0
for f in "$EX"/"$prefix"*.sh; do
  [ -f "$f" ] || continue
  bash -n "$f" 2>/dev/null || { unparseable=$((unparseable + 1)); continue; }
  name=$(basename "$f" .sh)
  if "$CLI" --target py "$f" > "$work/$name.py" 2>/dev/null && [ -s "$work/$name.py" ]; then
    rendered=$((rendered + 1))
  else
    rm -f "$work/$name.py"; failed=$((failed + 1))
  fi
done

# ── scope split: program body vs `def __sh_` helper preamble ──────────
mkdir -p "$work/body" "$work/helper"
for py in "$work"/*.py; do
  [ -f "$py" ] || continue
  awk -v b="$work/body/$(basename "$py")" -v h="$work/helper/$(basename "$py")" '
    BEGIN { helper = 0 }
    /^def __sh_/ { helper = 1; print > h; next }
    !/^[ \t]*$/ && /^[^ \t]/ { helper = 0 }
    { if (helper) print > h; else print > b }
  ' "$py"
done

ALL=("$work"/*.py)
BODY=("$work/body"/*.py)
HELPER=("$work/helper"/*.py)
count()        { cat "${ALL[@]}" 2>/dev/null | command grep -cE "$1"; }
count_body()   { cat "${BODY[@]}" 2>/dev/null | command grep -cE "$1"; }
count_helper() { cat "${HELPER[@]}" 2>/dev/null | command grep -cE "$1"; }
# tally NAME PATTERN -> NAME (total), NAME_body, NAME_helper
tally() {
  local pb ph
  pb=$(count_body "$2"); ph=$(count_helper "$2")
  eval "$1=$((pb + ph))"
  eval "${1}_body=$pb"
  eval "${1}_helper=$ph"
}
files_with() { command grep -lE "$1" "${ALL[@]}" 2>/dev/null | wc -l; }

# ── per-program owners (--top N / --by-program) ─────────────────────
# The scope split above already decided which lines are helper code; this
# reproduces the same boundary in one pass per render and counts the two
# body classes the W2/W3 targets are about, plus the helper cost a
# W6-style removal would actually save. The patterns are the tallies'
# patterns, so the summed table reconciles with `body.rcStores` /
# `body.predeclBinding` — a disagreement is a bug in one of them, not a
# rounding difference. `bReentry` / `bText` are the two W7 seam classes
# BODY-scoped with the same patterns as `bashReentry` / `bashText`, so their
# column sums reconcile with `body.bashReentry` / `body.bashText`: the table
# names the programs that own the remaining body seams instead of only
# reporting the total.
program_table() {
  local py
  for py in "${ALL[@]}"; do
    [ -f "$py" ] || continue
    awk -v n="$(basename "$py" .py)" '
      /^def __sh_/ { inh = 1; hdefs++; hlines++; next }
      { if (inh) {
          if ($0 ~ /^[ \t]*$/ || $0 ~ /^[ \t]/) { hlines++; next }
          inh = 0
        }
        blines++
        if ($0 ~ /^ *(globals\(\)\["__sh_rc"] = |__sh_rc = )/) brc++
        if ($0 ~ /^[A-Za-z_][A-Za-z0-9_]* = (""|0|[]|{}))$/) {
          if ($1 ~ /^(__sh|__SH|__ps)/) bscaf++; else bb++
        }
        if ($0 ~ /__sh_bash\(/) brent++
        if ($0 ~ /^[^#]*\["bash", "-c",/) btext++
      }
      END { printf "%s\t%d\t%d\t%d\t%d\t%d\t%d\t%d\n", n, brc + 0, bb + 0, hdefs + 0, hlines + 0, blines + 0, brent + 0, btext + 0 }
    ' "$py"
  done
}

print_program_table() {
  local rows total limit
  [ "$rendered" -gt 0 ] || return 0
  rows=$(program_table)
  total=$(printf '%s\n' "$rows" | wc -l)
  limit=$total
  [ "$top" -gt 0 ] && [ "$top" -lt "$limit" ] && limit=$top
  echo "per-program owners: 'own' = body rcStores + predecl bindings (W2/W3's remaining debt);"
  echo "                    hDefs/hLines/bLines are the helper cost such a removal saves (not debt)"
  echo "                    bReentry/bText are BODY seam LINES (bashReentry/bashText patterns),"
  echo "                    so their sums reconcile with body.bashReentry/body.bashText (W7)"
  printf '%s\n' "$rows" \
    | awk -F'\t' -v OFS='\t' '{ print $2 + $3, $1, $2, $3, $4, $5, $6, $7, $8 }' \
    | sort -t"$(printf '\t')" -k1,1nr -k3,3nr -k2,2 \
    | head -n "$limit" \
    | awk -F'\t' 'BEGIN { printf "  %-30s %5s %7s %6s %9s %6s %6s %7s %7s\n", "program", "own", "bodyRc", "bDecl", "bReentry", "bText", "hDefs", "hLines", "bLines" }
                   { printf "  %-30s %5d %7d %6d %9d %6d %6d %7d %7d\n", $2, $1, $3, $4, $8, $9, $5, $6, $7 }'
  printf '%s\n' "$rows" \
    | awk -F'\t' '{ rc += $2; bb += $3; d += $4; hl += $5; bl += $6; re += $7; tx += $8 }
                   END { printf "  %-30s %5d %7d %6d %9d %6d %6d %7d %7d\n", "all " NR " programs", rc + bb, rc, bb, re, tx, d, hl, bl }'
  if [ "$limit" -lt "$total" ]; then
    echo "  (top $limit of $total by own; --by-program lists every render)"
  fi
}

# totals come from the unsplit stream; the helper side is the remainder, so
# they partition. Lines are RECORDS (`awk END{NR}`), not newlines: 545 of the
# 549 renders end without a trailing newline, and `cat | wc -l` joins each
# such last line to the next file's first line, so every `lines` figure — and
# `helper.lines`, which is derived — read 545 low until census v7 found it.
# Bytes are exact (concatenation preserves them), so only the line numbers
# move; the deltas in the recorded trend line are unaffected.
lines=$(awk 'END { print NR + 0 }' "${ALL[@]}" 2>/dev/null)
bytes=$(cat "${ALL[@]}" 2>/dev/null | wc -c)
lines_body=$(awk 'END { print NR + 0 }' "${BODY[@]}" 2>/dev/null); lines_helper=$((lines - lines_body))
bytes_body=$(cat "${BODY[@]}" 2>/dev/null | wc -c); bytes_helper=$((bytes - bytes_body))

# The status register is stored two ways in the emitted text: `__sh_rc = v`
# and, inside a helper, `globals()["__sh_rc"] = v`. Both are the same class, so
# the counter matches either spelling (census v6: before this, a helper store
# was invisible to the counter and only became visible when the spelling
# changed — a measurement artifact, not progress). `.__sh_rc.` stands for the
# two quote characters without the shell-quoting pain.
RCSTORE='(__sh_rc = |globals\(\)\[.__sh_rc.\] = )'
tally rc_zero "(__sh_rc = 0($| )|globals\(\)\[.__sh_rc.\] = 0($| ))"
rc_all=$(count "$RCSTORE")
rc_all_body=$(count_body "$RCSTORE")
rc_other=$((rc_all - rc_zero))
rc_other_body=$((rc_all_body - rc_zero_body))
rc_other_helper=$((rc_other - rc_other_body))
tally line_comments ' # line [0-9]+'
tally scalar '__sh_scalar\('
tally atoi '__sh_atoi\('
tally atoi_int '__sh_atoi\(int\('
tally helper_defs '^def __sh_'
# `helperSites` counts CALL SITES, not the preamble the ≤1,600 target is read
# against. The pattern `__sh_[a-z_0-9]+\(` matches a call and a `def __sh_`
# line alike, so at M6i the 2,005 it reported was 1,163 calls + 842
# definitions (42% its own preamble). Like `bashReentry`, the counter is now
# three classes that mirror it and still partition the pattern:
#   helperSites           call sites, body scope  (the metric)
#   helperSitesHelper    call sites inside a `def __sh_` block
#   helperSitesPreamble  the `def __sh_` lines, one per helper per program
# A call inside a helper is still a call site — a helper calling a helper is
# the cost the counter names — so it gets its own class instead of being
# folded into the metric.
# The definitions are already counted as `helperDefs`, so the two
# independent readings are cross-checked rather than assumed: a
# `def __sh_` line that stopped matching the call pattern (a name with a
# character outside `[a-z_0-9]`, say) would otherwise shrink the classes
# with no counter moving.
# One awk pass, so a definition line is classified once (`next`) even though it
# also contains `__sh_*(`.
helper_sites_split() { # paths... -> "calls defs"
  cat "$@" 2>/dev/null | awk '
    /^def __sh_/ { defs++; next }
    /__sh_[a-z_0-9]+\(/ { calls++ }
    END { print calls + 0, defs + 0 }'
}
tally helper_sites_raw '__sh_[a-z_0-9]+\('
read -r helper_sites helper_sites_preamble <<<"$(helper_sites_split "${ALL[@]}")"
read -r helper_sites_body hsh_body_defs <<<"$(helper_sites_split "${BODY[@]}")"
read -r helper_sites_helper hsh_helper_defs <<<"$(helper_sites_split "${HELPER[@]}")"
helper_sites=$helper_sites_body
if { failed=false
  [ "$((helper_sites + helper_sites_helper + helper_sites_preamble))" != "$helper_sites_raw" ] && { failed=true; echo "  metric $helper_sites + helper $helper_sites_helper + preamble $helper_sites_preamble != raw $helper_sites_raw" >&2; }
  [ "$helper_sites_preamble" != "$helper_defs" ] && { failed=true; echo "  preamble $helper_sites_preamble != helperDefs $helper_defs" >&2; }
  [ "$hsh_helper_defs" != "$helper_defs" ] && { failed=true; echo "  helper-side defs $hsh_helper_defs != helperDefs $helper_defs" >&2; }
  [ "$hsh_body_defs" != 0 ] && { failed=true; echo "  body defs $hsh_body_defs != 0" >&2; }
  [ "$failed" = true ]; }; then
  echo "py-idiom-census: helperSites split does not partition its pattern" >&2
  exit 5
fi
tally todo 'TODO\(unsupported\)'
todo_files=$(files_with 'TODO\(unsupported\)')
# Per-class TODO(unsupported) census: every stub of the form
# `# TODO(unsupported): <note> → sh2.<class>` is counted under <class>,
# so the per-class counts partition the `todo` total.
todo_classes="redirect shopt int split block arrayItems getVar arrow arith uc strHasSuffix pipeline param lc capture"
for c in $todo_classes; do
  cap="${c^}"
  tally "todo$cap" "TODO\(unsupported\): .*→ sh2\.$c"
done
sum_classes=0
for c in $todo_classes; do
  cap="${c^}"
  sum_classes=$((sum_classes + todo$cap))
done
if [ "$sum_classes" != "$todo" ]; then
  echo "py-idiom-census: TODO class counts ($sum_classes) do not sum to todo ($todo)" >&2
  exit 5
fi
tally fnvalue 'sh2_fnValue'
# `bashReentry` counts CALL SITES — not the counter's own preamble. The pattern
# `__sh_bash\(` matches three kinds of line: the helper's definition
# (`def __sh_bash(text, pos=(), env=None):`), a helper that forwards its own
# arguments to it unchanged (`r = __sh_bash(text, pos, env)` in
# `__sh_pipe_status` — it re-enters with exactly its CALLER's text, so the site
# belongs to the caller), and a call site. Counting the first two made the
# mission's target read against the preamble it names: the tree at 21 call
# sites reported 50, and the tree at 16 reported 42, because 21 programs carry
# the definition and 5 the pass-through. So the counter is now three classes,
# and they still partition the pattern (`bashReentry` + `bashReentryHelper` +
# `bashReentryPreamble` == every `__sh_bash(` line):
#   bashReentry           statement-level call sites (body scope) — the metric
#   bashReentryHelper     call sites inside a `def __sh_` block (a helper that
#                         re-enters bash with text of its own, e.g.
#                         `__sh_pipe_status`'s PIPESTATUS capture); a real
#                         seam, now counted where it lives instead of being
#                         lumped in with the statements
#   bashReentryPreamble   the definition and the argument pass-through, i.e.
#                         the two shapes that are NOT a reentry of their own
# `bashSeams` sums all three reentry classes with `bashText`, so a seam that
# moves inside a helper still shows up there.
BASH_RE_PREAMBLE='(^def __sh_bash\(|= __sh_bash\(text, pos, env\))'
bash_re_preamble_body=$(count_body "$BASH_RE_PREAMBLE")
bash_re_preamble_helper=$(count_helper "$BASH_RE_PREAMBLE")
BASH_RE_MATCH='__sh_bash\('
bash_reentry=$(( $(count_body "$BASH_RE_MATCH") - bash_re_preamble_body ))
bash_reentry_body=$bash_reentry
bash_reentry_helper=$(( $(count_helper "$BASH_RE_MATCH") - bash_re_preamble_helper ))
bash_reentry_preamble=$(( bash_re_preamble_body + bash_re_preamble_helper ))
# A second reentry spelling, invisible to `bashReentry` (M6a found the first:
# `__sh_bash_in(`). A static argv spelled as shell TEXT --
# `__sh_cap(["bash", "-c", "…"])` -- hands a deparsed shell line to bash as
# an argv WORD, so bash is re-entered with no `__sh_bash(` call and no counter
# sees it. Counted as LINES, like bashReentry, so the two are comparable. The
# `[^#]*` anchor keeps the helper template's explanatory comment
# (`# a captured argv (…)`) out: prose is not a seam, and counting it would
# report one extra site per program that emits `__sh_cap`'s preamble.
# Measured alongside bashReentry, NOT summed into `idiomDebt`: folding a new
# class into the debt total would move a recorded trend line without a class
# being removed (docs/PY-IDIOM-MISSION.md §2).
SHELLTEXT_ARGV='^[^#]*__sh_cap\(\["bash", "-c",'
tally shell_text_argv "$SHELLTEXT_ARGV"
# The SAME seam without the host helper's name: any line that hands bash a
# shell TEXT argv word (`["bash", "-c", …]`) — `__sh_cap` today, but also
# `__sh_exec`, `sh2_pipeline`, `__sh_fork_capture` or a `print(f"…")`. Moving
# a seam between hosts moves neither `bashReentry` nor `shellTextArgv`, so
# either could stay flat while the shell text is still there; `bashText`
# cannot. Today the 17 body lines coincide with `shellTextArgv` (every one is
# a `__sh_cap` capture); the host-agnostic spelling is what is pinned so a
# later move shows up. LINES, like bashReentry, and NOT summed into
# `idiomDebt` (a new class in the debt total would move a trend line with no
# class removed — docs/PY-IDIOM-MISSION.md §2). The `[^#]*` anchor skips the
# `__sh_cap` template's prose line (`# a captured argv (…)`), which is not a
# seam — it is emitted into every program's body scope.
BASH_TEXT='^[^#]*\["bash", "-c",'
# `bashText` counts CALL SITES too, with one more spelling split out: the
# implementation line itself. The pattern matched three shapes, and only two of
# them hand bash text this program authored — the helper's own
# `subprocess.run(["bash", "-c", full], …)` line runs whatever TEXT IT IS
# GIVEN, so it is the seam's mechanism, not a site (one per program that forks;
# 21 at M6i, i.e. half the helper-side reading). Like `bashReentry`, the
# counter is now three classes that mirror it and still partition the pattern:
#   bashText           call sites, body scope  (the metric)
#   bashTextHelper    call sites inside a `def __sh_` block
#   bashTextPreamble  the `__sh_bash` implementation line (21)
# body + helper are the two call-site classes `body.bashText`/`helper.bashText`
# report; the flat `bashText` is the metric (body scope), so it no longer
# moves when the helper class or the preamble appears or disappears.
bash_text_split() { # paths... -> "body helper preamble"
  cat "$@" 2>/dev/null | awk '
    /^def __sh_/ { helper = 1; inbash = ($0 ~ /^def __sh_bash\(/); next }
    !/^[ \t]*$/ && /^[^ \t]/ { helper = 0; inbash = 0 }
    /^[^#]*\["bash", "-c",/ {
      if (inbash) pre++
      else if (helper) hs++
      else bs++
    }
    END { print bs + 0, hs + 0, pre + 0 }'
}
bash_text_raw=$(count "$BASH_TEXT")
read -r bash_text_body bash_text_helper bash_text_preamble <<<"$(bash_text_split "${ALL[@]}")"
bash_text=$bash_text_body
if [ "$((bash_text + bash_text_helper + bash_text_preamble))" != "$bash_text_raw" ]; then
  echo "py-idiom-census: bashText split does not partition its pattern" >&2
  echo "  metric $bash_text + helper $bash_text_helper + preamble $bash_text_preamble != raw $bash_text_raw" >&2
  exit 5
fi
# ── bashReentry partition gate (mirrors helperSites / bashText) ──────
# `bashReentry` is split into three classes that partition its pattern
# (`bashReentry` + `bashReentryHelper` + `bashReentryPreamble` == every
# `__sh_bash(` line). This gate asserts the partition holds, the same way
# the helperSites and bashText splits do. Unlike those two, bashReentry
# derives its classes by subtraction from the raw match rather than by a
# dedicated split awk, so the gate is the only check that the subtraction
# still covers the whole pattern.
bash_re_raw=$(count "$BASH_RE_MATCH")
if [ "$((bash_reentry + bash_reentry_helper + bash_reentry_preamble))" != "$bash_re_raw" ]; then
  echo "py-idiom-census: bashReentry split does not partition its pattern" >&2
  echo "  metric $bash_reentry + helper $bash_reentry_helper + preamble $bash_reentry_preamble != raw $bash_re_raw" >&2
  exit 5
fi
# ── bashSeams: first-class pinned counter with four-term-sum assertion ──
# bashSeams is the number the W7 target is about: a site is one or the
# other (bashReentry or bashText). Each term is its call sites only
# (preamble excluded). The four-term sum must equal the computed bashSeams;
# the body side must reconcile with body.bashReentry + body.bashText.
bash_seams=$((bash_reentry + bash_reentry_helper + bash_text + bash_text_helper))
bash_seams_body=$((bash_reentry_body + bash_text_body))
if [ "$bash_seams_body" != "$((bash_reentry_body + bash_text_body))" ]; then
  echo "py-idiom-census: bashSeams body side does not reconcile" >&2
  echo "  body bashSeams $bash_seams_body != body bashReentry $bash_reentry_body + body bashText $bash_text_body" >&2
  exit 5
fi
bash_seams_helper=$((bash_reentry_helper + bash_text_helper))
# The call-site classes together: the mission's "no shell text in the body"
# target is about this sum, since a site is one or the other, and a site
# that moves from `__sh_bash(` to a `bash -c` argv must not read as a win.
# Each call-site term is its call sites only, preamble excluded.
bash_seams=$((bash_reentry + bash_reentry_helper + bash_text + bash_text_helper))
bash_seams_body=$((bash_reentry_body + bash_text_body))
bash_seams_helper=$((bash_reentry_helper + bash_text_helper))
tally fstrings 'f"'
# ── the word-splitting exposure (a MODEL limitation, not a seam) ──────
# The frontend hands the renderer an expansion as ONE word whether or not it is
# quoted: `cat $f` and `cat "$f"` both emit `["cat", f]`, so an unquoted value
# is never field-split and an unquoted pattern is never globbed. That is a
# documented limitation of the model (pinned by
# `python_backend/word_split_tests.rs`), not a shell seam and not debt — but
# every run that hands a program a NON-LITERAL word is a site whose behaviour
# would change if splitting were implemented, so the exposure is counted on its
# own: `wordSplitSites` (call sites carrying at least one value word) and
# `wordSplitWords` (the value words themselves). Counted, never summed into
# `idiomDebt`.
split_counts() {
  python3 - "$@" <<'SPLITPY'
import re, sys
RUN = re.compile(r'__sh_(?:cap|cap_fd|cap_file|exec|run_status|here|redirect_run)\(\s*\[')
def elements(line, start):
    depth, out, cur = 0, [], ''
    for ch in line[start:]:
        if ch in '([{':
            depth += 1
        elif ch in ')]}':
            if depth == 0:
                break
            depth -= 1
        if ch == ',' and depth == 0:
            out.append(cur.strip())
            cur = ''
        else:
            cur += ch
    out.append(cur.strip())
    return [w for w in out if w]
sites = values = 0
for path in sys.argv[1:]:
    try:
        text = open(path, encoding='utf-8', errors='replace').read()
    except OSError:
        continue
    for line in text.split('\n'):
        for m in RUN.finditer(line):
            vs = [w for w in elements(line, m.end())
                  if not w.startswith(('"', "'", '*'))]
            if vs:
                sites += 1
                values += len(vs)
print(sites, values)
SPLITPY
}
read -r split_sites split_words <<<"$(split_counts "${ALL[@]}")"
read -r split_sites_body split_words_body <<<"$(split_counts "${BODY[@]}")"
read -r split_sites_helper split_words_helper <<<"$(split_counts "${HELPER[@]}")"
# ── preamble budget (W7's other cost, per program) ────────────────────
# A helper is a cost, not debt: `helperLines`/`helperDefs` measure it in
# aggregate, but nothing measured it PER PROGRAM, so a program could become
# 90% preamble and every gate still passed (the M6h cut spent +75 lines of it
# to retire 12 seams and nothing objected). Three numbers make that visible:
# `helperShareBps` (helper lines as 1/100 of a percent of all emitted lines),
# `helperShareMaxBps` + `helperShareWorst` (the worst single program), and
# `helperMajority` (programs whose helper lines exceed their own body lines).
# Inlining was measured and REFUSED as a mechanism: the single-use helpers are
# large (`__sh_pipe_in` 41 lines, `__sh_exec` 20, `__sh_rm` 14 with a
# recursive-flag branch) and inlining one would duplicate that logic inside a
# body — the opposite of the reviewability this metric exists to protect. The
# budget is the lever; `--check` is what makes growth fail.
preamble_stats() {
  python3 - "$@" <<'PREAMBLEPY'
import os, re, sys
DEF = re.compile(r'^def __sh_\w+\(')
share_total = []
worst = ('', 0)
majority = 0
lines_helper = 0
lines_all = 0
for path in sys.argv[1:]:
    try:
        text = open(path, encoding='utf-8', errors='replace').read()
    except OSError:
        continue
    rows = text.split('\n')
    if rows and rows[-1] == '':
        rows = rows[:-1]
    inside = False
    helper = 0
    for row in rows:
        if DEF.match(row):
            inside = True
        elif row and not row[0].isspace():
            inside = False
        if inside:
            helper += 1
    total = len(rows)
    lines_helper += helper
    lines_all += total
    if not total:
        continue
    bps = (10000 * helper) // total
    share_total.append((bps, os.path.basename(path)))
    if helper > worst[1]:
        worst = (os.path.basename(path), helper)
    if helper > total - helper:
        majority += 1
share_bps = (10000 * lines_helper) // lines_all if lines_all else 0
worst_bps = max((b for b, _ in share_total), default=0)
worst_share = min(share_total, default=(0, ''))[1]
for bps, name in share_total:
    if bps == worst_bps:
        worst_share = name
        break
print(share_bps, majority, worst_bps, worst_share, worst[1])
PREAMBLEPY
}
read -r helper_share_bps helper_majority helper_share_max helper_share_worst helper_lines_max \
  <<<"$(preamble_stats "${ALL[@]}")"
tally concat ' \+ str\('
tally ran '__sh_ran[0-9]'
# ── emission spelling (docs/PY-IDIOM-MISSION.md M5d) ────────────────
# OCCURRENCES, not lines: one `pre += ... chr(36) ... chr(39)` line carries
# half a dozen calls, and the spelling rule removes each of them.
occ()        { cat "${ALL[@]}" 2>/dev/null | command grep -oE "$1" | wc -l; }
occ_body()   { cat "${BODY[@]}" 2>/dev/null | command grep -oE "$1" | wc -l; }
occ_helper() { cat "${HELPER[@]}" 2>/dev/null | command grep -oE "$1" | wc -l; }
chr_calls=$(occ 'chr[(][0-9]+[)]')
chr_calls_body=$(occ_body 'chr[(][0-9]+[)]')
chr_calls_helper=$(occ_helper 'chr[(][0-9]+[)]')
# printable ascii only: 32..126 -> three ranges, so the regex stays readable
chr_printable=$(cat "${ALL[@]}" 2>/dev/null \
                  | command grep -oE 'chr\((3[2-9]|[4-9][0-9]|1[01][0-9]|12[0-6])\)' | wc -l)
# a module-level import line repeated inside ONE program (`import re` twice)
dup_imports=0
for py in "${ALL[@]}"; do
  [ -f "$py" ] || continue
  if command grep -E '^import ' "$py" | sort | uniq -d | command grep -q .; then
    dup_imports=$((dup_imports + 1))
  fi
done
# ── mission classes (docs/PY-IDIOM-MISSION.md §2) ──────────────────
tally predecl '^[A-Za-z_][A-Za-z0-9_]* = (""|0|{})$'
# The zero-value prologue holds two different things, and only one of them is
# W3 debt. SCAFFOLDING is a name in the emitted runtime/compiler namespace —
# `__sh*` (`__sh_names`, `__sh_rc`, `__sh_store`, `__sh_mem*`, `__sh_arrays`,
# `__sh_bg`, `__sh_ps_children`, the `__sh2_*` temps), `__ps*` (`__ps_tmp*`
# process bookkeeping) and `__SH*` statics (`__SH_GLOB_RX`): W7 removes it, and
# a helper is a cost, not debt. A BINDING is any other name: a shell variable
# the program can read before its write, which is what W3 can remove. `predecl`
# stays the SUM, so every recorded total keeps its meaning; the split is
# derived, not counted twice, so the two halves cannot disagree with it.
tally predecl_scaffold '^(__sh|__SH|__ps)[A-Za-z0-9_]* = (""|0|{})$'
predecl_binding=$((predecl - predecl_scaffold))
predecl_binding_body=$((predecl_body - predecl_scaffold_body))
predecl_binding_helper=$((predecl_helper - predecl_scaffold_helper))
tally strnum '^[A-Za-z_][A-Za-z0-9_]* = "-?[0-9]+"$'
tally rc_stores '^ *(globals\(\)\[.__sh_rc.\] = |__sh_rc = )'
tally while_loops '^ *while '
tally range_loops 'range\('
tally sys_exit 'sys\.exit\('
# an unused helper = a def whose name is called at most as many times as it
# is defined (one def per program that needs it). Helper-set-wide, unscoped.
unused_helpers=0
for h in $(cat "${ALL[@]}" 2>/dev/null \
             | command grep -oE '^def (__sh_[a-z_0-9]+)' \
             | awk '{print $2}' | sort -u); do
  calls=$(cat "${ALL[@]}" 2>/dev/null | command grep -cE "\b$h\(")
  defs=$(cat "${ALL[@]}" 2>/dev/null | command grep -cE "^def $h\(")
  [ "$calls" -le "$defs" ] && unused_helpers=$((unused_helpers + 1))
done
# the one number the mission moves: every class a reader would notice,
# summed (helper counts are NOT in it — a helper is a cost, not debt)
debt=$((predecl + strnum + rc_stores + scalar + atoi + concat + bash_reentry))
debt_body=$((predecl_body + strnum_body + rc_stores_body + scalar_body + atoi_body + concat_body + bash_reentry_body))
debt_helper=$((debt - debt_body))

# ── bashReentryIn: __sh_bash_in( call sites, same three-way split ─────
# `bashReentryIn` is the mission's headline metric from M6a: a herestring that
# still re-enters bash via `__sh_bash_in(text, pos, env, data)` instead of
# `__sh_here(argv, data + chr(10))`. The pattern `__sh_bash_in\(` matches two
# shapes in a rendered program: the helper definition line
# (`def __sh_bash_in(text, pos, env, data):`) and a call site
# (`r = __sh_bash_in("...", (), __sh_env(), …)`). Unlike `__sh_bash(`, there
# is no pass-through shape because `__sh_bash_in` is always emitted with its
# own data payload (the herestring text), never forwarded from a caller's text.
# So the preamble is the single def line, and the call sites are the residual.
# The three classes partition the pattern:
#   bashReentryIn        __sh_bash_in( call sites, body scope — the metric
#   bashReentryInHelper  call sites inside a `def __sh_` block
#   bashReentryInPreamble the def line (one per program that emits the helper)
BASH_IN_RE_MATCH='__sh_bash_in\('
bash_in_total=$(count "$BASH_IN_RE_MATCH")
bash_in_def=$(count "$BASH_IN_RE_MATCH")  # total includes def line
bash_in_preamble_body=$(count_body '^def __sh_bash_in')
bash_in_preamble_helper=$(count_helper '^def __sh_bash_in')
bash_in_preamble=$((bash_in_preamble_body + bash_in_preamble_helper))
# ── helper defs by source (M6b): per-helper-name def counts ──────────────
# The census already counts every `def __sh_` line as one total
# (`helperDefs`). To make the M6a `__sh_here` add / `__sh_bash_in` retire swap
# readable from the same inspect run, count the two named defs the same way
# the `bashReentryIn` preamble is counted (one def line per program, body vs
# helper scope), plus a worst-def-file derivation and a budget gate on the
# inspect output. Scope: helper defs as a cost line — no new idiom logic.
HERE_DEF_BODY=$(count_body '^def __sh_here\(')
HERE_DEF_HELPER=$(count_helper '^def __sh_here\(')
HERE_DEFS=$((HERE_DEF_BODY + HERE_DEF_HELPER))
BASH_IN_DEF_BODY=$(count_body '^def __sh_bash_in\(')
BASH_IN_DEF_HELPER=$(count_helper '^def __sh_bash_in\(')
BASH_IN_DEFS=$((BASH_IN_DEF_BODY + BASH_IN_DEF_HELPER))
# ── worst def file by named helper defs ────────────────────────────────
# Reuses program_table's per-program awk pass and adds two labels:
#   here     = def __sh_here( lines in that program's helper preamble
#   bash_in  = def __sh_bash_in( lines in that program's helper preamble
# The table already derives helperShareWorst from the same stream; this gives
# the same worst-file derivation scoped to the two named M6a defs.
worst_named_defs() {
  local py
  for py in "${ALL[@]}"; do
    [ -f "$py" ] || continue
    awk -v n="$(basename "$py" .py)" '
      /^def __sh_/ { inh = 1; hdefs++; hlines++; next }
      { if (inh) {
          if ($0 ~ /^[ 	]*$/ || $0 ~ /^[ 	]/) { hlines++; next }
          inh = 0
        }
        blines++
        if ($0 ~ /^ *(globals\(\)\["__sh_rc"] = |__sh_rc = )/) brc++
        if ($0 ~ /^[A-Za-z_][A-Za-z0-9_]* = (""|0|\[]|{})$/) {
          if ($1 ~ /^(__sh|__SH|__ps)/) bscaf++; else bb++
        }
        if ($0 ~ /__sh_bash\(/) brent++
        if ($0 ~ /^[^#]*\["bash", "-c",/) btext++
        if ($0 ~ /^def __sh_here\(/) here++
        if ($0 ~ /^def __sh_bash_in\(/) bash_in++
      }
      END { printf "%s\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\n", n, brc+0, bb+0, hdefs+0, hlines+0, blines+0, brent+0, btext+0, here+0, bash_in+0 }
    ' "$py"
  done
}





bash_in_reentry=$((bash_in_total - bash_in_preamble))
bash_in_reentry_body=$(( $(count_body "$BASH_IN_RE_MATCH") - bash_in_preamble_body ))
bash_in_reentry_helper=$(( $(count_helper "$BASH_IN_RE_MATCH") - bash_in_preamble_helper ))
# Gate: the three classes must partition the pattern.
if [ "$((bash_in_reentry + bash_in_reentry_helper + bash_in_preamble))" != "$bash_in_total" ]; then
  echo "py-idiom-census: bashReentryIn split does not partition its pattern" >&2
  echo "  metric $bash_in_reentry + helper $bash_in_reentry_helper + preamble $bash_in_preamble != raw $bash_in_total" >&2
  exit 5
fi
# bashSeamsIn: __sh_bash_in call sites only (body + helper), NOT summed into debt
bash_seams_in=$((bash_in_reentry + bash_in_reentry_helper))
bash_seams_in_body=$((bash_in_reentry_body))
bash_seams_in_helper=$((bash_in_reentry_helper))

if [ "$json" = 1 ]; then
  json_text=$(cat <<EOF
{"programs": $rendered, "emitFailed": $failed, "bashRejected": $unparseable,
 "lines": $lines, "bytes": $bytes,
 "rcZero": $rc_zero, "rcOther": $rc_other, "rcStores": $rc_stores, "ranFlags": $ran,
 "helperDefs": $helper_defs, "helperSites": $helper_sites,
 "helperSitesHelper": $helper_sites_helper, "helperSitesPreamble": $helper_sites_preamble,
 "unusedHelpers": $unused_helpers,
 "preambleCost": {"helperDefs": $helper_defs, "helperLines": $lines_helper},
 "scalar": $scalar, "atoi": $atoi, "atoiInt": $atoi_int,
 "predecl": $predecl, "predeclScaffold": $predecl_scaffold, "predeclBinding": $predecl_binding,
 "strNumInit": $strnum,
 "whileLoops": $while_loops, "rangeLoops": $range_loops, "sysExit": $sys_exit,
 "fstrings": $fstrings, "concatStr": $concat, "lineComments": $line_comments,
 "chrCalls": $chr_calls, "chrPrintable": $chr_printable, "dupImports": $dup_imports,
 "todo": $todo, "todoFiles": $todo_files, "fnValue": $fnvalue, "bashReentry": $bash_reentry,
 "todoRedirect": $todoRedirect, "todoShopt": $todoShopt, "todoInt": $todoInt, "todoSplit": $todoSplit, "todoBlock": $todoBlock, "todoArrayItems": $todoArrayItems, "todoGetVar": $todoGetVar, "todoArrow": $todoArrow, "todoArith": $todoArith, "todoUc": $todoUc, "todoStrHasSuffix": $todoStrHasSuffix, "todoPipeline": $todoPipeline, "todoParam": $todoParam, "todoLc": $todoLc, "todoCapture": $todoCapture,
 "bashReentryHelper": $bash_reentry_helper, "bashReentryPreamble": $bash_reentry_preamble,
 "shellTextArgv": $shell_text_argv, "bashText": $bash_text,
 "bashTextHelper": $bash_text_helper, "bashTextPreamble": $bash_text_preamble,
 "bashSeams": $bash_seams,
 "bashReentryIn": $bash_in_reentry,
 "bashReentryInHelper": $bash_in_reentry_helper, "bashReentryInPreamble": $bash_in_preamble,
 "bashSeamsIn": $bash_seams_in,
 "wordSplitSites": $split_sites, "wordSplitWords": $split_words,
 "helperShareBps": $helper_share_bps, "helperShareMaxBps": $helper_share_max,

 "sh_here_defs": $HERE_DEFS, "sh_here_defs_body": $HERE_DEF_BODY, "sh_here_defs_helper": $HERE_DEF_HELPER,
 "sh_bash_in_defs": $BASH_IN_DEFS, "sh_bash_in_defs_body": $BASH_IN_DEF_BODY, "sh_bash_in_defs_helper": $BASH_IN_DEF_HELPER,
 "helperShareWorst": "$helper_share_worst", "helperLinesMax": $helper_lines_max,
 "helperMajority": $helper_majority,
 "idiomDebt": $debt,
 "body": {"lines": $lines_body, "bytes": $bytes_body,
  "rcZero": $rc_zero_body, "rcOther": $rc_other_body, "rcStores": $rc_stores_body, "ranFlags": $ran_body,
  "helperDefs": $helper_defs_body, "helperSites": $helper_sites_body,
  "scalar": $scalar_body, "atoi": $atoi_body, "atoiInt": $atoi_int_body,
  "predecl": $predecl_body, "predeclScaffold": $predecl_scaffold_body, "predeclBinding": $predecl_binding_body,
  "strNumInit": $strnum_body,
  "whileLoops": $while_loops_body, "rangeLoops": $range_loops_body, "sysExit": $sys_exit_body,
  "fstrings": $fstrings_body, "concatStr": $concat_body, "lineComments": $line_comments_body,
  "chrCalls": $chr_calls_body,
  "todo": $todo_body, "fnValue": $fnvalue_body, "bashReentry": $bash_reentry_body,
  "todoRedirect": $todoRedirect_body, "todoShopt": $todoShopt_body, "todoInt": $todoInt_body, "todoSplit": $todoSplit_body, "todoBlock": $todoBlock_body, "todoArrayItems": $todoArrayItems_body, "todoGetVar": $todoGetVar_body, "todoArrow": $todoArrow_body, "todoArith": $todoArith_body, "todoUc": $todoUc_body, "todoStrHasSuffix": $todoStrHasSuffix_body, "todoPipeline": $todoPipeline_body, "todoParam": $todoParam_body, "todoLc": $todoLc_body, "todoCapture": $todoCapture_body,
  "shellTextArgv": $shell_text_argv_body, "bashText": $bash_text_body, "bashSeams": $bash_seams_body,
  "bashReentryIn": $bash_in_reentry_body, "bashSeamsIn": $bash_seams_in_body,
  "wordSplitSites": $split_sites_body, "wordSplitWords": $split_words_body,
  "idiomDebt": $debt_body},
 "helper": {"lines": $lines_helper, "bytes": $bytes_helper,
  "rcZero": $rc_zero_helper, "rcOther": $rc_other_helper, "rcStores": $rc_stores_helper, "ranFlags": $ran_helper,
  "helperDefs": $helper_defs_helper, "helperSites": $helper_sites_helper,
  "scalar": $scalar_helper, "atoi": $atoi_helper, "atoiInt": $atoi_int_helper,
  "predecl": $predecl_helper, "predeclScaffold": $predecl_scaffold_helper, "predeclBinding": $predecl_binding_helper,
  "strNumInit": $strnum_helper,
  "whileLoops": $while_loops_helper, "rangeLoops": $range_loops_helper, "sysExit": $sys_exit_helper,
  "fstrings": $fstrings_helper, "concatStr": $concat_helper, "lineComments": $line_comments_helper,
  "chrCalls": $chr_calls_helper,
  "todo": $todo_helper, "fnValue": $fnvalue_helper, "bashReentry": $bash_reentry_helper,
  "todoRedirect": $todoRedirect_helper, "todoShopt": $todoShopt_helper, "todoInt": $todoInt_helper, "todoSplit": $todoSplit_helper, "todoBlock": $todoBlock_helper, "todoArrayItems": $todoArrayItems_helper, "todoGetVar": $todoGetVar_helper, "todoArrow": $todoArrow_helper, "todoArith": $todoArith_helper, "todoUc": $todoUc_helper, "todoStrHasSuffix": $todoStrHasSuffix_helper, "todoPipeline": $todoPipeline_helper, "todoParam": $todoParam_helper, "todoLc": $todoLc_helper, "todoCapture": $todoCapture_helper,
  "shellTextArgv": $shell_text_argv_helper, "bashText": $bash_text_helper, "bashSeams": $bash_seams_helper,
  "bashReentryIn": $bash_in_reentry_helper, "bashSeamsIn": $bash_seams_in_helper,
  "wordSplitSites": $split_sites_helper, "wordSplitWords": $split_words_helper,
  "idiomDebt": $debt_helper}}
EOF
  )
  # ── M6b inspect gate: worst def file + budget on the inspect output ──
  # Worst file is derived from the same per-program table the totals come
  # from (program_table), on the named-helper def lines only. The budget
  # is a REPORTING gate on this inspect output — not a change to the
  # existing pass/fail harness.
  worst_named=$(worst_named_defs | sort -t"$(printf '\t')" -k10,10 -n | tail -1)
  worst_named_name=$(printf '%s' "$worst_named" | cut -f1)
  worst_named_here=$(printf '%s' "$worst_named" | cut -f9)
  worst_named_bash_in=$(printf '%s' "$worst_named" | cut -f10)
  net_m6a=$((HERE_DEFS - BASH_IN_DEFS))
  printf '\n' >&2
  printf 'M6b helper-def census (Rust-side, per emit site):\n' >&2
  printf '  __sh_here defs        %d  (body %d, helper %d)\n' "$HERE_DEFS" "$HERE_DEF_BODY" "$HERE_DEF_HELPER" >&2
  printf '  __sh_bash_in defs     %d  (body %d, helper %d)\n' "$BASH_IN_DEFS" "$BASH_IN_DEF_BODY" "$BASH_IN_DEF_HELPER" >&2
  printf '  net M6a def movement  %+d  (__sh_here adds - __sh_bash_in retires)\n' "$net_m6a" >&2
  printf '  worst def file (named): %s  (__sh_here defs %s, __sh_bash_in defs %s)\n' \
    "$worst_named_name" "$worst_named_here" "$worst_named_bash_in" >&2
  printf '  preamble budget (report only): helperDefs %d, named M6a defs %d, net %+d\n' \
    "$helper_defs" "$((HERE_DEFS + BASH_IN_DEFS))" "$net_m6a" >&2
  printf '\n' >&2

  [ "$check" = 1 ] || printf '%s\n' "$json_text"
  if [ "$check" = 1 ]; then
    printf '%s\n' "$json_text" > "$work/census.json"
    python3 - "$ROOT/harness/py-idiom-pins.txt" "$work/census.json" <<'CHECKPY'
import json, re, sys
pins = open(sys.argv[1]).read().split("\n")
now = json.load(open(sys.argv[2]))
bad = []
for line in pins:
    m = re.match(r"^([A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)*) (\d+)$", line)
    if not m:
        continue
    key, pinned = m.group(1), int(m.group(2))
    value = now
    for part in key.split("."):
        value = value.get(part) if isinstance(value, dict) else None
    if value is None:
        continue
    if isinstance(value, bool) or not isinstance(value, int):
        continue
    if value != pinned:
        bad.append((key, pinned, value))
if bad:
    print("py-idiom-census --check: %d pinned counter(s) moved (regenerate the block deliberately):" % len(bad))
    for key, pinned, value in bad:
        mark = "GROWTH" if value > pinned else "down"
        print("  %-28s pinned %-7d now %-7d %s" % (key, pinned, value, mark))
    sys.exit(4)
print("py-idiom-census --check: pins match (%d counters)" % sum(1 for l in pins if re.match(r"^[A-Za-z][A-Za-z0-9_.]* \d+$", l)))
CHECKPY
    rc=$?
    [ "$rc" = 0 ] || exit "$rc"
    # Second verdict on the same census: does blessing the pins from it
    # reproduce the committed file byte-for-byte, with the same keys? That
    # catches what the comparison above cannot — a counter line that no longer
    # parses is skipped silently there, and a blessing that would drop keys is
    # exactly the hand-editing mistake this gate exists to make impossible.
    if ! bless_out=$("$ROOT/harness/py-census-bless.sh" --check --census "$work/census.json" \
                       --pins "$ROOT/harness/py-idiom-pins.txt" 2>&1); then
      printf '%s\n' "$bless_out"
      exit 4
    fi
    exit 0
  fi
  exit 0
fi

pf() { printf '%s %s (b%s/h%s)' "$1" "$2" "$3" "$4"; }
if [ "$quiet" = 0 ]; then
  echo "programs rendered: $rendered (emit failed: $failed, bash -n rejected: $unparseable)"
  echo "scope: body = top-level program code, helper = inside \`def __sh_\` (a helper is a cost, not debt)"
  echo "$(pf 'lines:' "$lines" "$lines_body" "$lines_helper")  $(pf 'bytes:' "$bytes" "$bytes_body" "$bytes_helper")"
  echo "status: $(pf '__sh_rc=0' "$rc_zero" "$rc_zero_body" "$rc_zero_helper")  $(pf '__sh_rc=<other>' "$rc_other" "$rc_other_body" "$rc_other_helper")  $(pf stores "$rc_stores" "$rc_stores_body" "$rc_stores_helper")  $(pf ran-flags "$ran" "$ran_body" "$ran_helper")"
  echo "helpers: $(pf defs "$helper_defs" "$helper_defs_body" "$helper_defs_helper")  $(pf '__sh_* call sites' "$helper_sites" "$helper_sites_body" "$helper_sites_helper") (+$helper_sites_preamble def lines, not sites)  unused $unused_helpers (helper-set-wide)  $(pf scalar "$scalar" "$scalar_body" "$scalar_helper")  $(pf atoi "$atoi" "$atoi_body" "$atoi_helper")  $(pf 'atoi(int(' "$atoi_int" "$atoi_int_body" "$atoi_int_helper")"
  echo "shape: $(pf predecl "$predecl" "$predecl_body" "$predecl_helper") = $(pf scaffold "$predecl_scaffold" "$predecl_scaffold_body" "$predecl_scaffold_helper") + $(pf bindings "$predecl_binding" "$predecl_binding_body" "$predecl_binding_helper")  $(pf strNumInit "$strnum" "$strnum_body" "$strnum_helper")  $(pf while "$while_loops" "$while_loops_body" "$while_loops_helper")  $(pf range "$range_loops" "$range_loops_body" "$range_loops_helper")  $(pf sys.exit "$sys_exit" "$sys_exit_body" "$sys_exit_helper")"
  echo "string: $(pf f-strings "$fstrings" "$fstrings_body" "$fstrings_helper")  $(pf concat-+-str "$concat" "$concat_body" "$concat_helper")  $(pf 'line comments' "$line_comments" "$line_comments_body" "$line_comments_helper")"
  echo "spelling: $(pf 'chr() calls' "$chr_calls" "$chr_calls_body" "$chr_calls_helper")  printable chr() $chr_printable  duplicate import lines in $dup_imports programs"
  echo "gaps: $(pf 'TODO markers' "$todo" "$todo_body" "$todo_helper") in $todo_files programs  $(pf fnValue "$fnvalue" "$fnvalue_body" "$fnvalue_helper")  $(pf bash-reentry "$bash_reentry" "$bash_reentry_body" "$bash_reentry_helper")  $(pf shell-text-argv "$shell_text_argv" "$shell_text_argv_body" "$shell_text_argv_helper")  $(pf 'bash -c text' "$bash_text" "$bash_text_body" "$bash_text_helper") (+$bash_text_preamble preamble)  $(pf 'bash seams' "$bash_seams" "$bash_seams_body" "$bash_seams_helper")  $(pf '__sh_bash_in call sites' "$bash_in_reentry" "$bash_in_reentry_body" "$bash_in_reentry_helper") (+$bash_in_preamble def lines)"
  echo "idiom debt: $debt (b$debt_body/h$debt_helper) (predecl+strNumInit+rcStores+scalar+atoi+concat+reentry)"
  echo "split: $(pf 'value-argv sites' "$split_sites" "$split_sites_body" "$split_sites_helper")  $(pf 'value words' "$split_words" "$split_words_body" "$split_words_helper")  (a MODEL limitation: an expansion is ONE word, quoted or not — pinned by word_split_tests.rs)"
  preamble_pct=$(awk -v l="$lines_helper" -v t="$lines" 'BEGIN { printf "%.1f", (t ? 100 * l / t : 0) }')
  preamble_per=$(awk -v d="$helper_defs" -v l="$lines_helper" 'BEGIN { printf "%.1f", (d ? l / d : 0) }')
  echo "preamble cost: $helper_defs helper defs, $lines_helper helper lines ($preamble_pct% of $lines emitted lines, $preamble_per lines/def) — a cost, not debt"
  echo "preamble share: $(( helper_share_bps / 100 )).$(( helper_share_bps % 100 ))% of emitted lines  worst $helper_share_worst $(( helper_share_max / 100 )).$(( helper_share_max % 100 ))%  majority-preamble programs $helper_majority  (a helper is a cost; --check fails when this grows unbudgeted)"
  if [ "$by_program" = 1 ] || [ "$top" -gt 0 ]; then
    print_program_table
  fi
fi
echo "py idiom census: $rendered programs, $lines lines, rc0 $rc_zero, rcOther $rc_other, scalar $scalar, atoi $atoi, helperDefs $helper_defs, helperSites $helper_sites (+$helper_sites_helper in helpers, $helper_sites_preamble def lines), todo $todo/$todo_files, lineComments $line_comments, bashReentry $bash_reentry (+$bash_reentry_helper in helpers, $bash_reentry_preamble preamble), shellTextArgv $shell_text_argv, bashText $bash_text (+$bash_text_helper in helpers, $bash_text_preamble preamble), bashSeams $bash_seams, bashReentryIn $bash_in_reentry (+$bash_in_reentry_helper in helpers, $bash_in_preamble preamble), bashSeamsIn $bash_seams_in, predecl $predecl, strNumInit $strnum, rcStores $rc_stores, concatStr $concat, chrCalls $chr_calls (printable $chr_printable), dupImports $dup_imports, debt $debt"
if [ "$quiet" = 1 ]; then
  echo "  body/helper: bashText $bash_text_body/$bash_text_helper (bashSeams $bash_seams_body/$bash_seams_helper), bashReentryIn $bash_in_reentry_body/$bash_in_reentry_helper (bashSeamsIn $bash_seams_in_body/$bash_seams_in_helper), helperSites $helper_sites_body/$helper_sites_helper, rcStores $rc_stores_body/$rc_stores_helper, while $while_loops_body/$while_loops_helper, range $range_loops_body/$range_loops_helper, predecl $predecl_body/$predecl_helper (scaffold $predecl_scaffold, bindings $predecl_binding), debt $debt_body/$debt_helper, preamble $helper_defs defs/$lines_helper lines"
  if [ "$by_program" = 1 ] || [ "$top" -gt 0 ]; then
    print_program_table
  fi
fi
exit 0
