#!/usr/bin/env bash
# model-oracle.sh — diff a MODEL's executable twin against the live transform.
#
# Every proof's scope note says the same thing: "the model is a hand-written
# copy; a source change the pins miss is invisible to it". This harness attacks
# that caveat directly. It compiles the model's twin as a standalone program
# (transcribed from the Verus model, NOT from the source), generates a
# deterministic corpus, and compares the twin with the live source function.
# The pins are examples; this is the same law over many inputs.
#
# Covered modes of proofs/verus/shir_native_quoting.rs, and the live function:
#   perl     -> perl_quote (body)          tr     -> tr_set_escape
#   bre      -> regex_escape_literal       capture-> decode_capture_escapes
#   echo     -> decode_echo_escapes
#
#   harness/model-oracle.sh                 # all modes, 2000 cases
#   harness/model-oracle.sh --cases 5000    # more cases
#   harness/model-oracle.sh --mode perl     # one mode
#   harness/model-oracle.sh --quiet         # one summary line
#   harness/model-oracle.sh --selftest      # a wrong twin per mode must be caught
#   harness/model-oracle.sh --mutate-real   # a live-source change per mode must be
#                                           # caught, then restored byte-identically
#
# Exit: 0 every covered mode agrees, every escape class appears, every control
#       behaved; 1 otherwise.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ORACLE="$ROOT/harness/model-oracle"
TWIN_SRC="$ORACLE/quoting_twin.rs"
SRC="$ROOT/sh2perl/src/transforms/shir_native_stmt.rs"
TEST="transforms::shir_native_stmt::shir_native_oracle::model_oracle_quoting_mode"
ALL_MODES=(perl tr capture echo bre)

mode=run
cases=2000
quiet=0
want=""
while [ $# -gt 0 ]; do
  case "${1:-}" in
    --cases) cases="${2:-}"; shift 2 ;;
    --mode) want="${2:-}"; shift 2 ;;
    --selftest) mode=selftest; shift ;;
    --mutate-real) mode=mutate; shift ;;
    --quiet) quiet=1; shift ;;
    -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
    *) echo "usage: ${0##*/} [--cases N] [--mode M] [--quiet] [--selftest|--mutate-real]" >&2; exit 2 ;;
  esac
done

modes=("${ALL_MODES[@]}")
if [ -n "$want" ]; then
  found=0
  for m in "${ALL_MODES[@]}"; do [ "$m" = "$want" ] && found=1; done
  if [ "$found" -ne 1 ]; then
    echo "model-oracle: unknown mode '$want' (know: ${ALL_MODES[*]})" >&2
    exit 2
  fi
  modes=("$want")
fi

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT

say() { [ "$quiet" -eq 1 ] || echo "$@"; }

build_twin() { # <src.rs> <out-bin>
  rustc --edition 2021 -O --crate-name quoting_twin -o "$2" "$1" 2>"$tmp/rustc.log" || {
    echo "model-oracle: twin build failed:" >&2
    cat "$tmp/rustc.log" >&2
    return 1
  }
}

gen_corpus() {
  python3 "$ORACLE/oracle.py" gen --cases "$cases" --out "$tmp/corpus.hex" >/dev/null || return 1
  python3 "$ORACLE/oracle.py" coverage --corpus "$tmp/corpus.hex" \
    $(printf -- '--mode %s ' "${modes[@]}") || return 1
}

run_real() { # <mode>
  ( cd "$ROOT/sh2perl" &&
    MODEL_ORACLE_CORPUS="$tmp/corpus.hex" MODEL_ORACLE_MODE="$1" \
    MODEL_ORACLE_OUT="$tmp/real.$1.hex" \
      cargo test --lib --quiet "$TEST" -- --exact )
}

twin_run() { # <bin> <mode> [--selfcheck]
  A=( "$@" )
  "$1" --mode "$2" ${3:-} < "$tmp/corpus.hex" > "$tmp/twin.$2.hex"
}

compare() { # <mode>
  local extra=()
  [ "$quiet" -eq 1 ] && extra=(--quiet)
  python3 "$ORACLE/oracle.py" compare --corpus "$tmp/corpus.hex" \
    --twin "$tmp/twin.$1.hex" --real "$tmp/real.$1.hex" "${extra[@]}"
}

prepare() { # <twin-src> <twin-bin>
  build_twin "$1" "$2" || return 1
  gen_corpus || return 1
  for m in "${modes[@]}"; do
    if ! "$2" --mode "$m" --selfcheck < "$tmp/corpus.hex" > "$tmp/twin.$m.hex"; then
      echo "model-oracle: MODEL FAILURE in mode $m — the corpus breaks the model's law" >&2
      return 1
    fi
    run_real "$m" >"$tmp/cargo.$m.log" 2>&1 || {
      echo "model-oracle: the live-side test failed for mode $m:" >&2
      tail -20 "$tmp/cargo.$m.log" >&2
      return 1
    }
  done
  return 0
}

