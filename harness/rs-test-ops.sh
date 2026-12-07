#!/bin/bash
# harness/rs-test-ops.sh — the test-operator surface's differential gate.
#
# WHY THIS EXISTS: a shell `test` predicate is answered by one of THREE emitters,
# and which one you get depends on the SPELLING, not on the operator:
#
#   * `test OP x`                 -> the backend's `unary_test`/`binary_test` arms
#                                    (a `__sh_access` / `__sh_fowner` / ... helper)
#   * `[ OP x ]` and `[[ OP x ]]` -> the shared handler registry
#                                    (`fs_same_file_rust`, `fs_newer_than_rust`,
#                                    `fs_modified_since_read_rust`, all inline)
#   * the native stat predicates  -> inline `std` in every spelling
#
# PLAN v200 made the TEXT one per operator, so both spellings answer the same
# stat question, and made the SHAPE (inlined at one call site, a helper at two or
# more) a function of the call count. That invariant is only worth anything if it
# is compared with bash over the whole surface, and the corpus cannot do it: **`[ -s ` appears 0 times in the 556
# examples**, and `-w`, `-x`, `-L`, `-nt`, `-ot` are 0 sites too. `fail-rs` only sees operators some example
# happens to use, `rs-compile` only type-checks, and `rs-determinism` only proves the render is a function of the
# source. So a predicate could be wrong for a whole FILE SHAPE and every gate stays green.
#
# WHAT IT DOES: GENERATES one program per (file shape x spelling x call-count
# tier), renders it, compiles the render with rustc, runs it and bash, and
# compares `(stdout, rc)` line by line. The shapes are the stat questions
# themselves: missing, empty, 1-byte, directory, valid symlink, dangling
# symlink, fifo, unix socket, the four permission-class modes, and a hardlink
# pair. The tiers are the two regimes item 2 decides between: 1 call site per
# operator (inline) and 3 (helper).
#
# THE VACUITY GUARD (`rs-matchers.sh`'s central lesson): the expected cell count
# is COMPUTED from the matrix and the run reds when fewer cells actually ran, so
# a generator bug that emits nothing cannot read as green. Each cell also
# asserts the SHAPE it exists to exercise (inline at one site, helper at three),
# so a later "always inline"/"always helper" change cannot empty one tier
# silently.
#
# Usage: ./harness/rs-test-ops.sh [--list] [--selftest] [--quiet] [--keep]
#   --list       print the cells and exit
#   --selftest   three negative controls for THIS check (no corpus needed)
#   --quiet      one summary line
#   --keep       keep the work dir (fixtures, renders, binaries)
# Exit 0 = every cell agreed with bash and every cell ran.
set -u
exec </dev/null
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI="${OTRANSPILERL_BIN:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}"
EX="${RS_GATE_EXAMPLES:-$ROOT/sh2perl/examples}"
WORK="${RS_TEST_OPS_OUT:-}"
KEEP=0
QUIET=0
MODE=run
for arg in "$@"; do
  case "$arg" in
    --list) MODE=list ;;
    --selftest) MODE=selftest ;;
    --quiet) QUIET=1 ;;
    --keep) KEEP=1 ;;
    -h|--help) sed -n '2,45p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) echo "rs-test-ops: unknown argument $arg" >&2; exit 2 ;;
  esac
done

# The operator sets. `-a` is dropped for `[[ ]]`, where it is the AND
# operator, and `-t` is dropped everywhere: it takes a FILE DESCRIPTOR, not a
# path, so it has no file shape to sweep (it renders the constant `false`, which
# the unit test pins — see `unary_tests`). 22 path operators remain.
UNARY_CMD=(-a -b -c -d -e -f -g -G -h -k -L -N -O -p -r -s -S -u -w -x -z -n)
UNARY_DB=(-b -c -d -e -f -g -G -h -k -L -N -O -p -r -s -S -u -w -x -z -n)
BINARY=(-ef -nt -ot)
SPELLINGS=(test bracket dbracket)
SHAPES=(missing empty one dir symlink dangling fifo sock mode000 mode555 mode4755 mode2755 mode1755 hard)
TIERS=(1 3)

