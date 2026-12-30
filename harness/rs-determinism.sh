#!/bin/bash
# harness/rs-determinism.sh — `--target rs` must be a PURE FUNCTION of the
# source text: prove it on the corpus, every time the renderer changes.
#
# WHY THIS EXISTS. Every byte-level comparison in this tree — a per-round
# render delta, the warning census's content-hash cache, fail-rs's stdout
# compare, a `diff -rq` between two verified states — silently assumes that
# rendering the same example twice gives the same bytes. Two failure modes
# break that assumption and both look like a behaviour change in the diff:
#
#   * HASH-ORDER LEAK. A `HashMap`/`HashSet` walked in iteration order (a shIR
#     verdict set, a per-scope name map, the helper registry) leaking that
#     order into the emitted text. Within one process the order is stable by
#     accident, so a single render never shows it.
#   * PATH LEAK. The INPUT PATH baked into the output (an absolute or temp
#     path in the emitted program), which makes a render depend on WHERE the
#     corpus lives instead of what it says — the bug that turns "same source,
#     same bytes" into "same source, same bytes if you run it from $PWD".
#
# So the corpus is rendered FOUR times and the outputs are diffed:
#
#   A  canonical paths, default threads
#   B  canonical paths, default threads          (repeat: seed / map order)
#   C  canonical paths, RAYON_NUM_THREADS=1      (thread-count independence)
#   D  a COPY of the corpus in a temp dir        (path independence)
#
# A != B is nondeterminism. A != C is thread-count dependence (the core has no
# rayon dependency today; this pass makes the day it gains one — or any
# dependency that reads RAYON_NUM_THREADS — a red check instead of a mystery
# diff). A != D is path leakage. A program that PANICS in one pass and not
# another is a difference too: the non-zero exits are compared as a set.
#
# Byte comparisons here use `cmp`, not a grep, so a partial render cannot read
# as clean; the four trees are per-pass directories compared file by file.
#
#   ./harness/rs-determinism.sh              # whole corpus
#   ./harness/rs-determinism.sh <prefix>     # examples whose name starts with
#   ./harness/rs-determinism.sh --quiet      # one summary line
#   ./harness/rs-determinism.sh --json       # {"programs":N,"ok":true,...}
#   ./harness/rs-determinism.sh --keep       # keep the render trees for triage
#   ./harness/rs-determinism.sh --selftest   # negative controls for THIS check
#
# A check nobody has seen fail is a check nobody can trust, so --selftest runs
# three controls against a synthetic corpus and a stub renderer: a
# deterministic stub (must PASS), a stub that embeds a random number (must be
# caught as A!=B) and a stub that echoes the input path (must be caught as
# A!=D and as a leaked path).
#
# EXIT: 0 every pass identical and no leaked path, 1 a difference (or a leak),
# 2 a setup error (no CLI). A COLD run is 4 renders of the corpus; that is
# ~1-2 minutes, so run it per renderer change, not per commit.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI="${OTRANSPILERL_BIN:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}"
EX="${RS_DET_EXAMPLES:-$ROOT/sh2perl/examples}"

quiet=0; json=0; keep=0; prefix=""; selftest=0
for a in "$@"; do
  case "$a" in
    --quiet) quiet=1 ;;
    --json) json=1 ;;
    --keep) keep=1 ;;
    --selftest) selftest=1 ;;
    -*) echo "rs-determinism: unknown argument $a" >&2; exit 2 ;;
    *) prefix="$a" ;;
  esac
done

# ── negative controls ───────────────────────────────────────────────────────
# `--selftest` owns its own temporary corpus and a stub "renderer", then
# re-invokes THIS script with OTRANSPILERL_BIN/RS_DET_EXAMPLES pointed at them,
# so the control exercises the real comparison code — not a re-implementation.
if [ "$selftest" = 1 ]; then
  st="${TMPDIR:-/tmp}/rs-determinism-selftest.$$"
  rm -rf "$st"; mkdir -p "$st/src"
  trap 'rm -rf "$st"' EXIT
  for n in one two three; do printf 'echo %s\n' "$n" > "$st/src/$n.sh"; done
  for mode in deterministic hashorder pathleak; do
    cat > "$st/cli-$mode" <<EOF
#!/bin/bash
# stub "renderer": \$3 is the example path
case "$mode" in
  deterministic) printf 'fn main() { println!("stub"); }\n' ;;
  hashorder)     printf 'fn main() { println!("%s"); }\n' "\$RANDOM" ;;
  pathleak)      printf 'fn main() { println!("%s"); }\n' "\$3" ;;
