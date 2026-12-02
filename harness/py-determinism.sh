#!/bin/bash
# harness/py-determinism.sh — the `--target py` render is a pure function of
# the source, checked.
#
# Every byte-level comparison in this tree (a per-round render delta, the
# idiom census' counters, `fail-py`'s stdout compare) silently assumes the
# emitted python is stable: same input, same bytes, same thread count.
# A hash-map iteration order leaking into the renderer would move a census
# counter between two runs of the SAME binary and send the next worker
# chasing a phantom regression.
#
#   ./harness/py-determinism.sh            run the three trials
#   ./harness/py-determinism.sh --quiet    one line
#   ./harness/py-determinism.sh <prefix>   only examples whose name starts
#   ./harness/py-determinism.sh --keep     leave the trees in /tmp
#
# Three trials, compared with cmp:
#   A  default threads
#   B  default threads, second run      (A != B: repeat-dependent output)
#   C  RAYON_NUM_THREADS=1              (A != C: thread-count dependence)
# The core has no rayon dependency today; the trial makes the day it gains
# one a red check instead of a nondeterministic census.
#
# Exit 0 = all three identical; 1 = a divergence (the differing examples are
# listed); 2 = setup problem (missing CLI).
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI="${OTRANSPILERL_BIN:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}"
EX="$ROOT/sh2perl/examples"
[ -x "$CLI" ] || { echo "py-determinism: CLI missing: $CLI" >&2; exit 2; }

quiet=0; keep=0; prefix=""
for a in "$@"; do
  case "$a" in
    --quiet) quiet=1 ;;
    --keep) keep=1 ;;
    -*) echo "py-determinism: unknown argument $a" >&2; exit 2 ;;
    *) prefix="$a" ;;
  esac
done

work=$(mktemp -d) || exit 1
[ "$keep" = 1 ] || trap 'rm -rf "$work"' EXIT
for t in A B C; do mkdir -p "$work/$t"; done

render() { # render <dir>
  local out="$1"
  for f in "$EX"/"$prefix"*.sh; do
    [ -f "$f" ] || continue
    bash -n "$f" 2>/dev/null || continue
    "$CLI" --target py "$f" > "$out/$(basename "$f" .sh).py" 2>/dev/null
  done
}

render "$work/A"
render "$work/B"
( export RAYON_NUM_THREADS=1; render "$work/C" )

a_b=0; a_c=0; checked=0
for f in "$work/A"/*.py; do
  [ -f "$f" ] || continue
  n=$(basename "$f")
  checked=$((checked + 1))
  cmp -s "$work/A/$n" "$work/B/$n" 2>/dev/null || { a_b=$((a_b + 1)); [ "$quiet" = 0 ] && echo "A!=B $n"; }
  cmp -s "$work/A/$n" "$work/C/$n" 2>/dev/null || { a_c=$((a_c + 1)); [ "$quiet" = 0 ] && echo "A!=C $n"; }
done

if [ "$quiet" = 1 ]; then
  echo "py determinism: $checked programs, A!=B $a_b, A!=C $a_c"
else
  echo "programs: $checked"
  echo "A!=B (repeat run)      : $a_b"
  echo "A!=C (single-threaded) : $a_c"
  [ "$keep" = 1 ] && echo "trees kept in $work"
fi
[ $((a_b + a_c)) -eq 0 ] || exit 1
exit 0
