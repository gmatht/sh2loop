#!/bin/bash
# harness/rs-compile.sh — the rust render's COMPILE-ONLY check: every corpus
# example must render to text `rustc` accepts.
#
# WHY THIS EXISTS: `harness/fail-rs` compiles a render only on the way to
# RUNNING it — its rustc step sits between "rendered" and "executed" — so a
# render whose run never happens is never type-checked at all. That is not
# hypothetical: the seven examples `bash -n` rejects (`parse-double-semicolon`
# and friends) are verdicted SKIP-bashn and leave the loop BEFORE the render,
# and any future early-out (a crash, a timeout, a new skip) would do the same.
# Nothing else in the tree types every render either: the corpus dump is text
# and the byte-level checks compare text with text. The four `FAIL-rustc` rows
# this check was built for (`010_substring_loop`, `param-expand-hash`,
# `param-expand-hash-sameline`, `parse-dollar-brace-hash-hash`) are FIXED as of
# v159 — an `i64` bound to a text home, and a store whose only read lived in a
# `test` condition's raw source text — and they are kept in this comment as
# the class the check exists to surface: invalid Rust is a verdict, not
# something the run path happens to notice. The portfolio is 556 pass / 0
# fail; a red here is a new bug, never a known one.
#
# What it does, per example: render with the real CLI (`--target rs`, the same
# binary and flags the gate uses) into a private temp dir, then
# `rustc --crate-name prog --emit=metadata -o <out> <render>` — full type and
# borrow checking, no codegen, no linking. `--emit=metadata` is deliberate:
# E0425/E0599/E0308 all fire, and a full sweep costs ~80 s instead of the
# gate's link-everything arm.
#
# VERDICTS
#   PASS          rustc accepted the render
#   FAIL-compile  rustc rejected it; the first `error` line is printed and the
#                 render + its stderr are kept in the work dir
#   FAIL-emit     the CLI produced nothing — no Rust to check, which counts as
#                 a failure (the example has no render at all)
#   SKIP-extern   the render needs `regex`/`revera`, which a single-file
#                 `rustc` has no path to (E0433 `unresolved crate`). These are
#                 NOT unchecked by the gate: `fail-rs` builds exactly this set
#                 through the emitted Cargo project. `--cargo` checks them
#                 here too, so a standalone run can be complete as well.
#
# Exit 0 iff no FAIL-compile/FAIL-emit.
#
# The extern arm runs `cargo check --offline` in the emitted project, with that
# project's OWN target dir. A shared `CARGO_TARGET_DIR` was tried first and is
# wrong: all sixteen projects are the same package name (`sh2prog`), so cargo's
# mtime fingerprints can call the next project's artifact FRESH and skip its
# type-check entirely — a sweep that silently checks one of sixteen. Separate
# target dirs cost ~4 s each and cannot false-fresh.
#
# Options: --quiet (summary and failures only), --cargo (check extern-crate
# renders through the CLI's Cargo project instead of skipping them), --keep
# (keep the work dir on success), --selftest (five inline controls proving a
# bad render is caught, in both arms), <prefix> (subset by example-name
# prefix, like ./fail).
set -u
exec </dev/null

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI="${OTRANSPILERL_BIN:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}"
# Overridable so a control can check a reduced corpus (harness/fail-rs passes
# its own RS_GATE_EXAMPLES override through the environment); a real gate run
# never sets it.
EX="${RS_COMPILE_EXAMPLES:-$ROOT/sh2perl/examples}"
# The CLI resolves the polyfill tree from this; default it so the script works
# standalone (the gate's callers set it for fail-rs, and that value wins).
: "${OTRANSPILER_ROOT:=$ROOT}"
export OTRANSPILER_ROOT

quiet=0; cargo_mode=0; keep=0; selftest=0; prefix=""; module_mode=0; runtime="inline"
for a in "$@"; do
  case "$a" in
    --quiet) quiet=1 ;;
    --cargo) cargo_mode=1 ;;
    --module) module_mode=1; cargo_mode=1; runtime="module" ;;
    --keep) keep=1 ;;
    --selftest) selftest=1 ;;
    -*)
      echo "rs-compile: unknown option $a" >&2
      exit 2
      ;;
    *) prefix="$a" ;;
  esac
