#!/usr/bin/env bash
# c-emit-oracle.sh — differential oracle for the C emitter.
#
# The c_* Verus models prove the SHAPE of the C the emitter writes: that a
# width widens to i64, that a vbuf append is emitted, that a string literal is
# copied byte for byte. None of them can catch a wrong VALUE, because a wrong
# value still compiles and still matches the model. That is how `${x:-}` came
# to print `0`: every shape check passed. So this script closes the other half:
# it generates a small family of shell programs, runs each one through
#   bash (reference)   vs   sh -> shir -> C -> cc -> run
# and compares BOTH stdout bytes and the exit status. A difference is a red
# case, forever, until the emitter is fixed.
#
# The family is grouped by the model it exercises:
#   c_unset_scalar    ${x:-d} ${x-d} ${x:+s} ${x+s} ${x:=d} on unset/empty/set
#   c_write_arm       x=, x+=, $(( )) arithmetic, ++/-- in arith commands
#   c_vbuf            string building: `s+=`, `${s}x`, printf accumulation
#   c_str_lit         literals: escapes, quotes, tabs/newlines, backslashes
#   c_str_helpers     ${#s} ${s#p} ${s%s} ${s:o:n} ${s^^} ${s,,}
#   c_width_store     integer widths: small, boundary and negative values
#
# Usage:
#   harness/c-emit-oracle.sh             run the whole family
#   harness/c-emit-oracle.sh --only c_vbuf
#   harness/c-emit-oracle.sh --list      names only
#   harness/c-emit-oracle.sh --keep      keep the run dir (prints its path)
#   harness/c-emit-oracle.sh --selftest  one green case, then a corrupted
#                                        reference that MUST be caught
# Exit: 0 all cases agree; 1 any mismatch / render / compile failure;
#       2 the CLI or a compiler is missing (nothing was compared — NOT green).
#
# Env: CORE_BIN (default otranspilerl/target/debug/otranspilerl-cli),
#      CC (default cc), TMO (seconds per run, default 15).
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SUB="$ROOT/sh2perl"
CORE="${CORE_BIN:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}"
CC="${CC:-cc}"
TMO="${TMO:-15}"
ONLY=""; KEEP=0; LIST=0; SELFTEST=0
while [ $# -gt 0 ]; do
  case "$1" in
    --only) ONLY="${2:-}"; shift ;;
    --keep) KEEP=1 ;;
    --list) LIST=1 ;;
    --selftest) SELFTEST=1 ;;
    -h|--help) sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "c-emit-oracle: unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/c-emit-oracle.XXXXXX")
cleanup() { [ "$KEEP" -eq 1 ] && { echo "c-emit-oracle: kept $WORK"; return; }; rm -rf "$WORK"; }
trap cleanup EXIT

CASES="$WORK/cases.tsv"   # name <TAB> model <TAB> dir
: > "$CASES"

case_dir=0
emit() { # emit <model> <name> ; program body on stdin
  local model="$1" name="$2" d
  case_dir=$((case_dir + 1))
  d="$WORK/c$case_dir"
  mkdir -p "$d/bash" "$d/c"
  cat > "$d/bash/prog.sh"
  cp "$d/bash/prog.sh" "$d/c/prog.sh"
  printf '%s\t%s\t%s\n' "$name" "$model" "$d" >> "$CASES"
}

# ---------------------------------------------------------------- family ----
# c_unset_scalar: the alt/default forms on the three states of a variable.
for state in unset empty set; do
  case "$state" in
    unset) pre='unset x' ;;
    empty) pre='x=' ;;
    set)   pre='x=value' ;;
  esac
  emit c_unset_scalar "default_colon_$state" <<EOF
$pre
echo "\${x:-D}"
EOF
  emit c_unset_scalar "default_plain_$state" <<EOF
$pre
echo "\${x-D}"
EOF
  emit c_unset_scalar "alt_colon_$state" <<EOF
$pre
echo "\${x:+S}"
EOF
  emit c_unset_scalar "alt_plain_$state" <<EOF
$pre
echo "\${x+S}"
EOF
  emit c_unset_scalar "assign_default_$state" <<EOF