esac
EOF
    chmod +x "$st/cli-$mode"
  done
  st_fail=0
  for mode in deterministic hashorder pathleak; do
    case "$mode" in
      deterministic) want=0 ;;
      hashorder)     want=1 ;;
      pathleak)      want=1 ;;
    esac
    OTRANSPILERL_BIN="$st/cli-$mode" RS_DET_EXAMPLES="$st/src" "$0" --quiet > "$st/$mode.log" 2>&1
    got=$?
    if [ "$got" = "$want" ]; then
      echo "selftest: $mode -> exit $got (expected $want) ok"
    else
      echo "selftest: $mode -> exit $got (expected $want) FAILED"
      sed -n '1,5p' "$st/$mode.log"
      st_fail=1
    fi
  done
  # Attribution: the exit code alone would pass even if the check blamed the
  # wrong mechanism, so require the SUMMARY COUNTER to name it. `sed`, not
  # `grep -q`: the ripgrep alias rejects -q and a helper that answers "no" for
  # every input reads exactly like a correct negative.
  rep=$(sed -n 's/.*repeat=\([0-9]*\).*/\1/p' "$st/hashorder.log")
  if [ "${rep:-0}" -gt 0 ]; then
    echo "selftest: hashorder was caught by the repeat pass (repeat=$rep) ok"
  else
    echo "selftest: hashorder NOT attributed to the repeat pass FAILED"
    sed -n '1,5p' "$st/hashorder.log"
    st_fail=1
  fi
  lks=$(sed -n 's/.*leaks=\([0-9]*\).*/\1/p' "$st/pathleak.log")
  if [ "${lks:-0}" -gt 0 ]; then
    echo "selftest: pathleak was caught by the path scan (leaks=$lks) ok"
  else
    echo "selftest: pathleak NOT attributed to the path scan FAILED"
    sed -n '1,5p' "$st/pathleak.log"
    st_fail=1
  fi
  [ "$st_fail" = 0 ] && echo "rs-determinism selftest: 3/3 controls behaved" || echo "rs-determinism selftest: FAILED"
  exit "$st_fail"
fi

[ -x "$CLI" ] || { echo "rs-determinism: CLI missing: $CLI (build otranspilerl-cli)" >&2; exit 2; }
[ -d "$EX" ] || { echo "rs-determinism: corpus missing: $EX" >&2; exit 2; }

