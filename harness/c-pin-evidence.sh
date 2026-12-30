#!/usr/bin/env bash
# c-pin-evidence.sh — check the evidence ledger for the six wired c_* models.
#
# Those models map most pins to no test, and a bare `UNMIRRORED` does not say
# what could catch the model if it were wrong. proofs/verus/c-pin-evidence.tsv
# says it per row: EXERCISED by a named oracle case, FUNCTION (a shipped Rust
# function computes or emits it), or NOTE (not a law about the transform).
#
# This checks the ledger mechanically, so neither half can rot alone:
#   - every UNMIRRORED pin in the six manifests has exactly one row;
#   - every row names a pin that is still UNMIRRORED;
#   - EXERCISED names a case that `c-emit-oracle.sh --list` really has;
#   - FUNCTION names a `fn` that exists in the named file;
#   - NOTE has a reason of at least 20 characters (not a placeholder).
#
# Usage: harness/c-pin-evidence.sh [--quiet]
# Exit: 0 all rows check out; 1 any gap; 2 the oracle or a manifest is missing.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PV="$ROOT/sh2perl/proofs/verus"
LEDGER="$PV/c-pin-evidence.tsv"
QUIET=0
[ "${1:-}" = "--quiet" ] && QUIET=1

MODELS="c_unset_scalar c_write_arm c_vbuf c_str_lit c_str_helpers c_width_store"

[ -f "$LEDGER" ] || { echo "c-pin-evidence: no ledger at ${LEDGER#$ROOT/}" >&2; exit 2; }

cases=$(mktemp); missing=0
"$ROOT/harness/c-emit-oracle.sh" --list | awk '{print $1}' | LC_ALL=C sort -u > "$cases" || { echo "c-pin-evidence: c-emit-oracle.sh --list failed" >&2; exit 2; }

unmirrored=$(mktemp)
for m in $MODELS; do
  f="$PV/${m}_sync.txt"
  [ -f "$f" ] || { echo "c-pin-evidence: no manifest ${f#$ROOT/}" >&2; exit 2; }
  command grep -E '^pin .*UNMIRRORED' "$f" | sed -E "s/^pin ([^ ]+) .*/\1/" | sed "s/^/$m\t/" >> "$unmirrored"
done
LC_ALL=C sort -o "$unmirrored" "$unmirrored"

rows=$(mktemp)
command grep -v '^#' "$LEDGER" | awk -F'\t' 'NF>=4 && $1!="" {print $1"\t"$2}' | LC_ALL=C sort > "$rows"

checked=0
# 1. Every UNMIRRORED pin has a row, and no row is stale.
while IFS=$'\t' read -r model pin; do
  [ -n "$pin" ] || continue
  checked=$((checked + 1))
  if ! command grep -qxF "$model	$pin" "$rows"; then
    echo "GAP   $model :: $pin — UNMIRRORED with no row in c-pin-evidence.tsv" >&2
    missing=$((missing + 1))
  fi
done < "$unmirrored"
while IFS=$'\t' read -r model pin; do
  [ -n "$pin" ] || continue
  if ! command grep -qxF "$model	$pin" "$unmirrored"; then
    echo "STALE $model :: $pin — row present but the pin is no longer UNMIRRORED" >&2
    missing=$((missing + 1))
  fi
done < "$rows"

# 2. Each row's evidence must exist.
while IFS=$'\t' read -r model pin verdict evidence; do
  [ -n "${verdict:-}" ] || continue
  case "$verdict" in
    EXERCISED)
      if ! command grep -qxF "$evidence" "$cases"; then
        echo "BAD   $model :: $pin — no oracle case named '$evidence' (--list)" >&2
        missing=$((missing + 1))
      fi ;;
    FUNCTION)
      fname=${evidence%% *}; fpath=${evidence#* }
      [ "$fpath" = "$evidence" ] && fpath=""
      if [ -z "$fpath" ] || [ ! -f "$ROOT/$fpath" ]; then
        echo "BAD   $model :: $pin — FUNCTION evidence names no existing file ('$evidence')" >&2
        missing=$((missing + 1))
      elif ! command grep -qE "^[[:space:]]*(pub )?fn ${fname}\\b" "$ROOT/$fpath"; then
        echo "BAD   $model :: $pin — no 'fn $fname' in $fpath" >&2
        missing=$((missing + 1))
      fi ;;
    NOTE)
      if [ "${#evidence}" -lt 20 ]; then
        echo "BAD   $model :: $pin — NOTE has no real reason ('$evidence')" >&2
        missing=$((missing + 1))
      fi ;;
    *)
      echo "BAD   $model :: $pin — unknown verdict '$verdict' (want EXERCISED | FUNCTION | NOTE)" >&2
      missing=$((missing + 1)) ;;
  esac
done < <(command grep -v '^#' "$LEDGER")

exercised=$(command grep -c $'\tEXERCISED\t' "$LEDGER" || true)
functioned=$(command grep -c $'\tFUNCTION\t' "$LEDGER" || true)
noted=$(command grep -c $'\tNOTE\t' "$LEDGER" || true)
rm -f "$cases" "$unmirrored" "$rows"

if [ "$missing" -ne 0 ]; then
  echo "c-pin-evidence: $missing problem(s) — ledger does not match the manifests" >&2
  exit 1
fi
[ "$QUIET" -eq 1 ] || echo "c-pin-evidence: ${checked} UNMIRRORED pin(s) — ${exercised} exercised, ${functioned} function-backed, ${noted} note-only; all rows check out"
exit 0