$pre
echo "\${x:=D}"
echo "\$x"
EOF
done
# An unset variable read with no operator: empty string, not a crash.
emit c_unset_scalar "bare_unset_read" <<'EOF'
unset x
echo "[${x}]"
EOF
# The exact shape that shipped wrong (${x:-} printed 0): an EMPTY default on an
# unset variable must print nothing at all, and its length is 0.
emit c_unset_scalar "empty_default_unset" <<'EOF'
unset x
echo "[${x:-}]"
s="${x:-}"
echo "${#s}"
EOF
emit c_unset_scalar "arith_of_unset" <<'EOF'
unset n
echo "$((n + 1))"
n=5
echo "$((n + 1))"
EOF

# c_write_arm: the assignment and compound-assignment arms.
emit c_write_arm "plain_assign" <<'EOF'
a=1
a=2
echo "$a"
EOF
emit c_write_arm "append_add" <<'EOF'
a=5
a+=7
echo "$a"
EOF
emit c_write_arm "append_sub_mul" <<'EOF'
a=20
a-=3
a*=2
echo "$a"
EOF
emit c_write_arm "arith_increment" <<'EOF'
i=1
i=$((i + 1))
echo "$i"
EOF
emit c_write_arm "arith_post_incr_cmd" <<'EOF'
i=3
((i++))
echo "$i"
((i--))
echo "$i"
EOF

# c_vbuf: repeated string building — the growth path, not one literal.
emit c_vbuf "append_five" <<'EOF'
s=""
s+="a"
s+="b"
s+="c"
s+="d"
s+="e"
echo "$s"
EOF
emit c_vbuf "concat_in_assign" <<'EOF'
s="ab"
s="${s}cd"
echo "$s"
EOF
emit c_vbuf "grow_in_loop" <<'EOF'
s=""
i=0
while [ "$i" -lt 20 ]; do
  s="${s}xy"
  i=$((i + 1))
done
echo "$s"
EOF
emit c_vbuf "printf_accumulate" <<'EOF'
s=""
s="$(printf '%s-%s' "$s" one)"
s="$(printf '%s-%s' "$s" two)"
echo "$s"
EOF

# c_str_lit: literal bytes must survive emission unchanged.
emit c_str_lit "escaped_tab_newline" <<'EOF'
printf 'a\tb\nc\n'
EOF
emit c_str_lit "double_quotes_in_literal" <<'EOF'
echo 'it'"'"'s "quoted"'
EOF
emit c_str_lit "backslash_literal" <<'EOF'
printf 'one\ttwo\\three\n'
EOF
emit c_str_lit "percent_in_literal" <<'EOF'
printf '%s\n' '100% done'
EOF

# c_str_helpers: the helper calls the models name.
emit c_str_helpers "length" <<'EOF'
s=abcdef
echo "${#s}"
EOF
emit c_str_helpers "strip_prefix" <<'EOF'
s=abcdef
echo "${s#abc}"
echo "${s#xyz}"
EOF
emit c_str_helpers "strip_suffix" <<'EOF'
s=abcdef
echo "${s%def}"
echo "${s%xyz}"
EOF
emit c_str_helpers "substring" <<'EOF'
s=abcdef
echo "${s:2:3}"
echo "${s:0:2}"
EOF
emit c_str_helpers "case_fold" <<'EOF'
s=AbC
echo "${s^^}"
echo "${s,,}"
EOF

# c_width_store: the width arms — a value that needs more than a byte, more
# than an int, and the negative side of i64.
for v in 0 1 127 128 255 256 32767 32768 65535 65536 2147483647 2147483648 4294967296 -1 -128 -129 -2147483648 9223372036854775806 -9223372036854775807; do
  emit c_width_store "printf_d_$v" <<EOF
printf '%d\n' $v
EOF
  emit c_width_store "store_$v" <<EOF
v=$v
echo "\$v"
w=$((v + 0))
echo "\$w"
EOF
done

if [ "$LIST" -eq 1 ]; then
  cut -f1,2 "$CASES" | sed 's/\t/  /'
  exit 0
fi

[ -x "$CORE" ] || { echo "c-emit-oracle: no CLI at $CORE — nothing compared (set CORE_BIN)" >&2; exit 2; }
# The CLI finds its data files through the workspace root; without this it
# refuses to run from any directory but the workspace root, which is exactly
# how the gate invokes it.
export OTRANSPILER_ROOT="${OTRANSPILER_ROOT:-$ROOT}"
command -v "$CC" >/dev/null 2>&1 || { echo "c-emit-oracle: no C compiler '$CC' — nothing compared" >&2; exit 2; }