done

[ -x "$CLI" ] || { echo "rs-compile: CLI missing: $CLI" >&2; exit 2; }
[ -d "$EX" ] || { echo "rs-compile: examples missing: $EX" >&2; exit 2; }

# One render's verdict from rustc alone: PASS or FAIL-compile. The flags mirror
# harness/fail-rs's single-file arm (`--crate-name prog` matters: several
# example names are not valid crate names), minus codegen and linking.
check_render() { # <dir> <name> <rs-path>
  local dir="$1" name="$2" rs="$3"
  if rustc --crate-name prog --emit=metadata -o "$dir/$name.meta" "$rs" 2>"$dir/$name.rustcerr"; then
    echo PASS
  else
    echo FAIL-compile
  fi
}

# The one line a reader needs from rustc's stderr (the whole log is kept).
first_error() { # <file>
  command grep -m1 '^error' "$1" 2>/dev/null
}

# The extern-crate arm's verdict: `cargo check` in the emitted project is the
# only path to a `regex`/`revera` metadata, and it type-checks exactly as the
# single-file rustc does (`cargo build` would add codegen the check does not
# need). The target dir stays INSIDE the project (see the header).
check_cargo() { # <dir> <name> <project-dir>
  local dir="$1" name="$2" proj="$3"
  if ( cd "$proj" && cargo check --offline --quiet ) 2>"$dir/$name.rustcerr"; then
    echo PASS
  else
    echo FAIL-compile
  fi
}

WORK="$(mktemp -d "${TMPDIR:-/tmp}/rs_compile.XXXXXX")" || exit 2

if [ "$selftest" = 1 ]; then
  # A check nobody has seen fail is a check nobody can trust: one good program
  # (must PASS) and two broken ones (must FAIL-compile, for different reasons —
  # a missing item and a type mismatch), all through the same rustc call the
  # corpus takes.
  printf 'fn main() { println!("hi"); }\n' > "$WORK/ok.rs"
  printf 'fn main() { missing_fn(); }\n' > "$WORK/undef.rs"
  printf 'fn main() { let _x: i64 = "s"; }\n' > "$WORK/typemismatch.rs"
  bad=0
  [ "$(check_render "$WORK" ok "$WORK/ok.rs")" = PASS ] \
    || { echo "selftest: a valid program was rejected" >&2; bad=1; }
  for c in undef typemismatch; do
    [ "$(check_render "$WORK" "$c" "$WORK/$c.rs")" = FAIL-compile ] \
      || { echo "selftest: broken program '$c' passed" >&2; bad=1; }
  done
  command grep -q 'E0425' "$WORK/undef.rustcerr" \
    || { echo "selftest: the missing-item control did not fail with E0425" >&2; bad=1; }
  command grep -q 'E0308' "$WORK/typemismatch.rustcerr" \
    || { echo "selftest: the type-mismatch control did not fail with E0308" >&2; bad=1; }
  # The extern arm gets its own controls: the same project shape the CLI
  # emits (package `sh2prog`, edition 2021, `regex = "1"`), once valid and
  # once broken. A shared target dir across them is what the header warns
  # about; these two prove a second project in the SAME run is really
  # type-checked, not read as fresh.
  for c in ext_ok ext_broken; do
    mkdir -p "$WORK/$c/src"
    printf '[package]\nname = "sh2prog"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\nregex = "1"\n' \
      > "$WORK/$c/Cargo.toml"
  done
  printf 'fn main() { let re = regex::Regex::new("a+").unwrap(); println!("{}", re.is_match("aaa")); }\n' \
    > "$WORK/ext_ok/src/main.rs"
  printf 'fn main() { let _re = regex::Regex::new(does_not_exist).unwrap(); }\n' \
    > "$WORK/ext_broken/src/main.rs"
  [ "$(check_cargo "$WORK" ext_ok "$WORK/ext_ok")" = PASS ] \
    || { echo "selftest: a valid extern-crate project was rejected" >&2; bad=1; }
  [ "$(check_cargo "$WORK" ext_broken "$WORK/ext_broken")" = FAIL-compile ] \
    || { echo "selftest: a broken extern-crate project passed (stale target dir?)" >&2; bad=1; }
  rm -rf "$WORK"
  if [ "$bad" = 0 ]; then
    echo "RS-COMPILE selftest: ok (5 controls: valid/E0425/E0308 single-file, valid/E0425 extern)"
    exit 0
  fi
  echo "RS-COMPILE selftest: FAILED" >&2
  exit 1
