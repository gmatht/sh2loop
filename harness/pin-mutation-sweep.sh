#!/usr/bin/env bash
# pin-mutation-sweep.sh — apply each committed guard break, demand its test go
# red, and restore the file.
#
# The committed list is harness/pin-mutations.tsv: one row per (guard, patch,
# expected failing test). A test that stays GREEN under the break is VACUOUS:
# it does not observe the law it names. A patch that does not compile is
# BROKEN: the row proves nothing.
#
# Every row restores its file from a private copy, and the script refuses to
# leave the tree changed: after each row the file is compared byte for byte
# with the original. Nothing is committed, no `.bak` stays behind, and a
# signal trap restores the file in flight.
#
# Usage:
#   harness/pin-mutation-sweep.sh                 # all rows
#   harness/pin-mutation-sweep.sh --only NAME     # one row (repeatable)
#   harness/pin-mutation-sweep.sh --dry-run       # check patterns, no cargo
#   harness/pin-mutation-sweep.sh --list          # print the rows
#
# Exit: 0 every row red (good), 1 a row stayed green / broke / did not match,
#       2 the inputs or the crate are not usable (e.g. the library does not
#       compile right now — a foreign edit; re-run when it is green).
#
# The library is built once before the sweep. That pre-check exists so a
# concurrent edit shows up as exit 2 ("the crate is broken") instead of
# marking every row BROKEN.
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LIST="${PIN_MUTATIONS:-$ROOT/harness/pin-mutations.tsv}"
SUB="$ROOT/sh2perl"
ONLY=()
DRY=0
WANT_LIST=0

while [ $# -gt 0 ]; do
  case "$1" in
    --only) ONLY+=("$2"); shift 2 ;;
    --dry-run) DRY=1; shift ;;
    --list) WANT_LIST=1; shift ;;
    -h|--help) sed -n '2,/^set -u/p' "$0" | grep '^#' | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "pin-mutation-sweep: unknown argument: $1" >&2; exit 2 ;;
  esac
done

[ -f "$LIST" ] || { echo "pin-mutation-sweep: no list at $LIST" >&2; exit 2; }
[ -d "$SUB" ] || { echo "pin-mutation-sweep: no crate at $SUB" >&2; exit 2; }

# Read the list into three parallel arrays: name, file, old, new, test.
names=(); files=(); olds=(); news=(); tests=()
while IFS=$'\t' read -r name file old new test; do
  case "$name" in ''|\#*) continue ;; esac
  if [ -z "${test:-}" ]; then
    echo "pin-mutation-sweep: row '$name' has fewer than 5 tab-separated fields" >&2
    exit 2
  fi
  names+=("$name"); files+=("$file"); olds+=("$old"); news+=("$new"); tests+=("$test")
done < "$LIST"

if [ "${#names[@]}" -eq 0 ]; then
  echo "pin-mutation-sweep: $LIST has no rows" >&2; exit 2
fi
if [ "$WANT_LIST" = "1" ]; then
  for i in "${!names[@]}"; do
    printf '%s\t%s\t%s\n' "${names[$i]}" "${files[$i]}" "${tests[$i]}"
  done
  exit 0
fi

selected() {
  [ "${#ONLY[@]}" -eq 0 ] && return 0
  local o
  for o in "${ONLY[@]}"; do [ "$o" = "$1" ] && return 0; done
  return 1
}

# ---- pass 1: patterns (cheap, no build) -------------------------------------
bad=0
for i in "${!names[@]}"; do
  selected "${names[$i]}" || continue
  f="$SUB/${files[$i]}"
  if [ ! -f "$f" ]; then
    echo "PATTERN ${names[$i]}: no such file: ${files[$i]}"; bad=1; continue
  fi
  n=$(python3 - "$f" "${olds[$i]}" <<'PY'
import sys
path, needle = sys.argv[1], sys.argv[2]
print(open(path).read().count(needle))
PY
)
  if [ "$n" != "1" ]; then
    echo "PATTERN ${names[$i]}: guard text occurs $n time(s), need exactly 1"
    bad=1
  fi
done
if [ "$DRY" = "1" ]; then
  echo "pin-mutation-sweep: --dry-run, ${#names[@]} row(s) in the list, patterns $([ "$bad" = "0" ] && echo clean || echo BAD)"
  exit "$bad"
fi

# ---- pass 2: the crate must compile before the sweep ------------------------
echo "pin-mutation-sweep: building the library once"
if ! ( cd "$SUB" && cargo build --lib >/tmp/pin-mutation-sweep.build.log 2>&1 ); then
  echo "pin-mutation-sweep: the library does not compile — nothing to sweep" >&2
  tail -5 /tmp/pin-mutation-sweep.build.log >&2
  exit 2
fi

# ---- pass 3: mutate, test, restore -----------------------------------------
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
active_file=""
restore_active() {
  if [ -n "$active_file" ]; then
    cp "$tmpdir/backup" "$active_file" 2>/dev/null || true
    active_file=""
  fi
}
trap 'restore_active; rm -rf "$tmpdir"; exit 130' INT TERM HUP

ok=0; vacuous=(); broken=(); patched=0
for i in "${!names[@]}"; do
  name="${names[$i]}"
  selected "$name" || continue
  f="$SUB/${files[$i]}"
  orig="$tmpdir/orig.$i"
  cp "$f" "$orig"
  cp "$f" "$tmpdir/backup"
  active_file="$f"

  python3 - "$f" "${olds[$i]}" "${news[$i]}" <<'PY' || { echo "PATCH $name: failed"; active_file=""; bad=1; continue; }
import sys
path, old, new = sys.argv[1], sys.argv[2], sys.argv[3]
src = open(path).read()
assert src.count(old) == 1, "guard text is not unique"
open(path, "w").write(src.replace(old, new, 1))
PY

  log="$tmpdir/log.$i"
  ( cd "$SUB" && cargo test --lib --quiet -- --exact "${tests[$i]}" ) >"$log" 2>&1
  rc=$?

  # Always restore before judging, so a slow judgement cannot leave a mutation.
  cp "$orig" "$f"
  active_file=""
  if ! cmp -s "$orig" "$f"; then
    echo "RESTORE $name: file differs from the original after restore — STOP" >&2
    exit 1
  fi
  patched=$((patched+1))

  if [ "$rc" -eq 0 ]; then
    echo "VACUOUS $name — ${tests[$i]} stayed green under: ${news[$i]}"
    vacuous+=("$name")
  elif grep -q '^error\[' "$log" || grep -q '^error: could not compile' "$log"; then
    echo "BROKEN  $name — patch does not compile: ${news[$i]}"
    tail -3 "$log" | sed 's/^/        /'
    broken+=("$name")
  elif grep -q 'test result: FAILED' "$log" || grep -q 'FAILED' "$log"; then
    echo "OK      $name — ${tests[$i]} went red"
    ok=$((ok+1))
  else
    echo "BROKEN  $name — no test verdict in the log (filter matched nothing?)"
    tail -3 "$log" | sed 's/^/        /'
    broken+=("$name")
  fi
done

echo "pin-mutation-sweep: $patched row(s) patched — $ok red, ${#vacuous[@]} vacuous, ${#broken[@]} broken"
if [ "${#vacuous[@]}" -gt 0 ]; then
  echo "  vacuous: ${vacuous[*]}"
fi
if [ "${#broken[@]}" -gt 0 ]; then
  echo "  broken:  ${broken[*]}"
fi
[ "$bad" = "0" ] && [ "${#vacuous[@]}" -eq 0 ] && [ "${#broken[@]}" -eq 0 ]