# Libraries the C backend may emit. Probe once; add only what is present, so a
# box without GMP fails the case, not the harness.
CLIBS=""
if printf 'int main(void){return 0;}\n' | "$CC" -x c - -o "$WORK/probe" -lgmp -lm 2>/dev/null; then CLIBS="-lgmp -lm"; fi
rm -f "$WORK/probe"

# ------------------------------------------------------------------ run -----
total=0; pass=0; fail=0
compare_one() { # <name> <model> <dir> [ref-file] — the reference is bash unless
                # a file is given (the self-test perturbs it that way).
  local name="$1" model="$2" d="$3" ref="${4:-}"
  local shir c_src s
  shir=$("$CORE" "$d/c/prog.sh" --source-lang sh --target shir --raw 2>"$d/emit.err") || { echo "FAIL  $name ($model) :: shir emit failed: $(head -1 "$d/emit.err")"; return 1; }
  [ -n "$shir" ] || { echo "FAIL  $name ($model) :: empty shir"; return 1; }
  c_src=$(printf '%s' "$shir" | "$CORE" - --target c 2>"$d/c.err") || { echo "FAIL  $name ($model) :: C emit failed: $(head -1 "$d/c.err")"; return 1; }
  printf '%s' "$c_src" > "$d/c/prog.c"
  s=$(printf '%s' "$c_src" | command grep -cE 'TODO\(unsupported\)|sh2_[A-Za-z_]' || true)
  if [ "${s:-0}" -gt 0 ]; then
    echo "FAIL  $name ($model) :: emitted C contains $s stub reference(s) (TODO(unsupported) or sh2_*)"
    return 1
  fi
  if ! "$CC" "$d/c/prog.c" $CLIBS -o "$d/c/bin" 2>"$d/cc.err"; then
    echo "FAIL  $name ($model) :: cc: $(command grep -m1 'error' "$d/cc.err" || head -1 "$d/cc.err")"
    return 1
  fi
  (cd "$d/c" && env -u BASH_ENV timeout "$TMO" ./bin >out.txt 2>/dev/null </dev/null); local rc_c=$?
  if [ -z "$ref" ]; then
    (cd "$d/bash" && env -u BASH_ENV timeout "$TMO" bash prog.sh >out.txt 2>/dev/null </dev/null); local rc=$?
    printf '%s\n' "$rc" > "$d/bash/rc"
    ref="$d/bash/out.txt"
  fi
  local rc_b; rc_b=$(cat "$d/bash/rc" 2>/dev/null || echo 0)
  if [ "$rc_c" -ne "$rc_b" ]; then
    echo "FAIL  $name ($model) :: exit status bash=$rc_b C=$rc_c"
    return 1
  fi
  if ! cmp -s "$ref" "$d/c/out.txt"; then
    echo "FAIL  $name ($model) :: stdout differs"
    diff "$ref" "$d/c/out.txt" | head -6 | sed 's/^/      /'
    return 1
  fi
  echo "PASS  $name ($model)"
  return 0
}

if [ "$SELFTEST" -eq 1 ]; then
  # Negative control with the real comparison code: one ordinary case must
  # pass, and the same case with one byte added to its reference must fail.
  first=$(head -1 "$CASES"); name=$(printf '%s' "$first" | cut -f1); model=$(printf '%s' "$first" | cut -f2); d=$(printf '%s' "$first" | cut -f3)
  echo "== control 1 (true reference) — expect PASS:"
  compare_one "$name" "$model" "$d" && echo "control 1: ok" || { echo "control 1: BROKEN (a correct case failed)"; exit 1; }
  cp "$d/bash/out.txt" "$d/perturbed.txt"; printf 'X\n' >> "$d/perturbed.txt"
  echo "== control 2 (perturbed reference) — expect FAIL:"
  if compare_one "$name" "$model" "$d" "$d/perturbed.txt" >/dev/null 2>&1; then
    echo "control 2: BROKEN — the oracle did not catch a wrong value"; exit 1
  fi
  echo "control 2: ok (mismatch detected)"
  exit 0
fi

while IFS=$'\t' read -r name model d; do
  [ -n "$name" ] || continue
  [ -n "$ONLY" ] && [ "$model" != "$ONLY" ] && continue
  total=$((total + 1))
  if compare_one "$name" "$model" "$d"; then pass=$((pass + 1)); else fail=$((fail + 1)); fi
done < "$CASES"

echo "c-emit-oracle: $total case(s) — $pass agree with bash, $fail differ or failed"
[ "$fail" -eq 0 ]
