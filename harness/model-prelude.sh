#!/usr/bin/env bash
# model-prelude.sh — one copy of the statement/run vocabulary.
#
# `Name`, `Store`, `Ev` and `seq_has` were re-declared in every trace model.
# Copies drift: two models then describe different `Ev` variants and the bridge
# lemmas have to translate between them. Verus does NOT expand `include!`
# inside `verus! {` (measured: E0425 x9), and a plain `mod` only works for a
# crate root, so the sharing is GENERATED: one canonical text
# (`proofs/verus/model_prelude.txt`) is written between markers in each
# adopting model, and this check fails when a block differs, when a model
# declares a shared name outside the block, or when the block appears anywhere
# else.
#
#   harness/model-prelude.sh            # check (gate row)
#   harness/model-prelude.sh --write    # rewrite the blocks from the canonical text
#   harness/model-prelude.sh --selftest # hostile trees must be rejected
#
# A model adopts by carrying exactly one marker pair. Adding one is a normal
# model edit, verified at its documented count by the gate's model row.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROOFS="${MODEL_PRELUDE_PROOFS:-$ROOT/sh2perl/proofs/verus}"
TRUTH="${MODEL_PRELUDE_TRUTH:-$ROOT/harness/model-prelude.txt}"
ADOPTERS=(dead_store_elim.rs redundant_store_elim.rs)
mode=check
case "${1:-}" in
  --write) mode=write ;;
  ""|--check) mode=check ;;
  --selftest) mode=selftest ;;
  *) echo "usage: ${0##*/} [--check|--write|--selftest]" >&2; exit 2 ;;
esac

if [ "$mode" = selftest ]; then
  tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
  ok=0; bad=0
  cp "$TRUTH" "$tmp/truth.txt"
  reset() { rm -rf "$tmp/p"; mkdir -p "$tmp/p"; cp "$PROOFS"/dead_store_elim.rs "$PROOFS"/redundant_store_elim.rs "$tmp/p/"; }
  expect_red() { # name, mutation command
    local name="$1" mut="$2"
    reset
    ( cd "$tmp/p" && eval "$mut" )
    if MODEL_PRELUDE_PROOFS="$tmp/p" MODEL_PRELUDE_TRUTH="$tmp/truth.txt" bash "${BASH_SOURCE[0]}" >/dev/null 2>&1; then
      echo "FAIL  $name — accepted" >&2; bad=$((bad+1))
    else
      echo "ok    $name — rejected"; ok=$((ok+1))
    fi
  }
  reset
  if MODEL_PRELUDE_PROOFS="$tmp/p" MODEL_PRELUDE_TRUTH="$tmp/truth.txt" bash "${BASH_SOURCE[0]}" >/dev/null 2>&1; then
    echo "ok    untouched copy — accepted"; ok=$((ok+1))
  else
    echo "FAIL  untouched copy — rejected" >&2; bad=$((bad+1))
  fi
  expect_red "a drifted block" "sed -i 's/    Print(int),/    Print(long),/' dead_store_elim.rs"
  expect_red "a deleted block" "sed -i '/BEGIN model-prelude/,/END model-prelude/d' redundant_store_elim.rs"
  expect_red "a second copy of a shared name" \
    "printf 'pub type Store = Map<Name, int>;\n' >> dead_store_elim.rs"
  expect_red "a stray block in a non-adopter" \
    "sed -n '/BEGIN model-prelude/,/END model-prelude/p' dead_store_elim.rs > stray_model.rs"
  expect_red "the canonical text deleted" "rm -f \"$tmp/truth.txt\""
  echo "model-prelude-selftest: $ok passed, $bad failed"
  [ "$bad" -eq 0 ]
  exit $?
fi

CANON="$TRUTH" MODE="$mode" PROOFS="$PROOFS" ADOPTERS="${ADOPTERS[*]}" python3 - <<'PY'
import os
import sys

truth_path = os.environ["CANON"]
proofs = os.environ["PROOFS"]
mode = os.environ["MODE"]
adopters = os.environ["ADOPTERS"].split()
shared = ["pub type Name = nat", "pub type Store =", "pub enum Ev", "pub open spec fn seq_has"]

if not os.path.exists(truth_path):
    print("model-prelude: the canonical text is missing: %s" % truth_path, file=sys.stderr)
    sys.exit(1)
canon = open(truth_path, encoding="utf-8").read()
if "// BEGIN model-prelude" not in canon or "// END model-prelude" not in canon:
    print("model-prelude: the canonical text has no marker pair", file=sys.stderr)
    sys.exit(1)

problems = []
if not adopters:
    problems.append(("", "no adopting model is listed"))
for name in adopters:
    path = os.path.join(proofs, name)
    if not os.path.exists(path):
        problems.append((name, "adopting model missing"))
        continue
    text = open(path, encoding="utf-8").read()
    b = text.count("// BEGIN model-prelude")
    e = text.count("// END model-prelude")
    if b != 1 or e != 1:
        problems.append((name, "expected one marker pair, found BEGIN=%d END=%d" % (b, e)))
        continue
    i = text.index("// BEGIN model-prelude")
    j = text.index("// END model-prelude") + len("// END model-prelude")
    block = text[i:j]
    if mode == "write":
        if block != canon.rstrip("\n").split("// END model-prelude")[0] + "// END model-prelude":
            text = text[:i] + canon.rstrip("\n") + text[j:]
            open(path, "w", encoding="utf-8").write(text)
            print("model-prelude: rewrote %s" % name)
            continue
    else:
        want = canon.rstrip("\n").split("// END model-prelude")[0] + "// END model-prelude"
        if block != want:
            problems.append((name, "block differs from proofs/verus/model_prelude.txt"))
    # a shared name must not be declared again outside the block
    outside = text[:i] + text[j:]
    for s in shared:
        if s in outside:
            problems.append((name, "declares %r outside the block" % s))

# the block must not appear anywhere else
for fn in sorted(os.listdir(proofs)):
    if not fn.endswith(".rs") or fn in adopters:
        continue
    p = os.path.join(proofs, fn)
    try:
        t = open(p, encoding="utf-8").read()
    except (UnicodeDecodeError, OSError):
        continue
    if "// BEGIN model-prelude" in t:
        problems.append((fn, "carries a model-prelude block but is not an adopter"))

if problems:
    for name, msg in problems:
        print("model-prelude: %s: %s" % (name or "-", msg), file=sys.stderr)
    print("model-prelude: %d problem(s) with the shared prelude" % len(problems), file=sys.stderr)
    sys.exit(1)
if mode == "write":
    print("model-prelude: wrote %d block(s)" % len(adopters))
else:
    print("model-prelude: %d/%d adopting models carry the canonical block; "
          "no shared name is declared outside it and no stray block exists"
          % (len(adopters), len(adopters)))
PY