fi

pass=0; fail=0; skip=0
for f in "$EX"/*.sh; do
  name="$(basename "$f" .sh)"
  if [ -n "$prefix" ] && [[ "$name" != "$prefix"* ]]; then
    continue
  fi
  rs="$WORK/$name.rs"
  if ! "$CLI" --target rs "$f" > "$rs" 2>"$WORK/$name.emiterr" || [ ! -s "$rs" ]; then
    # A concurrent worker's rebuild RELINKS the CLI and the path is briefly
    # ABSENT — `cargo` unlinks before writing the new binary, so the error is
    # `No such file or directory`, not an emit failure. `fail-rs` retries this
    # exact race; without the retry a rebuild during the sweep shows up as a
    # phantom FAIL-emit (measured: `parse-error-block-in-pipeline`, 11:49).
    sleep 5
    if ! "$CLI" --target rs "$f" > "$rs" 2>"$WORK/$name.emiterr" || [ ! -s "$rs" ]; then
      echo "$name FAIL-emit"
      fail=$((fail + 1))
      continue
    fi
  fi
  if [ "$module_mode" = 1 ] || command grep -qE 'regex::Regex|revera::' "$rs"; then
    if [ "$cargo_mode" = 0 ]; then
      [ "$quiet" = 1 ] || echo "$name SKIP-extern"
      skip=$((skip + 1))
      continue
    fi
    # The extern-crate arm: the emitted Cargo project is the only path to a
    # `regex`/`revera` metadata (see check_cargo for why its target dir is
    # not shared).
    proj="$WORK/proj_$name"
    if ! "$CLI" --target rs --runtime "$runtime" --cargo-dir "$proj" "$f" >/dev/null 2>"$WORK/$name.emiterr"; then
      echo "$name FAIL-emit"
      fail=$((fail + 1))
      continue
    fi
    verdict="$(check_cargo "$WORK" "$name" "$proj")"
    # The cargo artifacts are regenerable and hundreds of MB per project; a
    # failing run is KEPT for inspection, so they must not come with it. The
    # box's wedge mode is unbounded /tmp accumulation, so drop them now rather
    # than at the end (the render, stderr and project source stay).
    rm -rf "$proj/target"
    if [ "$verdict" = PASS ]; then
      [ "$quiet" = 1 ] || echo "$name PASS"
      pass=$((pass + 1))
    else
      echo "$name FAIL-compile: $(first_error "$WORK/$name.rustcerr")"
      fail=$((fail + 1))
    fi
    continue
  fi
  verdict="$(check_render "$WORK" "$name" "$rs")"
  if [ "$verdict" = PASS ]; then
    [ "$quiet" = 1 ] || echo "$name PASS"
    pass=$((pass + 1))
  else
    echo "$name FAIL-compile: $(first_error "$WORK/$name.rustcerr")"
    fail=$((fail + 1))
  fi
done

if [ "$fail" = 0 ]; then
  echo "RS-COMPILE pass=$pass fail=0 skip=$skip (every rendered program type-checks)"
  if [ "$keep" = 0 ]; then
    rm -rf "$WORK"
  else
    echo "RS-COMPILE work dir kept: $WORK"
  fi
  exit 0
fi
echo "RS-COMPILE pass=$pass fail=$fail skip=$skip (work dir kept: $WORK)"
exit 1
