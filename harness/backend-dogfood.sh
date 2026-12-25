#!/bin/bash
# backend-dogfood.sh — dogfood the transpiler's own backend renderers
# (sh2perl/src/*_backend.rs) through the JS/ESTree target.
#
# Pipeline per file:
#   rust-frontend --shir  -> A1 shIR
#   otranspilerl --source-lang shir --target estree -> ESTree JSON
#   node estree-runner.mjs -> run
#
# Reports pass counts (a pass needs lower + render + node run unless
# --no-run) + first-blocker histogram, mirroring
# harness/rust-dogfood.sh.
#
# Reproducibility: the *_backend.rs sources are snapshotted by content
# hash (like rust-dogfood.sh), so a live edit mid-run cannot change the
# measured bytes, and an identical source set reuses the cached
# snapshot.
#
# Usage:
#   harness/backend-dogfood.sh                 # score + histogram
#   harness/backend-dogfood.sh --quiet        # score only
#   harness/backend-dogfood.sh --json         # machine-readable
#   harness/backend-dogfood.sh --list         # per-file PASS/REFUSE + first blocker
#   harness/backend-dogfood.sh --min N       # regression guard
#   harness/backend-dogfood.sh --no-run       # skip the node run (default: node run included)
set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)
FE=${FE:-$ROOT/sh2perl/frontends/rust-frontend/target/release/rust-frontend}
[ -x "$FE" ] || FE=$ROOT/sh2perl/frontends/rust-frontend/target/debug/rust-frontend
CLI=${CLI:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}
RUNNER=${RUNNER:-$ROOT/harness/estree-runner.mjs}
export RUNNER FE CLI
SRCDIR=${SRCDIR:-$ROOT/sh2perl/src}
TMO=${TMO:-300}
PAR=${PAR:-4}
MODE=full
MIN=0
RUN_JS=1
while [ $# -gt 0 ]; do
  case "$1" in
    --quiet) MODE=quiet; shift;;
    --json) MODE=json; shift;;
    --list) MODE=list; shift;;
    --min) MIN=$2; shift 2;;
    --min=*) MIN=${1#--min=}; shift;;
    --run) RUN_JS=1; shift;;   # deprecated no-op: node run is the default
    --no-run) RUN_JS=0; shift;;
    *) echo "backend-dogfood: unknown arg $1" >&2; exit 2;;
  esac
done

[ -x "$FE" ] || { echo "backend-dogfood: no rust-frontend at $FE" >&2; exit 2; }
[ -x "$CLI" ] || { echo "backend-dogfood: no otranspilerl-cli at $CLI" >&2; exit 2; }
if [ "$RUN_JS" = "1" ] && ! command -v node >/dev/null 2>&1; then
  echo "backend-dogfood: node not found (needed for the estree-runner run); use --no-run to skip" >&2
  exit 2
fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/backend-dogfood.XXXXXX") || exit 1
SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/backend-dogfood-scratch.XXXXXX") || exit 1
RES=$(mktemp -d "${TMPDIR:-/tmp}/backend-dogfood-res.XXXXXX") || exit 1
trap 'rm -rf "$WORK" "$SCRATCH" "$RES"' EXIT

# --- snapshot the *_backend.rs files by content hash ----------------------
mkdir -p "$WORK/src"
( cd "$SRCDIR" && for f in *_backend.rs; do [ -f "$f" ] && cp "$f" "$WORK/src/"; done ) || exit 1
SRC_HASH=$( cd "$WORK/src" && find . -type f -print0 | sort -z | xargs -0 -r cat | sha256sum | cut -c1-16 )
SHARED="${TMPDIR:-/tmp}/backend-dogfood-cache/$SRC_HASH"
if [ -d "$SHARED/src" ]; then
  rm -rf "$WORK/src"
  SNAP="$SHARED"
else
  mkdir -p "${SHARED%/*}"
  if mv "$WORK" "$SHARED" 2>/dev/null; then
    SNAP="$SHARED"
  else
    SNAP="$WORK"
  fi
fi
# bound the cache (one dir per source revision, /tmp is not swept for this pattern)
find "${TMPDIR:-/tmp}/backend-dogfood-cache" -mindepth 1 -maxdepth 1 -mtime +2 -exec rm -rf {} + 2>/dev/null || true