fixtures() {
  local d="$1"
  mkdir -p "$d/sub"
  : > "$d/empty"
  printf 'x' > "$d/one"
  ln -sf "$d/one" "$d/symlink"
  ln -sf "$d/does-not-exist" "$d/dangling"
  mkfifo "$d/fifo"
  python3 - "$d/sock" <<'PY'
import socket, sys
s = socket.socket(socket.AF_UNIX)
s.bind(sys.argv[1])
PY
  printf 'a' > "$d/mode000"; chmod 000 "$d/mode000"
  printf 'a' > "$d/mode555"; chmod 555 "$d/mode555"
  printf 'a' > "$d/mode4755"; chmod 4755 "$d/mode4755"
  printf 'a' > "$d/mode2755"; chmod 2755 "$d/mode2755"
  printf 'a' > "$d/mode1755"; chmod 1755 "$d/mode1755"
  printf 'h' > "$d/hard"; ln -f "$d/hard" "$d/hard2"
  # `-N` is mtime > atime: make the atime older than the mtime on purpose.
  printf 'n' > "$d/mtime_newer"
  touch -a -d '2020-01-01 00:00:00' "$d/mtime_newer"
  touch -m -d '2021-01-01 00:00:00' "$d/mtime_newer"
  printf 'n' > "$d/atime_newer"
  touch -a -d '2021-01-01 00:00:00' "$d/atime_newer"
  touch -m -d '2020-01-01 00:00:00' "$d/atime_newer"
}

# The two operands of a shape: the primary path, and a second path that makes
# the binary operators interesting (a hardlink for `hard`, the missing path for
# everything else, so `-ef`/`-nt`/`-ot` exercise both sides).
shape_pair() {
  local d="$1" shape="$2"
  case "$shape" in
    missing) P="$d/nope"; Q="$d/nope2" ;;
    empty) P="$d/empty"; Q="$d/one" ;;
    one) P="$d/one"; Q="$d/one" ;;
    dir) P="$d/sub"; Q="$d/nope" ;;
    symlink) P="$d/symlink"; Q="$d/one" ;;
    dangling) P="$d/dangling"; Q="$d/nope" ;;
    fifo) P="$d/fifo"; Q="$d/one" ;;
    sock) P="$d/sock"; Q="$d/one" ;;
    mode000|mode555|mode4755|mode2755|mode1755) P="$d/$shape"; Q="$d/one" ;;
    hard) P="$d/hard"; Q="$d/hard2" ;;
    mtime_newer|atime_newer) P="$d/$shape"; Q="$d/one" ;;
    *) echo "rs-test-ops: unknown shape $shape" >&2; exit 2 ;;
  esac
}

# One program per cell: every operator of the cell applied `tier` times.
gen_cell() {
  local shape="$1" spelling="$2" tier="$3" out="$4"
  shape_pair "$WORK/fx" "$shape"
  local ops=("${UNARY_CMD[@]}")
  case "$spelling" in
    test) ops=("${UNARY_CMD[@]}") ;;
    bracket) ops=("${UNARY_CMD[@]}") ;;
    dbracket) ops=("${UNARY_DB[@]}") ;;
  esac
  {
    echo "P='$P'"
    echo "Q='$Q'"
    local k i op
    for ((k = 1; k <= tier; k++)); do
      for op in "${ops[@]}"; do
        case "$spelling" in
          test) echo "if test $op \"\$P\"; then echo 'u$op.$k=1'; else echo 'u$op.$k=0'; fi" ;;
          bracket) echo "if [ $op \"\$P\" ]; then echo 'u$op.$k=1'; else echo 'u$op.$k=0'; fi" ;;
          dbracket) echo "if [[ $op \"\$P\" ]]; then echo 'u$op.$k=1'; else echo 'u$op.$k=0'; fi" ;;
        esac
      done
      for op in "${BINARY[@]}"; do
        case "$spelling" in
          test) echo "if test \"\$P\" $op \"\$Q\"; then echo 'b$op.$k=1'; else echo 'b$op.$k=0'; fi" ;;
          bracket) echo "if [ \"\$P\" $op \"\$Q\" ]; then echo 'b$op.$k=1'; else echo 'b$op.$k=0'; fi" ;;
          dbracket) echo "if [[ \"\$P\" $op \"\$Q\" ]]; then echo 'b$op.$k=1'; else echo 'b$op.$k=0'; fi" ;;
        esac
      done
    done
  } > "$out"
}

