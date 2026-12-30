#!/usr/bin/env bash
# sh2-filc-corpus — end-to-end Fil-C gate for the shell -> C path.
#
# The existing harness/corpus-c.sh --fil-c covers the C-source corpus. This
# gate covers SHELL inputs: each script under harness/filc/sh2-shell/ is run
# with bash (oracle), rendered by the CLI with `--target c --fil-c`, compiled
# with filcc, run, and compared with the bash stdout and exit status.
#
# A cell fails when the render fails, filcc fails, the binary traps or exits
# with a different status, or stdout differs from bash.
#
# Usage:
#   harness/filc/sh2-filc-corpus.sh [--verbose] [--keep] [file-or-dir]
#
# Environment:
#   CLI        transpiler CLI (default: <root>/otranspilerl/target/debug/otranspilerl-cli)
#   FILCC      Fil-C compiler (default: filcc from PATH, else the Fil-C 0.687 path)
#   TMO        per-step timeout in seconds (default: 120)
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CLI="${CLI:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}"
FILCC="${FILCC:-}"
if [ -z "$FILCC" ]; then
  if command -v filcc >/dev/null 2>&1; then
    FILCC=filcc
  elif [ -x /home/john/filc-0.687-linux-x86_64/build/bin/filcc ]; then
    FILCC=/home/john/filc-0.687-linux-x86_64/build/bin/filcc
  else
    echo "sh2-filc-corpus: filcc not found (set FILCC)" >&2
    exit 4
  fi
fi
TMO="${TMO:-120}"
VERBOSE=0
KEEP=0
TARGET=""
while [ $# -gt 0 ]; do
  case "$1" in
    --verbose|-v) VERBOSE=1 ;;
    --keep) KEEP=1 ;;
    -h|--help)
      sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    -*) echo "sh2-filc-corpus: unknown option: $1" >&2; exit 2 ;;
    *) TARGET="$1" ;;
  esac
  shift
done

[ -x "$CLI" ] || { echo "sh2-filc-corpus: CLI not executable: $CLI" >&2; exit 4; }
command -v "$FILCC" >/dev/null 2>&1 || [ -x "$FILCC" ] || {
  echo "sh2-filc-corpus: Fil-C compiler not executable: $FILCC" >&2
  exit 4
}

if [ -n "$TARGET" ] && [ -d "$TARGET" ]; then
  DIR="$TARGET"
elif [ -n "$TARGET" ]; then
  DIR=""
else
  DIR="$ROOT/harness/filc/sh2-shell"
fi

tmp="$(mktemp -d "${TMPDIR:-/tmp}/sh2-filc-corpus.XXXXXX")"
cleanup() {
  if [ "$KEEP" = 1 ]; then
    echo "sh2-filc-corpus: work directory: $tmp"
  else
    rm -rf -- "$tmp"
  fi
}
trap cleanup EXIT

files=()
if [ -n "$DIR" ]; then
  for f in "$DIR"/*.sh; do
    [ -e "$f" ] || continue
    files+=("$f")
  done
else
  files=("$TARGET")
fi
if [ -z "${files[*]:-}" ]; then
  echo "sh2-filc-corpus: no shell scripts found" >&2
  exit 4
fi

total=0; passes=0; fails=0
declare -a FAILCELLS

for f in "${files[@]}"; do
  bn="$(basename "$f")"
  total=$((total + 1))
  od="$tmp/${bn%.sh}"
  mkdir -p "$od"

  # Oracle: bash stdout and exit status.
  timeout "$TMO" bash "$f" > "$od/bash.out" 2> "$od/bash.err" </dev/null
  brc=$?

  # Render with the C backend's Fil-C mode.
  if ! OTRANSPILER_ROOT="$ROOT" timeout "$TMO" "$CLI" --target c --fil-c "$f" "$od/prog.c" \
      > "$od/render.out" 2> "$od/render.err"; then
    echo "$bn: RENDER-FAIL"
    fails=$((fails + 1)); FAILCELLS+=("$bn:render")
    [ "$VERBOSE" = 1 ] && head -3 "$od/render.err" | sed 's/^/    /'
    continue
  fi

  # Compile with Fil-C.
  if ! timeout $((TMO * 3)) "$FILCC" -O0 -w -o "$od/progbin" "$od/prog.c" \
      > "$od/build.out" 2> "$od/build.err"; then
    echo "$bn: COMPILE-FAIL"
    fails=$((fails + 1)); FAILCELLS+=("$bn:compile")
    [ "$VERBOSE" = 1 ] && head -6 "$od/build.err" | sed 's/^/    /'
    continue
  fi

  # Run.
  timeout "$TMO" "$od/progbin" > "$od/filc.out" 2> "$od/filc.err" </dev/null
  rc=$?

  reason=""
  if [ "$rc" -ge 128 ]; then
    reason="trap/exit $rc"
  elif [ "$rc" -ne "$brc" ]; then
    reason="exit $rc != bash $brc"
  elif ! diff -q "$od/bash.out" "$od/filc.out" >/dev/null 2>&1; then
    reason="stdout diff"
  fi

  if [ -z "$reason" ]; then
    echo "$bn: OK"
    passes=$((passes + 1))
  else
    echo "$bn: FAIL ($reason)"
    fails=$((fails + 1)); FAILCELLS+=("$bn:$reason")
    if [ "$VERBOSE" = 1 ]; then
      echo "    --- bash stdout"; sed 's/^/    /' "$od/bash.out"
      echo "    --- filc stdout"; sed 's/^/    /' "$od/filc.out"
      echo "    --- filc stderr"; head -10 "$od/filc.err" | sed 's/^/    /'
      echo "    --- bash stderr"; head -5 "$od/bash.err" | sed 's/^/    /'
    fi
  fi
done

echo "--- sh2-filc-corpus: $total scripts, $passes pass / $fails fail ---"
if [ -n "${FAILCELLS[*]:-}" ]; then
  printf 'RED CELLS:\n'
  printf '  %s\n' "${FAILCELLS[@]}"
fi
[ "$fails" -eq 0 ]