case "$mode" in
  run)
    prepare "$TWIN_SRC" "$tmp/twin" || exit 1
    bad=0
    for m in "${modes[@]}"; do
      compare "$m" || bad=1
    done
    [ "$bad" -eq 0 ] || exit 1
    say "model-oracle: live functions: perl=perl_quote(body) tr=tr_set_escape capture=decode_capture_escapes echo=decode_echo_escapes bre=regex_escape_literal"
    say "model-oracle: twin == live source for: ${modes[*]} ($cases cases each); no mode of the quoting model is skipped"
    ;;
  selftest)
    build_twin "$TWIN_SRC" "$tmp/twin" || exit 1
    gen_corpus || exit 1
    for m in "${modes[@]}"; do
      python3 "$ORACLE/oracle.py" mutate-twin --mode "$m" --in "$TWIN_SRC" --out "$tmp/bad.$m.rs" || exit 1
      build_twin "$tmp/bad.$m.rs" "$tmp/bad.$m" || exit 1
      "$tmp/bad.$m" --mode "$m" < "$tmp/corpus.hex" > "$tmp/twin.$m.hex" || exit 1
      run_real "$m" >"$tmp/cargo.$m.log" 2>&1 || { tail -20 "$tmp/cargo.$m.log" >&2; exit 1; }
      if python3 "$ORACLE/oracle.py" compare --corpus "$tmp/corpus.hex" \
           --twin "$tmp/twin.$m.hex" --real "$tmp/real.$m.hex" >"$tmp/cmp.$m.log" 2>&1; then
        echo "model-oracle: SELFTEST FAILED — the perturbed $m twin compared equal" >&2
        exit 1
      fi
      say "model-oracle: selftest ok — perturbed $m twin caught ($(tail -1 "$tmp/cmp.$m.log"))"
      command grep -m1 '^MISMATCH' "$tmp/cmp.$m.log" | sed 's/^/      /' || true
    done
    # A thin corpus must NOT reach green: three plain letters miss every
    # escape class, so the coverage gate has to reject it.
    printf '61\n62\n63\n' > "$tmp/thin.hex"
    if python3 "$ORACLE/oracle.py" coverage --corpus "$tmp/thin.hex" \
         $(printf -- '--mode %s ' "${modes[@]}") >"$tmp/thin.log" 2>&1; then
      echo "model-oracle: SELFTEST FAILED — a thin corpus was accepted" >&2
      exit 1
    fi
    say "model-oracle: selftest ok — a thin corpus was rejected ($(command grep -c MISSING "$tmp/thin.log") mode(s) missing classes)"
    ;;
  mutate)
    cp "$SRC" "$tmp/orig.rs" || exit 1
    before=$(sha256sum "$SRC" | awk '{print $1}')
    build_twin "$TWIN_SRC" "$tmp/twin" || exit 1
    gen_corpus || exit 1
    rc=0
    for m in "${modes[@]}"; do
      python3 "$ORACLE/oracle.py" mutate-real --mode "$m" --in "$tmp/orig.rs" --out "$tmp/mut.rs" || { rc=1; break; }
      cp "$tmp/mut.rs" "$SRC"
      "$tmp/twin" --mode "$m" < "$tmp/corpus.hex" > "$tmp/twin.$m.hex" || { rc=1; cp "$tmp/orig.rs" "$SRC"; break; }
      run_real "$m" >"$tmp/cargo.$m.log" 2>&1 || { rc=1; cp "$tmp/orig.rs" "$SRC"; tail -20 "$tmp/cargo.$m.log" >&2; break; }
      if python3 "$ORACLE/oracle.py" compare --corpus "$tmp/corpus.hex" \
           --twin "$tmp/twin.$m.hex" --real "$tmp/real.$m.hex" >"$tmp/cmp.$m.log" 2>&1; then
        echo "model-oracle: MUTATE-REAL FAILED — the mutated $m source compared equal" >&2
        rc=1
      else
        say "model-oracle: mutate-real ok — $m caught ($(tail -1 "$tmp/cmp.$m.log"))"
        command grep -m1 '^MISMATCH' "$tmp/cmp.$m.log" | sed 's/^/      /' || true
      fi
      cp "$tmp/orig.rs" "$SRC"
      after=$(sha256sum "$SRC" | awk '{print $1}')
      if [ "$before" != "$after" ]; then
        echo "model-oracle: RESTORE FAILED — $SRC differs from the original" >&2
        exit 1
      fi
      [ "$rc" -eq 0 ] || break
    done
    [ "$rc" -eq 0 ] || exit "$rc"
    say "model-oracle: source restored byte-identically ($before)"
    # green again with the restored source
    prepare "$TWIN_SRC" "$tmp/twin" || exit 1
    for m in "${modes[@]}"; do
      compare "$m" >/dev/null || exit 1
    done
    say "model-oracle: green again after restore"
    ;;
esac