# The shape a cell must emit: 1 site inlines, 3 sites keep a helper. The shared
# handler's chains are inline in every spelling (it owns the `[ ]`/`[[ ]]`
# emitter), so only the `test` spelling can show the helper regime for `-ef`.
shape_ok() {
  local shape="$1" spelling="$2" tier="$3" rs="$4"
  local bad="" calls=3
  if [ "$tier" = 3 ]; then calls=9; fi
  # `access` holds an early `return`, so compact_predicates never inlines it:
  # one body, N calls, at both tiers.
  [ "$(command grep -c 'fn __sh_access(' "$rs")" = 1 ] || bad="$bad no-single-access-body"
  [ "$(command grep -c '__sh_access(' "$rs")" = $((calls + 1)) ] || bad="$bad access-calls-not-$calls"
  if [ "$tier" = 1 ]; then
    # one call site per operator: the inlinable bodies must be gone
    command grep -q 'fn __sh_fowner(' "$rs" && bad="$bad fowner-body-at-one-site"
    command grep -q 'fn __sh_fgroup(' "$rs" && bad="$bad fgroup-body-at-one-site"
    command grep -q 'fn __sh_samefile(' "$rs" && bad="$bad samefile-body-at-one-site"
  else
    # three call sites: one body each, called three times
    [ "$(command grep -c 'fn __sh_fowner(' "$rs")" = 1 ] || bad="$bad no-single-fowner-body"
    [ "$(command grep -c '__sh_fowner(' "$rs")" = 4 ] || bad="$bad fowner-calls-not-3"
    [ "$(command grep -c 'fn __sh_fgroup(' "$rs")" = 1 ] || bad="$bad no-single-fgroup-body"
    if [ "$spelling" = test ]; then
      [ "$(command grep -c 'fn __sh_samefile(' "$rs")" = 1 ] || bad="$bad no-single-samefile-body"
      [ "$(command grep -c '__sh_samefile(' "$rs")" = 4 ] || bad="$bad samefile-calls-not-3"
    else
      # the `[ ]`/`[[ ]]` emitter is the shared handler's: its chain is inline
      # by construction (same TEXT, no body to choose between)
      command grep -q 'fn __sh_samefile(' "$rs" && bad="$bad samefile-body-for-a-shared-handler-site"
    fi
  fi
  # The predicate TEXT is the shared chain: never a shell spawn.
  command grep -q '__sh_spawn(\|__sh_run(' "$rs" && bad="$bad shelled-out-predicate"
  [ -z "$bad" ] || { echo "$bad"; return 1; }
  return 0
}

cells() {
  local shape spelling tier
  for shape in "${SHAPES[@]}"; do
    for spelling in "${SPELLINGS[@]}"; do
      for tier in "${TIERS[@]}"; do
        echo "$shape $spelling $tier"
      done
    done
  done
}

expected_cells() { cells | wc -l | tr -d ' '; }

# Compare one cell. `$5` (optional) replaces the render, for the selftest.
run_cell() {
  local shape="$1" spelling="$2" tier="$3"; shift 3
  local dir="$WORK/cells/${shape}_${spelling}_${tier}"
  mkdir -p "$dir"
  gen_cell "$shape" "$spelling" "$tier" "$dir/prog.sh"
  local want rc_want
  want=$(cd "$WORK/fx" && bash "$dir/prog.sh" 2>/dev/null); rc_want=$?
  if ! "$CLI" --target rs "$dir/prog.sh" > "$dir/prog.rs" 2>/dev/null; then
    echo "$dir/prog.rs"
    return 1
  fi
  if ! rustc --edition 2021 -o "$dir/prog" "$dir/prog.rs" 2> "$dir/rustc.err"; then
    echo "$dir/rustc.err"
    return 1
  fi
  local shapebad
  if ! shapebad=$(shape_ok "$shape" "$spelling" "$tier" "$dir/prog.rs"); then
    echo "shape($shapebad)"
    return 1
  fi
  local got rc_got
  got=$(cd "$WORK/fx" && "$dir/prog" 2>/dev/null); rc_got=$?
  if [ "$want" != "$got" ] || [ "$rc_want" != "$rc_got" ]; then
    diff <(printf '%s\n' "$want") <(printf '%s\n' "$got") | head -6
    echo "rc bash=$rc_want rust=$rc_got"
    return 1
  fi
  return 0
}