# When run on a large corpus without a prefix, delegate to the chunked
# driver so the run survives the box's ~5-minute process kill.
if [ -z "${RS_DETERMINISM_NO_CHUNK:-}" ] && [ -z "$prefix" ]; then
  n=$(ls "$EX"/*.sh 2>/dev/null | wc -l)
  if [ "$n" -gt 50 ]; then
    exec bash "$ROOT/harness/rs-determinism-chunked.sh" "$@"
  fi
fi

base="${TMPDIR:-/tmp}/rs-determinism.$$"
rm -rf "$base"
mkdir -p "$base/src" "$base/A" "$base/B" "$base/C" "$base/D"
cleanup() { [ "$keep" = 1 ] || rm -rf "$base"; }
trap cleanup EXIT

# The canonical list and the copied twin share basenames: pass D renders the
# same bytes from a different absolute directory, so any output that differs
# carries a path the renderer should never have embedded.
list="$base/list.can"
list_copy="$base/list.copy"
: > "$list"; : > "$list_copy"
for f in "$EX"/*.sh; do
  b=$(basename "$f")
  if [ -n "$prefix" ]; then
    case "$b" in "$prefix"*) ;; *) continue ;; esac
  fi
  printf '%s\n' "$f" >> "$list"
  cp "$f" "$base/src/$b"
  printf '%s\n' "$base/src/$b" >> "$list_copy"
done
programs=$(wc -l < "$list")
if [ "$programs" = 0 ]; then
  echo "rs-determinism: no examples matched '${prefix}'" >&2
  exit 2
fi

# render_pass <outdir> <listfile> [ENV=VALUE]
# One CLI process per example, exactly as the census and fail-rs do it, so a
# difference found here is a difference those tools would also see.
render_pass() {
  local out="$1" lf="$2" assign="${3:-}"
  local f b rc
  while IFS= read -r f; do
    b=$(basename "$f" .sh)
    if [ -n "$assign" ]; then
      env "$assign" OTRANSPILER_ROOT="$ROOT" "$CLI" --target rs "$f" > "$out/$b.rs" 2> "$out/$b.err"
    else
      OTRANSPILER_ROOT="$ROOT" "$CLI" --target rs "$f" > "$out/$b.rs" 2> "$out/$b.err"
    fi
    rc=$?
    [ "$rc" = 0 ] || printf '%s rc=%s\n' "$b" "$rc" >> "$out/.failures"
  done < "$lf"
}

render_pass "$base/A" "$list" ""
render_pass "$base/B" "$list" ""
render_pass "$base/C" "$list" "RAYON_NUM_THREADS=1"
render_pass "$base/D" "$list_copy" ""

# compare_pass <key> <human-label> <dir>
# Reports the number of differing programs and the first differing line, and
# also compares the SET of non-zero exits (a pass-dependent panic). The key is
# one word so the counters file stays a two-column table (`awk '$2 != 0'`).
compare_pass() {
  local key="$1" label="$2" other="$3"
  local n=0 first="" f b
  while IFS= read -r f; do
    b=$(basename "$f" .sh)
    if ! cmp -s "$base/A/$b.rs" "$other/$b.rs"; then
      n=$((n+1))
      [ -n "$first" ] || first="$b"
    fi
  done < "$list"
  local fa="$base/A/.failures" fo="$other/.failures"
  [ -f "$fa" ] || : > "$fa"
  [ -f "$fo" ] || : > "$fo"
  if ! diff -q "$fa" "$fo" > /dev/null 2>&1; then
    n=$((n+1))
    [ -n "$first" ] || first="$b"
  fi
  printf '%s %s\n' "$key" "$n" >> "$base/diffcounts"
  if [ "$n" != 0 ]; then
    printf '%s first=%s\n' "$key" "$first" >> "$base/difffirst"
    if [ "$quiet" = 0 ] && [ "$json" = 0 ]; then
      echo "rs determinism: $label differs in $n program(s), first: $first"
      diff -u "$base/A/$first.rs" "$other/$first.rs" 2>/dev/null | head -n 20
    fi
  fi
}

: > "$base/diffcounts"; : > "$base/difffirst"
compare_pass repeat   "A-vs-B (repeat)"       "$base/B"
compare_pass rayon1   "A-vs-C (RAYON_NUM_THREADS=1)" "$base/C"
compare_pass copytree "A-vs-D (copied tree)"  "$base/D"

diff_total=$(awk '$2 != 0 { s += $2 } END { print s + 0 }' "$base/diffcounts")

# A path leak is a separate, sharper failure than a diff: it names the exact
# path the renderer put into a program. Both the corpus dir and this run's
# temp base are unique enough that a hit is a real leak, not prose.
leak_n=0
leak_first=""
for pat in "$EX" "$base"; do
  while IFS= read -r hit; do
    [ -n "$hit" ] || continue
    leak_n=$((leak_n+1))
    [ -n "$leak_first" ] || leak_first=$(basename "$hit" .rs)
  done < <(command grep -l -F "$pat" "$base"/A/*.rs 2>/dev/null)
done

ok=1
[ "$diff_total" = 0 ] && [ "$leak_n" = 0 ] || ok=0

if [ "$json" = 1 ]; then
  ab=$(awk '$1=="repeat" {print $2}' "$base/diffcounts")
  ac=$(awk '$1=="rayon1" {print $2}' "$base/diffcounts")
  ad=$(awk '$1=="copytree" {print $2}' "$base/diffcounts")
  printf '{"programs":%d,"ok":%s,"diff_repeat":%d,"diff_rayon1":%d,"diff_copytree":%d,"path_leaks":%d,"leak_first":"%s"}\n' \
    "$programs" "$([ "$ok" = 1 ] && echo true || echo false)" \
    "${ab:-0}" "${ac:-0}" "${ad:-0}" "$leak_n" "$leak_first"
elif [ "$quiet" = 1 ]; then
  printf 'rs determinism: %d programs, %s, repeat=%d, rayon1=%d, copytree=%d, diffs=%d, leaks=%d\n' \
    "$programs" "$([ "$ok" = 1 ] && echo ok || echo FAILED)" \
    "$(awk '$1=="repeat" {print $2}' "$base/diffcounts")" \
    "$(awk '$1=="rayon1" {print $2}' "$base/diffcounts")" \
    "$(awk '$1=="copytree" {print $2}' "$base/diffcounts")" \
    "$diff_total" "$leak_n"
else
  ab=$(awk '$1=="repeat" {print $2}' "$base/diffcounts")
  ac=$(awk '$1=="rayon1" {print $2}' "$base/diffcounts")
  ad=$(awk '$1=="copytree" {print $2}' "$base/diffcounts")
  printf 'rs determinism: %d programs; A==B %s, A==C %s, A==D %s; %d leaked path(s)\n' \
    "$programs" \
    "$([ "${ab:-0}" = 0 ] && echo ok || echo DIFF)" \
    "$([ "${ac:-0}" = 0 ] && echo ok || echo DIFF)" \
    "$([ "${ad:-0}" = 0 ] && echo ok || echo DIFF)" \
    "$leak_n"
  if [ "$leak_n" != 0 ]; then
    echo "rs determinism: the emitted text contains an input/temp path (first: $leak_first)"
    command grep -l -F -e "$EX" -e "$base" "$base"/A/*.rs 2>/dev/null | head -n 5
  fi
  if [ "$keep" = 1 ]; then
    echo "rs determinism: render trees kept in $base"
  fi
fi

[ "$ok" = 1 ]