FILES=( $(cd "$SNAP/src" && ls *_backend.rs | sort) )
total=${#FILES[@]}
[ "$total" -gt 0 ] || { echo "backend-dogfood: no *_backend.rs under $SRCDIR" >&2; exit 2; }

i=0
for rel in "${FILES[@]}"; do
  i=$((i+1))
  mkdir -p "$SCRATCH/$i"
  (
    err=$(timeout "$TMO" bash -c '
      FE="$1"; CLI="$2"; f="$3"; tmp="$4"; run="$5"
      a1="$tmp/a1.json"; est="$tmp/estree.json"
      if ! "$FE" --shir "$f" --raw >"$a1" 2>"$tmp/fe.err"; then
        cat "$tmp/fe.err"; exit 1
      fi
      if ! "$CLI" --source-lang shir --target estree "$a1" >"$est" 2>"$tmp/cli.err"; then
        cat "$tmp/cli.err"; exit 2
      fi
      if [ "$run" = "1" ]; then
        if ! node "$RUNNER" "$est" --source "$f" >/dev/null 2>"$tmp/node.err"; then
          cat "$tmp/node.err"; exit 3
        fi
      fi
      echo OK
    ' _ "$FE" "$CLI" "$SNAP/src/$rel" "$SCRATCH/$i" "$RUN_JS" 2>&1)
    rc=$?
    # capture stderr-ish: err holds combined output; classify
    printf '%s\n%s\n' "$rc" "$err" > "$RES/$i"
    printf '[%d/%d] %s rc=%s\n' "$i" "$total" "$rel" "$rc" >&2
  ) &
  while [ "$(jobs -rp | wc -l)" -ge "$PAR" ]; do
    wait -n 2>/dev/null || sleep 0.1
  done
done
wait

pass=0; refuse=0; crash=0
declare -A HIST=()
LIST=()
i=0
for rel in "${FILES[@]}"; do
  i=$((i+1))
  rc=$(head -n1 "$RES/$i")
  err=$(tail -n +2 "$RES/$i")
  if [ "$rc" -eq 0 ]; then
    pass=$((pass+1))
    LIST+=("PASS	$rel	")
    continue
  fi
  if [ "$rc" -eq 124 ]; then
    crash=$((crash+1))
    key="TIMEOUT (>${TMO}s)"
  else
    refuse=$((refuse+1))
    key=$(printf '%s\n' "$err" | grep -o 'unsupported Rust: .*' | head -1 | sed 's/ (line [0-9]*)$//; s/ (line [0-9]*//; s/`[^`]*`/`X`/g')
    if [ -z "$key" ]; then
      # maybe estree render error
      key=$(printf '%s\n' "$err" | command grep -i -m1 -E "error|fail|panic" | head -c 120)
    fi
    [ -n "$key" ] || key="(no diagnostic)"
  fi
  HIST["$key"]=$(( ${HIST["$key"]:-0} + 1 ))
  LIST+=("REFUSE	$rel	$key")
done

pct=$(awk -v p="$pass" -v t="$total" 'BEGIN{printf "%.1f", (t?100*p/t:0)}')

case "$MODE" in
  json) printf '{"total":%d,"pass":%d,"refuse":%d,"crash":%d,"pct":"%s","src_hash":"%s"}\n' "$total" "$pass" "$refuse" "$crash" "$pct" "$SRC_HASH" ;;
  list) printf '%s\n' "${LIST[@]}" ;;
  quiet) printf 'backend-dogfood %d/%d (%s%%) src=%s\n' "$pass" "$total" "$pct" "$SRC_HASH" ;;
  full)
    echo "backend (transpiler's *_backend.rs) dogfooding into JS/ESTree"
    echo "  source:      $SRCDIR (*_backend.rs)"
    echo "  source hash: $SRC_HASH  ($total files)"
    echo "  PASS (lowered+rendered+run): $pass / $total  ($pct%)"
    echo "  refused:     $refuse"
    [ "$crash" -gt 0 ] && echo "  TIMEOUT:     $crash"
    echo
    echo "  first-blocker histogram:"
    for k in "${!HIST[@]}"; do printf '%d\t%s\n' "${HIST[$k]}" "$k"; done | sort -rn | awk -F'\t' '{printf "  %3d  %s\n", $1, $2}'
    ;;
esac

if [ "$pass" -lt "$MIN" ]; then
  echo "backend-dogfood: REGRESSION — rendered $pass < required $MIN" >&2
  exit 1
fi