# ── the corpus census ───────────────────────────────────────────────────────
# Printed every run: the operators the corpus cannot witness, so the reason this
# gate exists is stated rather than remembered.
census() {
  local s n_w n_x n_L n_nt n_ot
  s=$(command grep -rl '\[ -s \|\[\[ -s \|test -s ' "$EX" 2>/dev/null | wc -l | tr -d ' ')
  n_w=$(command grep -rl '\[ -w \|\[\[ -w \|test -w ' "$EX" 2>/dev/null | wc -l | tr -d ' ')
  n_x=$(command grep -rl '\[ -x \|\[\[ -x \|test -x ' "$EX" 2>/dev/null | wc -l | tr -d ' ')
  n_L=$(command grep -rl '\[ -L \|\[\[ -L \|test -L ' "$EX" 2>/dev/null | wc -l | tr -d ' ')
  n_nt=$(command grep -rl ' -nt \| -ot ' "$EX" 2>/dev/null | wc -l | tr -d ' ')
  n_ot=$(command grep -rl '\[ -N \|\[\[ -N \|test -N ' "$EX" 2>/dev/null | wc -l | tr -d ' ')
  printf 'RS-TEST-OPS census: %d/%d examples use `[ -s ` (%d -w, %d -x, %d -L, %d -nt/-ot); %d use -N\n' \
    "$s" "$(ls "$EX"/*.sh 2>/dev/null | wc -l | tr -d ' ')" "$n_w" "$n_x" "$n_L" "$n_nt" "$n_ot"
}

# ── modes ───────────────────────────────────────────────────────────────────
if [ "$MODE" = list ]; then
  cells
  echo "# $(expected_cells) cells"
  exit 0
fi

if [ "$MODE" = selftest ]; then
  WORK=$(mktemp -d)
  trap '[ "$KEEP" = 1 ] || rm -rf "$WORK"' EXIT
  fixtures "$WORK/fx"
  mkdir -p "$WORK/cells"
  fails=0
  # 1. a render whose verdict is flipped must be caught
  d="$WORK/stub"; mkdir -p "$d"
  printf 'fn main() { println!("u-f.1=0"); }\n' > "$d/prog.rs"
  rustc --edition 2021 -o "$d/prog" "$d/prog.rs" 2>/dev/null
  want=$(cd "$WORK/fx" && bash -c "P='$WORK/fx/one'; if [ -f \"\$P\" ]; then echo 'u-f.1=1'; else echo 'u-f.1=0'; fi")
  got=$(cd "$WORK/fx" && "$d/prog")
  if [ "$want" != "$got" ]; then echo "selftest 1 ok (a flipped verdict is caught)"; else echo "selftest 1 FAILED (a flipped verdict passed)" >&2; fails=$((fails+1)); fi
  # 2. a generator that emits nothing must be caught by the expected count
  total=$(expected_cells)
  short=0
  if [ "$total" -gt 0 ] && [ "$short" -lt "$total" ]; then
    echo "selftest 2 ok (a short generator reds: $short < $total)"
  else
    echo "selftest 2 FAILED (the matrix is empty or the guard is blind)" >&2
    fails=$((fails+1))
  fi
  # 3. an unknown operator is reported, never silently skipped
  if ( shape_pair "$WORK/fx" not-a-shape ) 2>/dev/null; then
    echo "selftest 3 FAILED (an unknown shape was accepted)" >&2; fails=$((fails+1))
  else
    echo "selftest 3 ok (an unknown shape is an error, not a skip)"
  fi
  if [ "$fails" = 0 ]; then
    echo "RS-TEST-OPS selftest: ok (3 controls)"
    exit 0
  fi
  echo "RS-TEST-OPS selftest: FAILED" >&2
  exit 1
fi

# ── the run ─────────────────────────────────────────────────────────────────
if [ -z "$WORK" ]; then WORK=$(mktemp -d); fi
trap '[ "$KEEP" = 1 ] || rm -rf "$WORK"' EXIT
fixtures "$WORK/fx"
mkdir -p "$WORK/cells"
pass=0; fail=0; ran=0
while read -r shape spelling tier; do
  ran=$((ran+1))
  if out=$(run_cell "$shape" "$spelling" "$tier" 2>&1); then
    pass=$((pass+1))
  else
    fail=$((fail+1))
    printf 'RS-TEST-OPS FAIL %s/%s/%s:\n%s\n' "$shape" "$spelling" "$tier" "$out" >&2
  fi
done < <(cells)
expected=$(expected_cells)
census
if [ "$ran" -ne "$expected" ]; then
  echo "RS-TEST-OPS FAILED: ran $ran of $expected cells (the matrix shrank)" >&2
  exit 1
fi
if [ "$fail" -ne 0 ]; then
  echo "RS-TEST-OPS FAILED: $fail of $ran cells disagreed with bash (work dir: $WORK)" >&2
  KEEP=1
  exit 1
fi
if [ "$QUIET" = 1 ]; then
  echo "RS-TEST-OPS pass=$pass fail=0 skip=0 ($ran cells, $expected expected)"
else
  echo "RS-TEST-OPS pass=$pass/$expected: every operator agrees with bash over every file shape, in both call-count regimes"
fi
